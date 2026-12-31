import concurrent.futures
import math
import os
import struct
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[4]
sys.path.insert(0, str(ROOT / "tests/conformance/bindings/python"))

from conformance import (
    Aligned16,
    ConformanceError_EmptyKey,
    ConformanceError_NegativeInput,
    ConformanceError_Overflow,
    ConformanceLibrary,
    InnerLeaf,
    NestedEnvelope,
    NumericExtremes,
    OuterPadded,
    PayloadEnum_Empty,
    PayloadEnum_FloatSpecial,
    PayloadEnum_IntPair,
    PayloadEnum_Nested,
    PayloadEnum_TextBlob,
    Priority,
)

lib_ext = "dylib" if sys.platform == "darwin" else "so"
lib_path = Path(os.environ.get("CONFORMANCE_LIB", ROOT / f"target/libconformance_plasma.{lib_ext}"))
lib = ConformanceLibrary(lib_path)

# ABI hash mismatch rejection: verify mismatched expected hash raises RuntimeError
import conformance as _conf_mod
_orig_hash = _conf_mod.PLASMA_ABI_HASH
try:
    _conf_mod.PLASMA_ABI_HASH = _orig_hash ^ 1
    try:
        ConformanceLibrary(lib_path)
        raise AssertionError("Expected RuntimeError on ABI hash mismatch")
    except RuntimeError as e:
        assert "ABI mismatch" in str(e)
finally:
    _conf_mod.PLASMA_ABI_HASH = _orig_hash

# 1. All numeric extremes & IEEE-754 specials
assert lib.echo_bool(True) is True
assert lib.echo_bool(False) is False
assert lib.echo_i8(-128) == -128
assert lib.echo_i8(127) == 127
assert lib.echo_u8(255) == 255
assert lib.echo_i16(-32768) == -32768
assert lib.echo_u16(65535) == 65535
assert lib.echo_i32(-2147483648) == -2147483648
assert lib.echo_u32(4294967295) == 4294967295
assert lib.echo_i64(-9223372036854775808) == -9223372036854775808
assert lib.echo_i64(9223372036854775807) == 9223372036854775807
assert lib.echo_u64(18446744073709551615) == 18446744073709551615
assert lib.echo_priority(Priority.CRITICAL) == Priority.CRITICAL

assert math.isnan(lib.echo_f32(float("nan")))
assert math.isinf(lib.echo_f32(float("inf"))) and lib.echo_f32(float("inf")) > 0
assert math.isinf(lib.echo_f32(float("-inf"))) and lib.echo_f32(float("-inf")) < 0
neg0_f32 = struct.unpack("<f", struct.pack("<I", 0x80000000))[0]
sub_f32 = struct.unpack("<f", struct.pack("<I", 1))[0]
assert lib.f32_bits(neg0_f32) == 0x80000000
assert lib.f32_bits(sub_f32) == 1
assert struct.unpack("<I", struct.pack("<f", lib.echo_f32(neg0_f32)))[0] == 0x80000000

assert math.isnan(lib.echo_f64(float("nan")))
assert math.isinf(lib.echo_f64(float("inf"))) and lib.echo_f64(float("inf")) > 0
assert math.isinf(lib.echo_f64(float("-inf"))) and lib.echo_f64(float("-inf")) < 0
neg0_f64 = struct.unpack("<d", struct.pack("<Q", 0x8000000000000000))[0]
sub_f64 = struct.unpack("<d", struct.pack("<Q", 1))[0]
assert lib.f64_bits(neg0_f64) == 0x8000000000000000
assert lib.f64_bits(sub_f64) == 1

# Tier 1 Blittable POD + nested @align(16) slice + multi-slice
ex = NumericExtremes(
    v_i8=-128,
    v_u8=255,
    v_i16=-32768,
    v_u16=65535,
    v_i32=-2147483648,
    v_u32=4294967295,
    v_i64=-9223372036854775808,
    v_u64=18446744073709551615,
    v_f32=neg0_f32,
    v_f64=sub_f64,
    priority=Priority.HIGH,
)
ex2 = lib.echo_extremes(ex)
assert ex2.v_i64 == -9223372036854775808 and ex2.v_u64 == 18446744073709551615
assert struct.unpack("<I", struct.pack("<f", ex2.v_f32))[0] == 0x80000000
assert struct.unpack("<Q", struct.pack("<d", ex2.v_f64))[0] == 1
assert ex2.priority == Priority.HIGH

padded = [
    OuterPadded(tag=3, inner=Aligned16(id=1, weight=10.5)),
    OuterPadded(tag=7, inner=Aligned16(id=2, weight=20.25)),
]
assert abs(lib.sum_outer_padded(padded) - 40.75) < 1e-12
assert abs(lib.dot_f64_slices([1.0, 2.0, 3.0], [4.0, 5.0, 6.0]) - 32.0) < 1e-12

# 2. Unicode + NUL-bearing bytes + 64 KiB+ spill
assert lib.echo_str("") == ""
uni = "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\u0301 血液プラズマ"
assert lib.echo_str(uni) == uni
assert lib.str_byte_len(uni) == len(uni.encode("utf-8"))

nul_bytes = b"\x00A\x00\xff\x00\x7f\x00"
assert lib.echo_bytes(nul_bytes) == nul_bytes

spill = lib.make_spill_str(70_000, ord("P"))
assert len(spill) == 70_000 and spill == "P" * 70_000
assert lib.echo_str(spill) == spill

# 3. Deeply nested Option<Vec<Map<str, PayloadEnum>>> & typed errors
empty_env = NestedEnvelope(data=None, memo=None, flag=False)
assert lib.echo_envelope(empty_env) == empty_env

env = NestedEnvelope(
    data=[
        {
            "empty": PayloadEnum_Empty(),
            "pair": PayloadEnum_IntPair(lo=-9223372036854775808, hi=18446744073709551615),
            "flt": PayloadEnum_FloatSpecial(f32v=float("nan"), f64v=neg0_f64),
            "blob": PayloadEnum_TextBlob(text=uni, bytes=nul_bytes),
            "nested": PayloadEnum_Nested(
                leaf=InnerLeaf(label=f"py:{uni}", weight=-3.5, raw=nul_bytes),
                priority=Priority.CRITICAL,
            ),
        }
    ],
    memo=uni,
    flag=True,
)
out = lib.echo_envelope(env)
assert out.flag is True and out.memo == uni and out.data is not None and len(out.data) == 1
rm = out.data[0]
assert rm["empty"] == PayloadEnum_Empty()
assert rm["pair"] == PayloadEnum_IntPair(lo=-9223372036854775808, hi=18446744073709551615)
assert math.isnan(rm["flt"].f32v)
assert struct.unpack("<Q", struct.pack("<d", rm["flt"].f64v))[0] == 0x8000000000000000
assert rm["blob"] == PayloadEnum_TextBlob(text=uni, bytes=nul_bytes)
assert rm["nested"].priority == Priority.CRITICAL and rm["nested"].leaf.raw == nul_bytes

assert lib.validate_key("py", 9) == "py=9"
for fn, exc_cls in [
    (lambda: lib.validate_key("", 1), ConformanceError_EmptyKey),
    (lambda: lib.validate_key("k", -4), ConformanceError_NegativeInput),
    (lambda: lib.validate_key("k", 2_000_000), ConformanceError_Overflow),
]:
    try:
        fn()
        raise AssertionError(f"Expected {exc_cls.__name__}")
    except exc_cls:
        pass

# 4. Object lifecycle: cross-thread handoff, 4-thread parallel handles, double-close, use-after-close, leak loop
with lib.create_stress_counter("py", 10) as ctr:
    def handoff_worker() -> None:
        for _ in range(500):
            ctr.add(1)

    with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool1:
        pool1.submit(handoff_worker).result()
    with concurrent.futures.ThreadPoolExecutor(max_workers=1) as pool2:
        pool2.submit(handoff_worker).result()

    assert ctr.value() == 1010
    assert ctr.label() == "py:1010"
    # Concurrent same-handle mutation + reads: 4 threads x 250 add(1)
    def shared_worker() -> None:
        for i in range(250):
            ctr.add(1)
            if (i & 31) == 0:
                ctr.value()

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as shared_pool:
        sfuts = [shared_pool.submit(shared_worker) for _ in range(4)]
        for sf in sfuts:
            sf.result()
    assert ctr.value() == 2010
    assert ctr.append_note(uni) == 1
    assert ctr.notes() == [uni]

    def parallel_worker(tid: int) -> None:
        with lib.create_stress_counter(f"py-{tid}", tid * 100) as local:
            for _ in range(250):
                local.add(1)
            assert local.value() == tid * 100 + 250
            assert local.label() == f"py-{tid}:{tid * 100 + 250}"
            assert lib.echo_str(uni) == uni
            sp = lib.make_spill_str(5000, ord("A") + tid)
            assert len(sp) == 5000 and sp[0] == chr(ord("A") + tid)

    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex_pool:
        futs = [ex_pool.submit(parallel_worker, tid) for tid in range(4)]
        for f in futs:
            f.result()

    ctr.close()
    ctr.close()  # double-close safe

    # Use-after-close raises RuntimeError (status 2 = BAD_HANDLE)
    try:
        ctr.label()
        raise AssertionError("expected RuntimeError on use-after-close")
    except RuntimeError as e:
        assert "status 2" in str(e), f"unexpected error: {e}"

for i in range(1000):
    with lib.create_stress_counter("leak", i) as tmp:
        assert tmp.add(1) == i + 1

# 5. Trap propagation & recovery
assert lib.trigger_trap_wire(0, "ok") == "ok:ok"
try:
    lib.trigger_trap_wire(1, "boom")
    raise AssertionError("expected RuntimeError on Blood trap")
except RuntimeError as e:
    assert "trap" in str(e).lower(), f"unexpected trap error: {e}"
assert lib.trigger_trap_wire(0, "recovered") == "ok:recovered"

print("PASS: Python 3 universal conformance suite!")

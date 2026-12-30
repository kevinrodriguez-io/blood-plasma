import gc
import math
import struct
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "examples/rich_ffi/bindings/python"))

from rich import (  # noqa: E402
    EntitySoAView,
    EventRecord,
    Expr_Add,
    Expr_Lit,
    Expr_Neg,
    IoErr_Closed,
    IoErr_Invalid,
    IoErrOrParseErr,
    IoErrOrParseErr_IoErr,
    IoErrOrParseErr_ParseErr,
    ParseErr_Empty,
    ParseErr_Invalid,
    ParticleSoAView,
    PlasmaWireReader,
    Port,
    Ratio,
    RichLibrary,
    Severity,
    Vec2,
    _dec_expr,
)

lib = RichLibrary(ROOT / "target/librich_plasma.dylib")

# 0. Verify docstrings propagated from Blood `///` comments!
assert "TCP/UDP network port" in (Port.__doc__ or "")
assert "Round-trips an `EventRecord`" in (lib.roundtrip_event.__doc__ or "")
assert "Evaluates a recursive `Expr` tree" in (lib.eval_expr.__doc__ or "")

# 1. Refinement validation
for bad_port in (0, 65536):
    try:
        Port(bad_port)
        raise AssertionError(f"Port({bad_port}) should have failed")
    except ValueError:
        pass
try:
    Ratio(1.5)
    raise AssertionError("Ratio(1.5) should have failed")
except ValueError:
    pass
assert lib.echo_port(Port(8443)) == 8443

# 2. EventRecord with ALL rich stdlib types + defaults omitted
uid = uuid.UUID("01020304-0506-0708-090a-0b0c0d0e0f10")
ts = datetime(2026, 5, 1, 12, 30, 45, 123456, tzinfo=timezone.utc)
ev = EventRecord(
    id=uid,
    endpoint="https://blood-lang.org/py",
    latency=timedelta(milliseconds=120),
    recorded_at=ts,
    monotonic=555_000,
    coord=(-12, "py-west"),
    nested={"xs": [1, None, 4]},
)
assert ev.tags == set()
assert ev.port == Port(8080)
assert math.isclose(ev.ratio.value, 0.5)
assert ev.severity == Severity.INFO
assert ev.note is None
assert ev.enabled is True

rt = lib.roundtrip_event(ev)  # default delta_ms=50
assert rt.id == uid
assert rt.endpoint == "https://blood-lang.org/py"
assert rt.latency == timedelta(milliseconds=170)
assert rt.recorded_at == ts
assert rt.monotonic == 555_001
assert rt.coord == (-12, "py-west")
assert rt.nested == {"xs": [1, None, 4]}
assert rt.port == Port(8080)

# 3. Recursive Box<Expr> + default scale=1
tree = Expr_Add(left=Expr_Lit(v0=12), right=Expr_Neg(inner=Expr_Lit(v0=5)))
assert lib.eval_expr(tree) == 7
assert lib.eval_expr(tree, scale=5) == 35
neg_tree = lib.negate_expr(tree)
assert lib.eval_expr(neg_tree) == -7

# 4. Multi-error union + default refined port=Port(443)
assert lib.parse_and_connect("pyhost") == "connected:pyhost:443"
assert lib.parse_and_connect("pyhost", Port(9001)) == "connected:pyhost:9001"
try:
    lib.parse_and_connect("")
    raise AssertionError("expected empty error")
except IoErrOrParseErr_ParseErr as e:
    assert isinstance(e.error, ParseErr_Empty)
try:
    lib.parse_and_connect("bad_syntax")
    raise AssertionError("expected bad_syntax error")
except IoErrOrParseErr_ParseErr as e:
    assert isinstance(e.error, ParseErr_Invalid) and e.error.line == 7
try:
    lib.parse_and_connect("bad_io")
    raise AssertionError("expected bad_io error")
except IoErrOrParseErr_IoErr as e:
    assert isinstance(e.error, IoErr_Invalid) and e.error.detail == "peer reset"
try:
    lib.parse_and_connect("closed")
    raise AssertionError("expected closed error")
except IoErrOrParseErr_IoErr as e:
    assert isinstance(e.error, IoErr_Closed)

# 5. Zero-copy OwnedSlice -> read-only memoryview with owner retention (no temporary UAF!)
with lib.make_f64_ramp() as ramp:
    mv = ramp.memoryview()
    assert isinstance(mv, memoryview) and mv.readonly
    assert len(ramp) == 4
    assert math.isclose(mv[0], 0.0) and math.isclose(mv[3], 4.5)
    try:
        mv[0] = 99.0
        raise AssertionError("OwnedSlice memoryview must be read-only")
    except TypeError:
        pass

# Temporary owner retention across gc.collect()!
temp_mv = lib.make_f64_ramp(4).memoryview()
gc.collect()
assert temp_mv.readonly and math.isclose(temp_mv[3], 4.5)
temp_mv.release()
gc.collect()

# Deferred drop after close() / exiting `with` while a memoryview is still held (ZERO UAF!)
with lib.make_f64_ramp(4) as closed_ramp:
    held_mv = closed_ramp.memoryview()
# `closed_ramp.close()` has now executed; Blood memory MUST remain alive until `held_mv` is released!
gc.collect()
assert math.isclose(held_mv[3], 4.5)
try:
    closed_ramp.memoryview()
    raise AssertionError("calling memoryview() after close() must raise ValueError")
except ValueError:
    pass
held_mv.release()
gc.collect()

with lib.make_particles(4) as closed_batch:
    held_x = closed_batch.x
gc.collect()
assert math.isclose(held_x[3], 7.0)
try:
    _ = closed_batch.x
    raise AssertionError("accessing ParticleSoA column after close() must raise ValueError")
except ValueError:
    pass
held_x.release()
gc.collect()

with lib.make_f64_ramp(0) as empty_ramp:
    assert len(empty_ramp) == 0 and len(empty_ramp.memoryview()) == 0

with lib.make_u8_pattern() as pat:
    mv = pat.memoryview()
    assert isinstance(mv, memoryview) and mv.readonly
    assert list(mv) == [0, 3, 6, 9, 12, 15, 18, 21]

# 6. Zero-copy Particle.SoA -> read-only per-column memoryviews + temporary retention + mismatch guard
temp_x = lib.make_particles(4).x
gc.collect()
assert temp_x.readonly and math.isclose(temp_x[3], 7.0)
temp_x.release()
gc.collect()

with lib.make_particles() as batch:
    assert len(batch) == 4
    assert isinstance(batch.x, memoryview) and batch.x.readonly
    assert math.isclose(batch.x[3], 7.0)
    assert math.isclose(batch.y[1], -2.5)
    assert math.isclose(batch.mass[2], 3.0, rel_tol=1e-6)
    view = ParticleSoAView(x=list(batch.x), y=list(batch.y), mass=list(batch.mass))
    assert math.isclose(lib.weighted_x_sum(view), 50.0)

try:
    lib.weighted_x_sum(ParticleSoAView(x=[1.0, 2.0], y=[1.0], mass=[1.0, 1.0]))
    raise AssertionError("mismatched SoAView must raise ValueError")
except ValueError:
    pass

# 7. Non-scalar OwnedSlice<Vec2>, Entity.SoA (Vec2 + Severity), and multi-param blittable
with lib.make_vec2_slice() as vecs:
    assert len(vecs) == 3
    vmv = vecs.memoryview()
    assert vmv.readonly and len(vmv) == 3

with lib.make_entities() as ents:
    assert len(ents) == 3
    assert list(ents.severity) == [Severity.INFO, Severity.WARN, Severity.FATAL]
    assert list(ents.id) == [100, 101, 102]
    eview = EntitySoAView(
        pos=[Vec2(x=1.0, y=0.0), Vec2(x=11.0, y=2.0), Vec2(x=21.0, y=4.0)],
        severity=[Severity.INFO, Severity.WARN, Severity.FATAL],
        id=[100, 101, 102],
    )
    assert math.isclose(lib.sum_active_entity_x(eview), 12.0)

assert math.isclose(lib.scale_vec2_and_sum(Vec2(x=3.0, y=4.0), [10.0, 20.0]), 37.0)

# 8. Hostile wire depth > 64 rejected cleanly by PlasmaWireReader
deep_payload = b"".join(struct.pack("<I", 1) for _ in range(70)) + struct.pack("<Iq", 0, 42)
try:
    _dec_expr(PlasmaWireReader(deep_payload))
    raise AssertionError("expected max wire depth error")
except ValueError as e:
    assert "depth" in str(e).lower()

print("PASS: Python 3 Issue #6 live test (docstrings, all rich types, read-only owner-retaining memoryview, non-scalar SoA & depth guard)!")

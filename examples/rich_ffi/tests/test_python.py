import math
import sys
import uuid
from datetime import datetime, timedelta, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "examples/rich_ffi/bindings/python"))

from rich import (  # noqa: E402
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
    Port,
    Ratio,
    RichLibrary,
    Severity,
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

# 5. Zero-copy OwnedSlice -> memoryview (NumPy-compatible buffer protocol)
with lib.make_f64_ramp() as ramp:
    mv = ramp.memoryview()
    assert isinstance(mv, memoryview)
    assert len(ramp) == 4
    assert math.isclose(mv[0], 0.0) and math.isclose(mv[3], 4.5)

with lib.make_u8_pattern() as pat:
    mv = pat.memoryview()
    assert isinstance(mv, memoryview)
    assert list(mv) == [0, 3, 6, 9, 12, 15, 18, 21]

# 6. Zero-copy Particle.SoA -> per-column memoryviews + Particle.SoA.View round-trip
with lib.make_particles() as batch:
    assert len(batch) == 4
    assert isinstance(batch.x, memoryview) and isinstance(batch.y, memoryview) and isinstance(batch.mass, memoryview)
    assert math.isclose(batch.x[3], 7.0)
    assert math.isclose(batch.y[1], -2.5)
    assert math.isclose(batch.mass[2], 3.0, rel_tol=1e-6)
    view = ParticleSoAView(x=list(batch.x), y=list(batch.y), mass=list(batch.mass))
    assert math.isclose(lib.weighted_x_sum(view), 50.0)

print("PASS: Python 3 Issue #6 live test (docstrings, all rich types, memoryview OwnedSlice & std.SoA, multi-fails, refinements, defaults)!")

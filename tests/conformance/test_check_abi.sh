#!/bin/sh
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)"
PLASMA="${PLASMA_BIN:-$ROOT/target/plasma}"
BASE_IR="$ROOT/tests/conformance/bindings/conformance.plasma.ir.json"

if [ ! -x "$PLASMA" ]; then
    echo "error: plasma CLI not built at $PLASMA" >&2
    exit 1
fi

TMPDIR_ABI="$(mktemp -d "${TMPDIR:-/tmp}/plasma-abi-XXXXXX")"
trap 'rm -rf "$TMPDIR_ABI"' EXIT

echo "==> [check-abi 1/5] Identical contract -> exit 0"
"$PLASMA" check-abi "$BASE_IR" "$BASE_IR"

echo "==> [check-abi 2/5] Additive non-breaking function -> exit 0"
cat > "$TMPDIR_ABI/additive.blood" <<'EOF'
namespace demo
@derive(plasma_rt.Export)
pub fn ping(x: i64) -> i64 { x }
EOF
cat > "$TMPDIR_ABI/additive_v2.blood" <<'EOF'
namespace demo
@derive(plasma_rt.Export)
pub fn ping(x: i64) -> i64 { x }
@derive(plasma_rt.Export)
pub fn pong(x: i64) -> i64 { x + 1 }
EOF
"$PLASMA" generate "$TMPDIR_ABI/additive.blood" --out "$TMPDIR_ABI/v1" --targets c --no-wit >/dev/null
"$PLASMA" generate "$TMPDIR_ABI/additive_v2.blood" --out "$TMPDIR_ABI/v2" --targets c --no-wit >/dev/null
"$PLASMA" check-abi "$TMPDIR_ABI/v1/demo.plasma.ir.json" "$TMPDIR_ABI/v2/demo.plasma.ir.json"

echo "==> [check-abi 3/5] Breaking parameter type change -> exit 1"
cat > "$TMPDIR_ABI/breaking_param.blood" <<'EOF'
namespace demo
@derive(plasma_rt.Export)
pub fn ping(x: u64) -> i64 { x.to_i64() }
EOF
"$PLASMA" generate "$TMPDIR_ABI/breaking_param.blood" --out "$TMPDIR_ABI/v3" --targets c --no-wit >/dev/null
if "$PLASMA" check-abi "$TMPDIR_ABI/v1/demo.plasma.ir.json" "$TMPDIR_ABI/v3/demo.plasma.ir.json"; then
    echo "FAIL: expected check-abi to reject breaking parameter type change" >&2
    exit 1
fi

echo "==> [check-abi 4/5] Breaking removed exported function -> exit 1"
if "$PLASMA" check-abi "$TMPDIR_ABI/v2/demo.plasma.ir.json" "$TMPDIR_ABI/v1/demo.plasma.ir.json"; then
    echo "FAIL: expected check-abi to reject removed exported function" >&2
    exit 1
fi

echo "==> [check-abi 5/5] Breaking @repr(C) record layout change -> exit 1"
cat > "$TMPDIR_ABI/rec_v1.blood" <<'EOF'
namespace demo
@repr(C) @derive(Copy, Eq, plasma_rt.Data)
pub struct Pair { pub a: i32, pub b: i64 }
@derive(plasma_rt.Export)
pub fn take(p: Pair) -> i64 { p.b }
EOF
cat > "$TMPDIR_ABI/rec_v2.blood" <<'EOF'
namespace demo
@repr(C) @derive(Copy, Eq, plasma_rt.Data)
pub struct Pair { pub a: i64, pub b: i64 }
@derive(plasma_rt.Export)
pub fn take(p: Pair) -> i64 { p.b }
EOF
"$PLASMA" generate "$TMPDIR_ABI/rec_v1.blood" --out "$TMPDIR_ABI/r1" --targets c --no-wit >/dev/null
"$PLASMA" generate "$TMPDIR_ABI/rec_v2.blood" --out "$TMPDIR_ABI/r2" --targets c --no-wit >/dev/null
if "$PLASMA" check-abi "$TMPDIR_ABI/r1/demo.plasma.ir.json" "$TMPDIR_ABI/r2/demo.plasma.ir.json"; then
    echo "FAIL: expected check-abi to reject breaking @repr(C) layout change" >&2
    exit 1
fi

echo "PASS: plasma check-abi compatibility and breaking-change suite!"

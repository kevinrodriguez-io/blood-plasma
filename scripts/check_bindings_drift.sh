#!/usr/bin/env bash
# Regenerates all checked-in bindings & Blood FFI scaffolding and verifies zero git drift.
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
PLASMA="${PLASMA_BIN:-$ROOT/target/plasma}"
TARGETS="c,cpp,rust,swift,kotlin,ts,python,csharp,go"

if [ ! -x "$PLASMA" ]; then
    echo "error: plasma CLI not built at $PLASMA" >&2
    exit 1
fi

"$PLASMA" generate "$ROOT/fixtures/conformance/conformance.blood" \
    --out "$ROOT/tests/conformance/bindings" --targets "$TARGETS" --wit \
    --blood-out "$ROOT/fixtures/conformance/conformance_plasma_ffi.blood" >/dev/null

"$PLASMA" generate "$ROOT/benches/core/bench_core.blood" \
    --out "$ROOT/benches/bindings" --targets "$TARGETS" --wit \
    --blood-out "$ROOT/benches/core/plasma_bench_plasma_ffi.blood" >/dev/null

"$PLASMA" generate "$ROOT/examples/ledger/ledger.blood" \
    --out "$ROOT/examples/ledger/bindings" --targets "$TARGETS" --wit \
    --blood-out "$ROOT/examples/ledger/ledger_plasma_ffi.blood" >/dev/null

"$PLASMA" generate "$ROOT/apps/pulse/core/pulse.blood" \
    --out "$ROOT/apps/pulse/bindings" --targets "$TARGETS" --wit \
    --blood-out "$ROOT/apps/pulse/core/pulse_plasma_ffi.blood" >/dev/null

"$PLASMA" generate "$ROOT/examples/rich_ffi/rich.blood" \
    --out "$ROOT/examples/rich_ffi/bindings" --targets "$TARGETS" --wit \
    --blood-out "$ROOT/examples/rich_ffi/rich_plasma_ffi.blood" >/dev/null

git -C "$ROOT" diff --exit-code -- \
    tests/conformance/bindings \
    fixtures/conformance/conformance_plasma_ffi.blood \
    benches/bindings \
    benches/core/plasma_bench_plasma_ffi.blood \
    examples/ledger/bindings \
    examples/ledger/ledger_plasma_ffi.blood \
    apps/pulse/bindings \
    apps/pulse/core/pulse_plasma_ffi.blood \
    examples/rich_ffi/bindings \
    examples/rich_ffi/rich_plasma_ffi.blood

DIRTY_OR_UNTRACKED="$(git -C "$ROOT" status --porcelain -- \
    tests/conformance/bindings \
    fixtures/conformance/conformance_plasma_ffi.blood \
    benches/bindings \
    benches/core/plasma_bench_plasma_ffi.blood \
    examples/ledger/bindings \
    examples/ledger/ledger_plasma_ffi.blood \
    apps/pulse/bindings \
    apps/pulse/core/pulse_plasma_ffi.blood \
    examples/rich_ffi/bindings \
    examples/rich_ffi/rich_plasma_ffi.blood)"

if [ -n "$DIRTY_OR_UNTRACKED" ]; then
    echo "FAIL: unexpected untracked or modified generated files detected:" >&2
    printf '%s\n' "$DIRTY_OR_UNTRACKED" >&2
    exit 1
fi

echo "PASS: all checked-in bindings and Blood FFI scaffolding match plasma generate (0 drift)"

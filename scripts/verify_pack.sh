#!/bin/sh
# End-to-end verification of `plasma pack` across Apple, Web, Android, KMP,
# Python (abi3 + wheel), Rust (Cargo), Go (cgo + purego), C# (NuGet), and C++ (CMake).
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TARGET="$ROOT/target"
PACK="$TARGET/pack_ci"
PLASMA="$TARGET/plasma"

rm -rf "$PACK"
mkdir -p "$PACK"

echo "==> 1. Building self-hosted plasma CLI..."
blood build plasma.cli.main --release -o "$PLASMA"

echo "==> 2. Packing all 9 platforms for examples/ledger..."
"$PLASMA" pack apple "$ROOT/examples/ledger" --out "$PACK/apple" --zip
"$PLASMA" pack web "$ROOT/examples/ledger" --out "$PACK/web"
"$PLASMA" pack android "$ROOT/examples/ledger" --out "$PACK/android"
"$PLASMA" pack kmp "$ROOT/examples/ledger" --out "$PACK/kmp"
"$PLASMA" pack python "$ROOT/examples/ledger" --out "$PACK/python"
"$PLASMA" pack rust "$ROOT/examples/ledger" --out "$PACK/rust"
"$PLASMA" pack go "$ROOT/examples/ledger" --out "$PACK/go"
"$PLASMA" pack go "$ROOT/examples/ledger" --out "$PACK/go_purego" --purego
"$PLASMA" pack csharp "$ROOT/examples/ledger" --out "$PACK/csharp"
"$PLASMA" pack cpp "$ROOT/examples/ledger" --out "$PACK/cpp"

echo "==> 3. Verifying Apple XCFramework with swift build..."
swift build --package-path "$PACK/apple"

echo "==> 4. Verifying Web npm package (zero-bundler Node + browser-safe ESM)..."
node --input-type=module -e "
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const mjs = readFileSync('$PACK/web/ledger.mjs', 'utf8');
assert.ok(!/^import\\s+.*from\\s+\"node:/m.test(mjs), 'no top-level node: imports');
const { LedgerModule } = await import('$PACK/web/ledger.mjs');
const mod = await LedgerModule.loadDefault({
  auditSink: { feeOverride: (a) => a / 20n, onTx: (o, d) => 'web:' + o + ':' + d }
});
assert.equal(mod.addCents(150n, 275n), 425n);
assert.equal(mod.sumCandles([{ ts: 1n, open: 10, close: 12.5 }, { ts: 2n, open: 12.5, close: 15 }]), 5.0);
assert.equal(mod.auditedTransfer('CI', 1000n), 'web:CI:950|net=950|fee=50');
assert.equal(await mod.fetchQuoteAsync('BTC', 0n), 'QUOTE:BTC@0ms');
console.log('PASS: Web npm package');
"

echo "==> 5. Verifying Python abi3 C-extension + PEP 427 wheel..."
PYTHONPATH="$PACK/python" python3 -c "
import asyncio, glob, zipfile, hashlib, base64
import ledger
lib = ledger.load()
assert lib.abi3_enabled
assert lib.add_cents(150, 275) == 425
assert lib.sum_candles([ledger.Candle(ts=1, open=10.0, close=12.5)]) == 2.5
with lib.create_ledger('CI', 1000) as acct:
    assert acct.deposit(500, 'abi3') == 1500
assert asyncio.run(lib.fetch_quote_async('BTC', 0)) == 'QUOTE:BTC@0ms'
whls = glob.glob('$PACK/python/dist/*.whl')
assert len(whls) == 1
with zipfile.ZipFile(whls[0]) as zf:
    assert 'ledger/_ledger_native.abi3.so' in zf.namelist()
    assert 'ledger/__init__.pyi' in zf.namelist()
print('PASS: Python abi3 + wheel')
"

echo "==> 6. Verifying Rust Cargo crate..."
cargo check --manifest-path "$PACK/rust/Cargo.toml"

echo "==> 7. Verifying Go cgo auto-link & purego syntax..."
(cd "$PACK/go" && go build .)
gofmt -e "$PACK/go_purego/ledger.go" >/dev/null

echo "==> 8. Verifying Android AAR, KMP cinterop, C# NuGet, and C++ consumer..."
unzip -tq "$PACK/android/maven/ledger-plasma-0.1.0.aar"
test -f "$PACK/android/maven/ledger-plasma-0.1.0.pom"
test -f "$PACK/android/panama/src/main/java/blood/ledger/panama/LedgerPanama.java"
test -f "$PACK/kmp/src/nativeInterop/cinterop/ledger.def"
test -f "$PACK/kmp/native/ios/ios-arm64/libledger_plasma.a"
unzip -tq "$PACK/csharp/Blood.LedgerPlasma.0.1.0.nupkg"
clang++ -std=c++23 -Wall -Wextra -Werror -I"$PACK/cpp/include/ledger" \
  "$ROOT/examples/ledger/tests/test_cpp.cpp" \
  -L"$PACK/cpp/lib" -lledger_plasma -Wl,-rpath,"$PACK/cpp/lib" \
  -o "$PACK/test_cpp_pack"
"$PACK/test_cpp_pack"

rm -rf "$PACK"
echo ""
echo "ALL PLASMA PACK END-TO-END CHECKS PASSED!"

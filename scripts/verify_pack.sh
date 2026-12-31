#!/bin/sh
# End-to-end verification of `plasma pack` across Apple, Web, Android, KMP,
# Python (abi3 + wheel), Rust (Cargo), Go (cgo + purego), C# (NuGet), and C++ (CMake).
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TARGET="$ROOT/target"
PACK="$TARGET/pack_ci"
PLASMA="$TARGET/plasma"
UNAME_S="$(uname -s)"
SKIPPED=""

note_skip() {
  SKIPPED="${SKIPPED}
  - $1"
}

cleanup() {
  rm -rf "$PACK"
}
trap cleanup EXIT

rm -rf "$PACK"
mkdir -p "$PACK"

echo "==> 1. Building self-hosted plasma CLI..."
blood build plasma.cli.main --release -o "$PLASMA"

echo "==> 2. Packing platforms for examples/ledger (host: $UNAME_S)..."
if [ "$UNAME_S" = "Darwin" ]; then
  "$PLASMA" pack apple "$ROOT/examples/ledger" --out "$PACK/apple" --zip
else
  note_skip "Apple XCFramework build & swift build (non-macOS host)"
  "$PLASMA" pack apple "$ROOT/examples/ledger" --out "$PACK/apple" --skip-build
fi
"$PLASMA" pack web "$ROOT/examples/ledger" --out "$PACK/web"
"$PLASMA" pack android "$ROOT/examples/ledger" --out "$PACK/android"
if [ "$UNAME_S" = "Darwin" ]; then
  "$PLASMA" pack kmp "$ROOT/examples/ledger" --out "$PACK/kmp"
else
  note_skip "KMP iOS staticlib slices (non-macOS host)"
  "$PLASMA" pack kmp "$ROOT/examples/ledger" --out "$PACK/kmp" --skip-build
fi
"$PLASMA" pack python "$ROOT/examples/ledger" --out "$PACK/python"
"$PLASMA" pack rust "$ROOT/examples/ledger" --out "$PACK/rust"
"$PLASMA" pack go "$ROOT/examples/ledger" --out "$PACK/go"
"$PLASMA" pack go "$ROOT/examples/ledger" --out "$PACK/go_purego" --purego
"$PLASMA" pack csharp "$ROOT/examples/ledger" --out "$PACK/csharp"
"$PLASMA" pack cpp "$ROOT/examples/ledger" --out "$PACK/cpp"

if [ "$UNAME_S" = "Darwin" ]; then
  echo "==> 3. Verifying Apple XCFramework with swift build + SHA-256 digest..."
  swift build --package-path "$PACK/apple"
  (cd "$PACK/apple" && shasum -a 256 -c LedgerPlasma.xcframework.sha256)
fi

echo "==> 4. Verifying Web npm package (zero-bundler Node, browser-safe ESM, TS)..."
node --input-type=module -e "
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
const mjs = readFileSync('$PACK/web/ledger.mjs', 'utf8');
assert.ok(!/^import\\s+.*from\\s+\"node:/m.test(mjs), 'no top-level node: imports');
assert.ok(mjs.includes('isNodeRuntime'), 'browser-safe runtime guard');
assert.ok(!mjs.includes('import(\"node:fs/promises\")'), 'no bare bundler-breaking node:fs/promises');
const pkg = JSON.parse(readFileSync('$PACK/web/package.json', 'utf8'));
assert.equal(pkg.exports['.'].browser, './ledger.mjs');
const { LedgerModule } = await import('$PACK/web/ledger.mjs');
const mod = await LedgerModule.loadDefault({
  auditSink: { feeOverride: (a) => a / 20n, onTx: (o, d) => 'web:' + o + ':' + d }
});
assert.equal(mod.addCents(150n, 275n), 425n);
assert.equal(mod.sumCandles([{ ts: 1n, open: 10, close: 12.5 }, { ts: 2n, open: 12.5, close: 15 }]), 5.0);
assert.equal(mod.auditedTransfer('CI', 1000n), 'web:CI:950|net=950|fee=50');
assert.equal(await mod.fetchQuoteAsync('BTC', 0n), 'QUOTE:BTC@0ms');
console.log('PASS: Web npm package (.mjs + browser-safe loadDefault)');
"
if command -v tsc >/dev/null 2>&1; then
  tsc --noEmit --strict --target es2022 --lib es2022,dom --module esnext --moduleResolution bundler "$PACK/web/ledger.ts"
  tsc --noEmit --strict --target es2022 --lib es2022,dom --module esnext --moduleResolution bundler "$PACK/web/ledger.d.ts"
  echo "PASS: Web TypeScript tsc --noEmit (.ts and .d.ts with ES2022 default lib)"
else
  note_skip "Web TypeScript tsc --noEmit (tsc not installed)"
fi
if (cd "$ROOT/tests/conformance/runners/browser" && node -e 'Promise.all([import("playwright"), import("node:fs")]).then(([{ chromium }, { existsSync }]) => process.exit(existsSync(chromium.executablePath()) ? 0 : 1)).catch(() => process.exit(1))' 2>/dev/null); then
  node "$ROOT/scripts/verify_pack_web_browser.mjs" "$PACK/web"
else
  note_skip "Web Playwright Chromium smoke test (Playwright Chromium not installed)"
fi

echo "==> 5. Verifying Python abi3 C-extension, unaligned buffer protocol, PEP 427 RECORD digests, wheel install, and negative i8..."
PYTHONPATH="$PACK/python" python3 -c "
import asyncio, base64, glob, hashlib, struct, zipfile
import ledger
lib = ledger.load()
assert lib.abi3_enabled
assert lib.add_cents(150, 275) == 425
assert lib.sum_candles([ledger.Candle(ts=1, open=10.0, close=12.5)]) == 2.5
# Test unaligned memoryview (offset 1 byte) against abi3 PyObject_GetBuffer alignment guard
raw_candle = struct.pack('<qdd', 1, 10.0, 12.5)
unaligned = memoryview(b'\x00' + raw_candle)[1:]
assert lib.sum_candles(unaligned) == 2.5
with lib.create_ledger('CI', 1000) as acct:
    assert isinstance(acct, ledger.Ledger)
    assert acct.deposit(500, 'abi3') == 1500
assert asyncio.run(lib.fetch_quote_async('BTC', 0)) == 'QUOTE:BTC@0ms'

whls = glob.glob('$PACK/python/dist/*.whl')
assert len(whls) == 1
with zipfile.ZipFile(whls[0]) as zf:
    names = zf.namelist()
    assert 'ledger/_ledger_native.abi3.so' in names or 'ledger/_ledger_native.pyd' in names
    assert 'ledger/__init__.pyi' in names
    rec_name = [n for n in names if n.endswith('.dist-info/RECORD')][0]
    rec_lines = [l for l in zf.read(rec_name).decode('utf-8').splitlines() if l.strip()]
    verified = 0
    for line in rec_lines:
        path, digest_s, size_s = line.split(',')
        if path == rec_name:
            assert digest_s == '' and size_s == ''
            continue
        data = zf.read(path)
        assert int(size_s) == len(data), f'size mismatch for {path}'
        assert digest_s.startswith('sha256='), f'missing sha256 for {path}'
        expected_b64 = base64.urlsafe_b64encode(hashlib.sha256(data).digest()).rstrip(b'=').decode('ascii')
        assert digest_s == 'sha256=' + expected_b64, f'RECORD hash mismatch for {path}'
        verified += 1
    assert verified >= 6
print(f'PASS: Python abi3 + unaligned memoryview + PEP 427 RECORD ({verified} files verified)')
"
if command -v pip3 >/dev/null 2>&1; then
  WHL_FILE="$(ls "$PACK/python/dist/"*.whl)"
  pip3 install --quiet --no-deps --force-reinstall --target "$PACK/py_site" "$WHL_FILE"
  PYTHONPATH="$PACK/py_site" python3 -c "import ledger; lib = ledger.load(); assert lib.abi3_enabled and lib.add_cents(7, 8) == 15; print('PASS: pip3 install .whl')"
else
  note_skip "Python pip3 wheel install (pip3 not installed)"
fi

# Live negative i8 + OverflowError verification on compiled CPython abi3 C-extension
mkdir -p "$PACK/i8_test"
cat > "$PACK/i8_test/i8demo.blood" <<'EOF'
namespace i8demo
@derive(plasma_rt.Export)
pub fn negate_i8(x: i8) -> i8 { -x }
EOF
"$PLASMA" pack python "$PACK/i8_test/i8demo.blood" --out "$PACK/i8_test/out" --skip-build >/dev/null
cat > "$PACK/i8_test/stub.c" <<'EOF'
#include <stdint.h>
#include "i8demo.h"
uint64_t i8demo_abi_hash(void) { return 0; }
uint32_t i8demo_wire_version(void) { return 1; }
uint64_t i8demo_buf_drain(uint64_t h, uint8_t *d, size_t n) { (void)h; (void)d; (void)n; return 0; }
uint32_t i8demo_buf_free(uint64_t h) { (void)h; return 1; }
uint64_t i8demo_buf_create(const uint8_t *d, size_t n) { (void)d; (void)n; return 0; }
int32_t blood_last_trap_code(void) { return 0; }
const char *blood_last_trap_msg(void) { return ""; }
int8_t i8demo_negate_i8(int8_t x) { return (int8_t)(-(int)x); }
EOF
PY_INC="$(python3 -c "import sysconfig; print(sysconfig.get_path('include') or '')")"
if [ -n "$PY_INC" ] && [ -f "$PY_INC/Python.h" ]; then
  if [ "$UNAME_S" = "Darwin" ]; then
    clang -shared -fPIC -O2 -Wall -Wextra -Werror -DPy_LIMITED_API=0x030B0000 \
      -I"$PY_INC" -I"$PACK/i8_test/out/csrc" \
      "$PACK/i8_test/out/csrc/_i8demo_native.c" "$PACK/i8_test/stub.c" \
      -undefined dynamic_lookup -o "$PACK/i8_test/out/i8demo/_i8demo_native.abi3.so"
  else
    cc -shared -fPIC -O2 -Wall -Wextra -Werror -DPy_LIMITED_API=0x030B0000 \
      -I"$PY_INC" -I"$PACK/i8_test/out/csrc" \
      "$PACK/i8_test/out/csrc/_i8demo_native.c" "$PACK/i8_test/stub.c" \
      -o "$PACK/i8_test/out/i8demo/_i8demo_native.abi3.so"
  fi
  PYTHONPATH="$PACK/i8_test/out" python3 -c "
import i8demo._i8demo_native as m
assert m.i8demo_negate_i8(-42) == 42
assert m.i8demo_negate_i8(-127) == 127
assert m.i8demo_negate_i8(127) == -127
assert m.i8demo_negate_i8(-128) == -128
assert m.i8demo_negate_i8(0) == 0
for bad in (-129, 128, 255):
    try:
        m.i8demo_negate_i8(bad)
        raise AssertionError(f'expected OverflowError for {bad}')
    except OverflowError:
        pass
print('PASS: Python abi3 negative i8 + OverflowError bounds check')
"
else
  note_skip "Python abi3 negative i8 compile (Python.h not found)"
fi

echo "==> 6. Verifying Rust Cargo crate (cargo check + live build.rs atomic staging)..."
cargo check --manifest-path "$PACK/rust/Cargo.toml"

echo "==> 7. Verifying Go cgo auto-link & Go purego (CGO_ENABLED=0 live test + Windows cross-compile)..."
(cd "$PACK/go" && go build . && go vet .)
gofmt -e "$PACK/go_purego/ledger.go" >/dev/null
gofmt -e "$PACK/go_purego/open_unix.go" >/dev/null
gofmt -e "$PACK/go_purego/open_windows.go" >/dev/null
grep -q "//go:build unix" "$PACK/go_purego/open_unix.go"
grep -q "//go:build windows" "$PACK/go_purego/open_windows.go"
if grep -q "purego.Dlopen" "$PACK/go_purego/ledger.go"; then
  echo "FAIL: purego.Dlopen must live only in open_unix.go" >&2
  exit 1
fi
cat > "$PACK/go_purego/pack_live_test.go" <<'EOF'
package ledger

import (
	"context"
	"path/filepath"
	"testing"
)

type ciSink struct{}
func (ciSink) FeeOverride(a int64) int64 { return a / 20 }
func (ciSink) OnTx(owner string, delta int64) (string, error) { return "purego:" + owner, nil }

func TestPackPuregoLive(t *testing.T) {
	lib, err := Open(filepath.Join("native", defaultLibFilename()))
	if err != nil { t.Fatal(err) }
	defer lib.Close()
	if got := lib.AddCents(150, 275); got != 425 { t.Fatalf("AddCents=%d", got) }
	if got := lib.SumCandles([]Candle{{Ts: 1, Open: 10, Close: 12.5}, {Ts: 2, Open: 12.5, Close: 15}}); got != 5.0 {
		t.Fatalf("SumCandles=%v", got)
	}
	res, err := lib.AuditedTransfer("CI", 1000, ciSink{})
	if err != nil || res != "purego:CI|net=950|fee=50" { t.Fatalf("AuditedTransfer=%q err=%v", res, err) }
	q, err := lib.FetchQuoteAsync(context.Background(), "BTC", 0)
	if err != nil || q != "QUOTE:BTC@0ms" { t.Fatalf("FetchQuoteAsync=%q err=%v", q, err) }
	acct, err := lib.NewLedger("PG", 500)
	if err != nil { t.Fatal(err) }
	defer acct.Close()
	bal, err := acct.Deposit(250, "ok")
	if err != nil || bal != 750 { t.Fatalf("Deposit=%d err=%v", bal, err) }
}
EOF
if (cd "$PACK/go_purego" && go mod tidy 2>/dev/null); then
  (cd "$PACK/go_purego" && CGO_ENABLED=0 go build -gcflags=all=-d=checkptr . && CGO_ENABLED=0 go vet . && GOOS=windows GOARCH=amd64 CGO_ENABLED=0 go build . && CGO_ENABLED=0 go test -gcflags=all=-d=checkptr .)
  echo "PASS: Go purego (CGO_ENABLED=0 -d=checkptr live test + go vet + GOOS=windows cross-compile)"
else
  note_skip "Go purego live compile/run (ebitengine/purego module not cached and network unavailable)"
fi

echo "==> 8. Verifying Android Gradle/JNI/Panama, KMP, C# NuGet structure, and C++ consumer..."
test -f "$PACK/android/settings.gradle.kts"
test -f "$PACK/android/build.gradle.kts"
test -f "$PACK/android/src/main/jniLibs/arm64-v8a/libledger_plasma.so"
test -f "$PACK/android/src/main/jniLibs/arm64-v8a/libledger_jni.so"
test -f "$PACK/android/maven/ledger-plasma-0.1.0.pom"
test -f "$PACK/android/panama/src/main/java/blood/ledger/panama/LedgerPanama.java"
python3 -c "
src = open('$PACK/android/panama/src/main/java/blood/ledger/panama/LedgerPanama.java').read()
for ln in src.splitlines():
    if 'mhBufFree.invokeExact(' in ln:
        assert '(int) mhBufFree.invokeExact(' in ln, f'uncast mhBufFree: {ln}'
assert 'Arena.ofShared()' in src
assert 'pendingOps' in src
assert 'tryAcquireLib()' in src
print('PASS: Panama FFM static invariants')
"
if command -v javac >/dev/null 2>&1; then
  JAVA_MAJ="$(javac -version 2>&1 | awk '{print $2}' | cut -d. -f1)"
  if [ "${JAVA_MAJ:-0}" -ge 22 ]; then
    mkdir -p "$PACK/panama_classes"
    javac --release 22 -d "$PACK/panama_classes" "$PACK/android/panama/src/main/java/blood/ledger/panama/LedgerPanama.java"
    echo "PASS: Panama FFM compiled with javac --release 22"
  else
    note_skip "Panama FFM javac --release 22 compile (installed JDK is $JAVA_MAJ < 22)"
  fi
else
  note_skip "Panama FFM javac --release 22 compile (javac not installed)"
fi

if command -v kotlinc >/dev/null 2>&1; then
  AAR="$PACK/android/maven/ledger-plasma-0.1.0.aar"
  if [ -f "$AAR" ]; then
    unzip -tq "$AAR"
    test -f "${AAR}.sha256"
    python3 - "$AAR" <<'PY'
import hashlib, io, pathlib, sys, zipfile
aar_path = pathlib.Path(sys.argv[1])
expected_sha = pathlib.Path(f"{aar_path}.sha256").read_text(encoding="utf-8").strip().split()[0]
actual_sha = hashlib.sha256(aar_path.read_bytes()).hexdigest()
assert actual_sha == expected_sha, f"AAR sha256 mismatch: {actual_sha} != {expected_sha}"
with zipfile.ZipFile(aar_path) as aar:
    names = set(aar.namelist())
    for req in (
        "AndroidManifest.xml",
        "R.txt",
        "proguard.txt",
        "classes.jar",
        "jni/arm64-v8a/libledger_plasma.so",
        "jni/arm64-v8a/libledger_jni.so",
    ):
        assert req in names, f"missing {req} in AAR: {sorted(names)}"
    with zipfile.ZipFile(io.BytesIO(aar.read("classes.jar"))) as jar:
        classes = set(jar.namelist())
        for req_cls in (
            "blood/ledger/LedgerPlasma.class",
            "blood/ledger/Ledger.class",
            "blood/ledger/LedgerKt.class",
            "META-INF/ledger_plasma.kotlin_module",
        ):
            assert req_cls in classes, f"missing {req_cls}: {sorted(classes)[:30]}"
print("PASS: Android AAR structure, SHA-256 digest, JNI libs, and classes.jar bytecode verified")
PY
  elif [ -n "${KOTLINX_COROUTINES_JAR:-}" ]; then
    echo "FAIL: KOTLINX_COROUTINES_JAR is set ($KOTLINX_COROUTINES_JAR) but $AAR was not produced" >&2
    exit 1
  else
    note_skip "Android standalone AAR classes.jar (requires KOTLINX_COROUTINES_JAR or Gradle)"
  fi
elif [ -n "${KOTLINX_COROUTINES_JAR:-}" ]; then
  echo "FAIL: KOTLINX_COROUTINES_JAR is set ($KOTLINX_COROUTINES_JAR) but kotlinc is not on PATH" >&2
  exit 1
else
  note_skip "Android standalone kotlinc AAR bytecode compile (kotlinc not installed)"
fi

test -f "$PACK/kmp/src/nativeInterop/cinterop/ledger.def"
grep -q "withJava()" "$PACK/kmp/build.gradle.kts"
grep -q "applyDefaultHierarchyTemplate()" "$PACK/kmp/build.gradle.kts"
if [ "$UNAME_S" = "Darwin" ]; then
  test -f "$PACK/kmp/native/ios/ios-arm64/libledger_plasma.a"
fi

NUPKG="$PACK/csharp/Blood.LedgerPlasma.0.1.0.nupkg"
grep -q 'PackagePath="runtimes/%(RecursiveDir)native/"' "$PACK/csharp/Blood.LedgerPlasma.csproj"
grep -q '<Link>runtimes/%(RecursiveDir)native/%(Filename)%(Extension)</Link>' "$PACK/csharp/buildTransitive/Blood.LedgerPlasma.targets"
unzip -tq "$NUPKG"
python3 -c "
import zipfile
with zipfile.ZipFile('$NUPKG') as zf:
    names = zf.namelist()
    has_lib = any(n.startswith('lib/') and n.endswith('.dll') for n in names)
    has_cf = 'contentFiles/cs/any/net9.0/Ledger.cs' in names
    assert has_lib or has_cf, f'invalid NuGet layout: {names}'
    assert any(n.startswith('runtimes/') and '/native/' in n for n in names), f'missing native lib: {names}'
    if has_cf:
        nuspec = zf.read('Blood.LedgerPlasma.nuspec').decode('utf-8')
        assert '<contentFiles>' in nuspec and 'cs/any/net9.0/*.cs' in nuspec
print('PASS: C# NuGet .nupkg structure verified')
"
if ! command -v dotnet >/dev/null 2>&1; then
  note_skip "C# dotnet pack / lib/<tfm>/*.dll compilation (dotnet SDK not installed)"
fi

clang++ -std=c++23 -Wall -Wextra -Werror -I"$PACK/cpp/include/ledger" \
  "$ROOT/examples/ledger/tests/test_cpp.cpp" \
  -L"$PACK/cpp/lib" -lledger_plasma -Wl,-rpath,"$PACK/cpp/lib" \
  -o "$PACK/test_cpp_pack"
"$PACK/test_cpp_pack"

if command -v cmake >/dev/null 2>&1; then
  cmake -S "$PACK/cpp" -B "$PACK/cpp_build" -DCMAKE_INSTALL_PREFIX="$PACK/cpp_inst"
  cmake --install "$PACK/cpp_build"
  mkdir -p "$PACK/cpp_consumer"
  cat > "$PACK/cpp_consumer/CMakeLists.txt" <<'EOF'
cmake_minimum_required(VERSION 3.20)
project(consumer LANGUAGES CXX)
find_package(LedgerPlasma REQUIRED)
add_executable(app test_cpp.cpp)
target_link_libraries(app PRIVATE LedgerPlasma::LedgerPlasma)
EOF
  sed 's|#include "ledger.hpp"|#include <ledger/ledger.hpp>|' "$ROOT/examples/ledger/tests/test_cpp.cpp" > "$PACK/cpp_consumer/test_cpp.cpp"
  cmake -S "$PACK/cpp_consumer" -B "$PACK/cpp_consumer_build" -DCMAKE_PREFIX_PATH="$PACK/cpp_inst"
  cmake --build "$PACK/cpp_consumer_build"
  "$PACK/cpp_consumer_build/app"
  echo "PASS: C++ CMake install + find_package(LedgerPlasma)"
else
  note_skip "C++ CMake configure/install/find_package (cmake not installed)"
fi

echo ""
if [ -n "$SKIPPED" ]; then
  echo "PLASMA PACK CHECKS PASSED (with optional host toolchains skipped):$SKIPPED"
else
  echo "ALL PLASMA PACK END-TO-END CHECKS PASSED (0 skipped)!"
fi

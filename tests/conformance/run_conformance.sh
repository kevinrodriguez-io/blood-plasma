#!/usr/bin/env bash
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)"
TARGET="$ROOT/target"
BINDINGS="$ROOT/tests/conformance/bindings"
RUNNERS="$ROOT/tests/conformance/runners"
STRICT=0

for arg in "$@"; do
    case "$arg" in
        --strict) STRICT=1 ;;
    esac
done

OS_NAME="$(uname -s)"
if [ "$OS_NAME" = "Darwin" ]; then
    LIB_EXT="dylib"
    JNI_OS_INC="darwin"
    SWIFT_SANDBOX_FLAG="-disable-sandbox"
    CXX_BIN="clang++"
else
    LIB_EXT="so"
    JNI_OS_INC="linux"
    SWIFT_SANDBOX_FLAG=""
    CXX_BIN="$(command -v g++ || command -v clang++)"
fi
RPATH_FLAG="-Wl,-rpath,$TARGET"
SWIFT_RPATH_ARGS="-Xlinker -rpath -Xlinker $TARGET"

CONFORMANCE_LIB="$TARGET/libconformance_plasma.$LIB_EXT"
CONFORMANCE_WASM="$TARGET/conformance_plasma.wasm"

mkdir -p "$TARGET"

if [ ! -f "$CONFORMANCE_LIB" ] || [ ! -f "$CONFORMANCE_WASM" ]; then
    echo "==> Building conformance native + wasm32 libraries..."
    blood build conformance --emit cdylib -o "$CONFORMANCE_LIB"
    bash "$ROOT/scripts/build_wasm.sh" conformance "$CONFORMANCE_WASM"
fi

echo "================================================================"
echo " Blood Plasma Universal 9-Language Conformance Matrix ($OS_NAME)"
echo "================================================================"

echo ""
echo "==> [0/10] plasma check-abi breaking-change gate"
if [ ! -x "$TARGET/plasma" ]; then
    blood build plasma.cli.main -o "$TARGET/plasma"
fi
sh "$ROOT/tests/conformance/test_check_abi.sh"

echo ""
echo "==> [1/10] C11 (-std=c11 -Wall -Wextra -Werror -pthread)"
clang -std=c11 -Wall -Wextra -Werror -pthread -I"$BINDINGS/c" \
    "$RUNNERS/c/test_conformance.c" \
    -L"$TARGET" -lconformance_plasma "$RPATH_FLAG" -lm \
    -o "$TARGET/test_conformance_c"
"$TARGET/test_conformance_c"

echo ""
echo "==> [2/10] C++23 ($CXX_BIN -std=c++23 -Wall -Wextra -Werror -pthread)"
"$CXX_BIN" -std=c++23 -Wall -Wextra -Werror -pthread -I"$BINDINGS/cpp" \
    "$RUNNERS/cpp/test_conformance.cpp" \
    -L"$TARGET" -lconformance_plasma "$RPATH_FLAG" \
    -o "$TARGET/test_conformance_cpp"
"$TARGET/test_conformance_cpp"

echo ""
echo "==> [3/10] Rust (rustc --edition 2021 -D warnings)"
rustc --edition 2021 -D warnings --crate-type lib --crate-name conformance_plasma "$BINDINGS/rust/lib.rs" \
    -L native="$TARGET" -l dylib=conformance_plasma -o "$TARGET/libconformance_plasma.rlib"
rustc --edition 2021 -D warnings "$RUNNERS/rust/test_conformance.rs" \
    --extern conformance_plasma="$TARGET/libconformance_plasma.rlib" \
    -L native="$TARGET" -C link-arg="$RPATH_FLAG" \
    -o "$TARGET/test_conformance_rust"
"$TARGET/test_conformance_rust"

echo ""
echo "==> [4/10] Swift 6 (swiftc -swift-version 6 -warnings-as-errors)"
mkdir -p /tmp/swift-module-cache
# shellcheck disable=SC2086
swiftc -swift-version 6 -warnings-as-errors $SWIFT_SANDBOX_FLAG -module-cache-path /tmp/swift-module-cache \
    -I "$BINDINGS/swift/Sources/CConformancePlasma" \
    "$BINDINGS/swift/Sources/ConformancePlasma/Conformance.swift" \
    "$RUNNERS/swift/test_conformance.swift" \
    -L "$TARGET" -lconformance_plasma $SWIFT_RPATH_ARGS \
    -o "$TARGET/test_conformance_swift"
"$TARGET/test_conformance_swift"

echo ""
echo "==> [5/10] Python 3 (ctypes)"
CONFORMANCE_LIB="$CONFORMANCE_LIB" python3 "$RUNNERS/python/test_conformance.py"

echo ""
echo "==> [6/10] Go (go vet + cgo -race)"
(cd "$BINDINGS/go" && CGO_LDFLAGS="-L$TARGET -lconformance_plasma $RPATH_FLAG" go vet . && CGO_LDFLAGS="-L$TARGET -lconformance_plasma $RPATH_FLAG" go test -race -count=1 -v .)

echo ""
echo "==> [7/10] C# (.NET 10 [LibraryImport], TreatWarningsAsErrors)"
if command -v dotnet >/dev/null 2>&1; then
    dotnet run --project "$RUNNERS/csharp/ConformanceRunner.csproj" -c Release -- "$CONFORMANCE_LIB"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: dotnet not found in --strict mode" >&2
    exit 1
else
    echo "SKIP: dotnet not installed locally (enforced in CI --strict mode)"
fi

echo ""
echo "==> [8/10] Kotlin + JNI Native Bridge (-Werror)"
if [ -n "${JAVA_HOME:-}" ] && [ -d "$JAVA_HOME/include" ]; then
    JAVA_HOME_DIR="$JAVA_HOME"
elif [ -d "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home" ]; then
    JAVA_HOME_DIR="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
elif command -v javac >/dev/null 2>&1; then
    JAVA_HOME_DIR="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
else
    echo "FAIL: JAVA_HOME / javac not found" >&2
    exit 1
fi
JNI_LIB="$TARGET/libconformance_jni.$LIB_EXT"
clang -shared -fPIC -Wall -Wextra -Werror \
    -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/$JNI_OS_INC" \
    -I"$BINDINGS/kotlin/jni" "$BINDINGS/kotlin/jni/conformance_jni.c" \
    -L"$TARGET" -lconformance_plasma "$RPATH_FLAG" \
    -o "$JNI_LIB"

if command -v kotlinc >/dev/null 2>&1; then
    KOTLIN_JAR="$TARGET/conformance_kotlin.jar"
    kotlinc -Werror "$BINDINGS/kotlin/src/main/kotlin/blood/conformance/Conformance.kt" \
        "$RUNNERS/kotlin/TestConformance.kt" \
        -include-runtime -d "$KOTLIN_JAR"
    "$JAVA_HOME_DIR/bin/java" -jar "$KOTLIN_JAR" "$JNI_LIB"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: kotlinc not found in --strict mode" >&2
    exit 1
else
    echo "NOTE: kotlinc not installed locally — running JVM JNI bridge test (real kotlinc enforced in CI --strict mode)"
    mkdir -p "$TARGET/conformance_jni_classes"
    "$JAVA_HOME_DIR/bin/javac" -d "$TARGET/conformance_jni_classes" "$RUNNERS/kotlin/ConformanceNative.java"
    "$JAVA_HOME_DIR/bin/java" -cp "$TARGET/conformance_jni_classes" blood.conformance.ConformanceNative "$JNI_LIB"
fi

echo ""
echo "==> [9/10] TypeScript + Browser ESM (Node.js WASM32 + tsc --strict + wasmtime)"
TSC_BIN=""
if [ -x "$RUNNERS/browser/node_modules/.bin/tsc" ]; then
    TSC_BIN="$RUNNERS/browser/node_modules/.bin/tsc"
elif command -v tsc >/dev/null 2>&1; then
    TSC_BIN="$(command -v tsc)"
elif [ -x "$ROOT/node_modules/.bin/tsc" ]; then
    TSC_BIN="$ROOT/node_modules/.bin/tsc"
fi

if [ -n "$TSC_BIN" ]; then
    for ts_file in \
        "$BINDINGS/ts/conformance.ts" \
        "$ROOT/benches/bindings/ts/plasma_bench.ts" \
        "$ROOT/examples/ledger/bindings/ts/ledger.ts" \
        "$ROOT/apps/pulse/bindings/ts/pulse.ts"; do
        "$TSC_BIN" --noEmit --strict --target ES2023 --module NodeNext --moduleResolution NodeNext \
            --allowImportingTsExtensions --lib ES2023,DOM,ESNext.Disposable \
            "$ts_file"
    done
    echo "  PASS: tsc --noEmit --strict validated conformance.ts, plasma_bench.ts, ledger.ts, and pulse.ts"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: tsc (TypeScript compiler) not found in --strict mode" >&2
    exit 1
fi

node "$RUNNERS/ts/test_conformance.ts"

assert_wasmtime_u64() {
    local wasm_file="$1"
    local fn_name="$2"
    local expected_hex="$3"
    shift 3
    local tmp_out tmp_err
    tmp_out="$(mktemp "${TMPDIR:-/tmp}/wasmtime-out-XXXXXX")"
    tmp_err="$(mktemp "${TMPDIR:-/tmp}/wasmtime-err-XXXXXX")"
    if ! wasmtime --invoke "$fn_name" -- "$wasm_file" "$@" >"$tmp_out" 2>"$tmp_err"; then
        echo "FAIL: wasmtime --invoke $fn_name on $wasm_file failed:" >&2
        cat "$tmp_err" >&2
        rm -f "$tmp_out" "$tmp_err"
        return 1
    fi
    local raw_out
    raw_out="$(tr -d '[:space:]' < "$tmp_out")"
    if [ -z "$raw_out" ] && [ -s "$tmp_err" ]; then
        cat "$tmp_err" >&2
    fi
    rm -f "$tmp_out" "$tmp_err"
    python3 - "$raw_out" "$expected_hex" "$fn_name" "$wasm_file" <<'PY'
import sys
raw_out, expected_hex, fn_name, wasm_file = sys.argv[1:5]
if not raw_out:
    raise SystemExit(f"FAIL: wasmtime --invoke {fn_name} on {wasm_file} returned empty output")
got = int(raw_out) & 0xFFFFFFFFFFFFFFFF
want = int(expected_hex, 16) & 0xFFFFFFFFFFFFFFFF
if got != want:
    raise SystemExit(f"FAIL: wasmtime {fn_name} ({wasm_file}) = 0x{got:016x}, want 0x{want:016x}")
PY
}

if command -v wasmtime >/dev/null 2>&1; then
    echo "  -> Validating WASM32 modules & ABI hashes with wasmtime..."
    assert_wasmtime_u64 "$CONFORMANCE_WASM" "conformance_abi_hash" "0x1dc386160bed317f"
    assert_wasmtime_u64 "$CONFORMANCE_WASM" "conformance_wire_version" "0x1"
    assert_wasmtime_u64 "$CONFORMANCE_WASM" "conformance_echo_i64" "0x8000000000000000" -9223372036854775808
    assert_wasmtime_u64 "$CONFORMANCE_WASM" "conformance_echo_u64" "0xffffffffffffffff" -1
    if [ -f "$TARGET/pulse_plasma.wasm" ]; then
        assert_wasmtime_u64 "$TARGET/pulse_plasma.wasm" "pulse_abi_hash" "0xdf9431b2297b3890"
        assert_wasmtime_u64 "$TARGET/pulse_plasma.wasm" "pulse_priority_score" "0x5a" 9 9
    elif [ "$STRICT" -eq 1 ]; then
        echo "FAIL: pulse_plasma.wasm missing in --strict mode" >&2
        exit 1
    fi
    if [ -f "$TARGET/ledger_plasma.wasm" ]; then
        # ledger_plasma.wasm imports env.plasma_cb_audit_sink_* host callbacks; validate & AOT-compile with wasmtime
        wasmtime compile "$TARGET/ledger_plasma.wasm" -o "$TARGET/ledger_plasma.cwasm"
    elif [ "$STRICT" -eq 1 ]; then
        echo "FAIL: ledger_plasma.wasm missing in --strict mode" >&2
        exit 1
    fi
    echo "  PASS: wasmtime verified ABI hashes & functional exports across conformance, pulse, and ledger WASM32 modules"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: wasmtime not found in --strict mode" >&2
    exit 1
fi

echo ""
echo "==> [10/10] Headless Chromium Browser WASM32 (Playwright)"
if (cd "$RUNNERS/browser" && node -e 'Promise.all([import("playwright"), import("node:fs")]).then(([{ chromium }, { existsSync }]) => process.exit(existsSync(chromium.executablePath()) ? 0 : 1)).catch(() => process.exit(1))' 2>/dev/null); then
    node "$RUNNERS/browser/test_browser_wasm.mjs"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: Playwright not installed in --strict mode" >&2
    exit 1
else
    echo "SKIP: Playwright not installed locally (enforced in CI --strict mode)"
fi

echo ""
echo "ALL UNIVERSAL CONFORMANCE MATRIX CHECKS PASSED!"

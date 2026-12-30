#!/bin/sh
set -eu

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
    RPATH_FLAG="-Wl,-rpath,$TARGET"
    SWIFT_RPATH_ARGS="-Xlinker -rpath -Xlinker $TARGET"
else
    LIB_EXT="so"
    JNI_OS_INC="linux"
    RPATH_FLAG="-Wl,-rpath,$TARGET"
    SWIFT_RPATH_ARGS="-Xlinker -rpath -Xlinker $TARGET"
fi

CONFORMANCE_LIB="$TARGET/libconformance_plasma.$LIB_EXT"
CONFORMANCE_WASM="$TARGET/conformance_plasma.wasm"

mkdir -p "$TARGET"

if [ ! -f "$CONFORMANCE_LIB" ] || [ ! -f "$CONFORMANCE_WASM" ]; then
    echo "==> Building conformance native + wasm32 libraries..."
    blood build conformance --emit cdylib -o "$CONFORMANCE_LIB"
    BLOOD_WASM_LD="$ROOT/scripts/blood_wasm_ld.sh" blood build conformance --target wasm32-unknown-unknown --emit cdylib -o "$CONFORMANCE_WASM"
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
echo "==> [2/10] C++23 (-std=c++23 -Wall -Wextra -Werror -pthread)"
clang++ -std=c++23 -Wall -Wextra -Werror -pthread -I"$BINDINGS/cpp" \
    "$RUNNERS/cpp/test_conformance.cpp" \
    -L"$TARGET" -lconformance_plasma "$RPATH_FLAG" \
    -o "$TARGET/test_conformance_cpp"
"$TARGET/test_conformance_cpp"

echo ""
echo "==> [3/10] Rust (rustc --edition 2021)"
rustc --edition 2021 --crate-type lib --crate-name conformance_plasma "$BINDINGS/rust/lib.rs" \
    -L native="$TARGET" -l dylib=conformance_plasma -o "$TARGET/libconformance_plasma.rlib"
rustc --edition 2021 "$RUNNERS/rust/test_conformance.rs" \
    --extern conformance_plasma="$TARGET/libconformance_plasma.rlib" \
    -L native="$TARGET" -C link-arg="$RPATH_FLAG" \
    -o "$TARGET/test_conformance_rust"
"$TARGET/test_conformance_rust"

echo ""
echo "==> [4/10] Swift 6 (swiftc -swift-version 6)"
mkdir -p /tmp/swift-module-cache
if [ "$OS_NAME" = "Darwin" ]; then
    SWIFT_SANDBOX_FLAG="-disable-sandbox"
else
    SWIFT_SANDBOX_FLAG=""
fi
# shellcheck disable=SC2086
swiftc -swift-version 6 $SWIFT_SANDBOX_FLAG -module-cache-path /tmp/swift-module-cache \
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
echo "==> [6/10] Go (cgo -race)"
(cd "$BINDINGS/go" && CGO_LDFLAGS="-L$TARGET -lconformance_plasma $RPATH_FLAG" go test -race -count=1 -v .)

echo ""
echo "==> [7/10] C# (.NET 9+/10 [LibraryImport])"
if command -v dotnet >/dev/null 2>&1; then
    dotnet run --project "$RUNNERS/csharp/ConformanceRunner.csproj" -c Release -- "$CONFORMANCE_LIB"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: dotnet not found in --strict mode" >&2
    exit 1
else
    echo "SKIP: dotnet not installed locally (enforced in CI --strict mode)"
fi

echo ""
echo "==> [8/10] Kotlin + JNI Native Bridge"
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
    kotlinc "$BINDINGS/kotlin/src/main/kotlin/blood/conformance/Conformance.kt" \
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
echo "==> [9/10] TypeScript + Browser ESM (Node.js WASM32)"
node "$RUNNERS/ts/test_conformance.ts"
if command -v wasmtime >/dev/null 2>&1; then
    echo "  -> Validating WASM32 module with wasmtime..."
    wasmtime --invoke conformance_abi_hash "$CONFORMANCE_WASM" >/dev/null
    echo "  PASS: wasmtime validated conformance_plasma.wasm"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: wasmtime not found in --strict mode" >&2
    exit 1
fi

echo ""
echo "==> [10/10] Headless Chromium Browser WASM32 (Playwright)"
if node -e 'import("playwright").then(() => process.exit(0)).catch(() => process.exit(1))' 2>/dev/null; then
    node "$RUNNERS/browser/test_browser_wasm.mjs"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: Playwright not installed in --strict mode" >&2
    exit 1
else
    echo "SKIP: Playwright not installed locally (enforced in CI --strict mode)"
fi

echo ""
echo "ALL UNIVERSAL CONFORMANCE MATRIX CHECKS PASSED!"

#!/bin/sh
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TARGET="$ROOT/target"
BINDINGS="$ROOT/benches/bindings"
RUNNERS="$ROOT/benches/runners"
UPDATE_README=0
CHECK_REGRESSION=0
MAX_RATIO="3.5"

for arg in "$@"; do
    case "$arg" in
        --update-readme) UPDATE_README=1 ;;
        --check-regression) CHECK_REGRESSION=1 ;;
    esac
done

OS_NAME="$(uname -s)"
if [ "$OS_NAME" = "Darwin" ]; then
    LIB_EXT="dylib"
    JNI_OS_INC="darwin"
    SWIFT_SANDBOX_FLAG="-disable-sandbox"
else
    LIB_EXT="so"
    JNI_OS_INC="linux"
    SWIFT_SANDBOX_FLAG=""
fi

BENCH_LIB="$TARGET/libplasma_bench_plasma.$LIB_EXT"
BENCH_WASM="$TARGET/plasma_bench_plasma.wasm"
JSONL_OUT="$TARGET/bench_raw.jsonl"
mkdir -p "$TARGET"
: > "$JSONL_OUT"

echo "================================================================"
echo " Blood Plasma Cross-Language Benchmark Suite ($OS_NAME)"
echo "================================================================"

echo "==> Building release (-O3) native + wasm32 benchmark core..."
blood build plasma_bench --release --emit cdylib -o "$BENCH_LIB"
BLOOD_WASM_LD="$ROOT/scripts/blood_wasm_ld.sh" blood build plasma_bench --release --target wasm32-unknown-unknown --emit cdylib -o "$BENCH_WASM"

echo "==> [1/8] C11 (-O3)"
clang -std=c11 -O3 -Wall -Wextra -I"$BINDINGS/c" "$RUNNERS/c/bench_c.c" \
    -L"$TARGET" -lplasma_bench_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/bench_c"
"$TARGET/bench_c" | tee -a "$JSONL_OUT"

echo "==> [2/8] Rust (-O)"
rustc --edition 2021 -O --crate-type lib --crate-name plasma_bench_plasma "$BINDINGS/rust/lib.rs" \
    -L native="$TARGET" -l dylib=plasma_bench_plasma -o "$TARGET/libplasma_bench_plasma.rlib"
rustc --edition 2021 -O "$RUNNERS/rust/bench_rust.rs" \
    --extern plasma_bench_plasma="$TARGET/libplasma_bench_plasma.rlib" \
    -L native="$TARGET" -C link-arg=-Wl,-rpath,"$TARGET" -o "$TARGET/bench_rust"
"$TARGET/bench_rust" | tee -a "$JSONL_OUT"

echo "==> [3/8] Swift 6 (-O)"
mkdir -p /tmp/swift-module-cache
# shellcheck disable=SC2086
swiftc -swift-version 6 -O $SWIFT_SANDBOX_FLAG -module-cache-path /tmp/swift-module-cache \
    -I "$BINDINGS/swift/Sources/CPlasmaBenchPlasma" \
    "$BINDINGS/swift/Sources/PlasmaBenchPlasma/PlasmaBench.swift" \
    "$RUNNERS/swift/bench_swift.swift" \
    -L "$TARGET" -lplasma_bench_plasma -Xlinker -rpath -Xlinker "$TARGET" \
    -o "$TARGET/bench_swift"
"$TARGET/bench_swift" | tee -a "$JSONL_OUT"

echo "==> [4/8] Kotlin / JVM JNI"
if [ -n "${JAVA_HOME:-}" ] && [ -d "$JAVA_HOME/include" ]; then
    JAVA_HOME_DIR="$JAVA_HOME"
elif [ -d "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home" ]; then
    JAVA_HOME_DIR="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
elif command -v javac >/dev/null 2>&1; then
    JAVA_HOME_DIR="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
else
    JAVA_HOME_DIR=""
fi
if [ -n "$JAVA_HOME_DIR" ]; then
    JNI_LIB="$TARGET/libplasma_bench_jni.$LIB_EXT"
    clang -shared -fPIC -O3 -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/$JNI_OS_INC" \
        -I"$BINDINGS/kotlin/jni" "$BINDINGS/kotlin/jni/plasma_bench_jni.c" \
        -L"$TARGET" -lplasma_bench_plasma -Wl,-rpath,"$TARGET" -o "$JNI_LIB"
    mkdir -p "$TARGET/bench_jni_classes"
    "$JAVA_HOME_DIR/bin/javac" -d "$TARGET/bench_jni_classes" "$RUNNERS/kotlin/PlasmaBenchNative.java"
    "$JAVA_HOME_DIR/bin/java" -cp "$TARGET/bench_jni_classes" blood.plasma_bench.PlasmaBenchNative "$JNI_LIB" | tee -a "$JSONL_OUT"
fi

echo "==> [5/8] C# (.NET Release)"
if command -v dotnet >/dev/null 2>&1; then
    dotnet run --project "$RUNNERS/csharp/BenchRunner.csproj" -c Release -- "$BENCH_LIB" | tee -a "$JSONL_OUT"
fi

echo "==> [6/8] Go (cgo)"
(cd "$BINDINGS/go" && CGO_LDFLAGS="-L$TARGET -lplasma_bench_plasma -Wl,-rpath,$TARGET" go test -count=1 -v -run TestRunBenchmarks .) | grep '^{' | tee -a "$JSONL_OUT"

echo "==> [7/8] Python 3 (ctypes)"
BENCH_LIB="$BENCH_LIB" python3 "$RUNNERS/python/bench_python.py" | tee -a "$JSONL_OUT"

echo "==> [8/8] Node.js WASM32 + .wasm size"
node "$RUNNERS/ts/bench_wasm.ts" | tee -a "$JSONL_OUT"

BLOOD_VER="$(blood --version | head -n 1)"
if [ "$UPDATE_README" -eq 1 ]; then
    python3 "$ROOT/benches/report.py" \
        --jsonl "$JSONL_OUT" \
        --json-out "$ROOT/benches/results.json" \
        --md-out "$ROOT/benches/RESULTS.md" \
        --blood-version "$BLOOD_VER" \
        --update-readme "$ROOT/README.md"
elif [ "$CHECK_REGRESSION" -eq 1 ]; then
    python3 "$ROOT/benches/report.py" \
        --jsonl "$JSONL_OUT" \
        --json-out "$TARGET/bench_results_ci.json" \
        --md-out "$TARGET/bench_results_ci.md" \
        --blood-version "$BLOOD_VER" \
        --check-regression "$ROOT/benches/results.json" \
        --max-ratio "$MAX_RATIO"
else
    python3 "$ROOT/benches/report.py" \
        --jsonl "$JSONL_OUT" \
        --json-out "$ROOT/benches/results.json" \
        --md-out "$ROOT/benches/RESULTS.md" \
        --blood-version "$BLOOD_VER"
fi

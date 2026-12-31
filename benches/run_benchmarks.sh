#!/usr/bin/env bash
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TARGET="$ROOT/target"
BINDINGS="$ROOT/benches/bindings"
RUNNERS="$ROOT/benches/runners"
UPDATE_README=0
CHECK_REGRESSION=0
CHECK_INVARIANTS=0
STRICT=0
MAX_RATIO="2.5"
CROSS_CPU_MAX_RATIO=""
CROSS_CPU_SPILL_RATIO=""
BASELINE="$ROOT/benches/results.json"
BLOOD_BENCH_LOG=""

while [ "$#" -gt 0 ]; do
    case "$1" in
        --update-readme) UPDATE_README=1 ;;
        --check-regression) CHECK_REGRESSION=1 ;;
        --check-invariants) CHECK_INVARIANTS=1 ;;
        --strict) STRICT=1 ;;
        --baseline)
            shift
            BASELINE="${1:?--baseline requires a path}"
            ;;
        --max-ratio)
            shift
            MAX_RATIO="${1:?--max-ratio requires a value}"
            ;;
        --cross-cpu-max-ratio)
            shift
            CROSS_CPU_MAX_RATIO="${1:?--cross-cpu-max-ratio requires a value}"
            ;;
        --cross-cpu-spill-ratio)
            shift
            CROSS_CPU_SPILL_RATIO="${1:?--cross-cpu-spill-ratio requires a value}"
            ;;
        --blood-bench-log)
            shift
            BLOOD_BENCH_LOG="${1:?--blood-bench-log requires a path}"
            ;;
        *)
            echo "Unknown argument: $1" >&2
            exit 2
            ;;
    esac
    shift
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
TMP_OUT="$TARGET/bench_step.tmp"
mkdir -p "$TARGET"
: > "$JSONL_OUT"
trap 'rm -f "$TMP_OUT"' EXIT

# Capture runner stdout to a temp file and verify exit code before appending (never mask crashes via pipe).
run_and_collect() {
    : > "$TMP_OUT"
    "$@" > "$TMP_OUT"
    cat "$TMP_OUT"
    cat "$TMP_OUT" >> "$JSONL_OUT"
}

echo "================================================================"
echo " Blood Plasma Cross-Language Benchmark Suite ($OS_NAME)"
echo "================================================================"

echo "==> Building release (-O3) native + wasm32 benchmark core..."
blood build plasma_bench --release --emit cdylib -o "$BENCH_LIB"
bash "$ROOT/scripts/build_wasm.sh" plasma_bench "$BENCH_WASM" --release

echo "==> [1/8] C11 (-O3, end-to-end encode/decode)"
clang -std=c11 -O3 -Wall -Wextra -Werror -I"$BINDINGS/c" "$RUNNERS/c/bench_c.c" \
    -L"$TARGET" -lplasma_bench_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/bench_c"
run_and_collect "$TARGET/bench_c"

echo "==> [2/8] Rust (-O)"
rustc --edition 2021 -O --crate-type lib --crate-name plasma_bench_plasma "$BINDINGS/rust/lib.rs" \
    -L native="$TARGET" -l dylib=plasma_bench_plasma -o "$TARGET/libplasma_bench_plasma.rlib"
rustc --edition 2021 -O "$RUNNERS/rust/bench_rust.rs" \
    --extern plasma_bench_plasma="$TARGET/libplasma_bench_plasma.rlib" \
    -L native="$TARGET" -C link-arg=-Wl,-rpath,"$TARGET" -o "$TARGET/bench_rust"
run_and_collect "$TARGET/bench_rust"

echo "==> [3/8] Swift 6 (-O)"
mkdir -p /tmp/swift-module-cache
# shellcheck disable=SC2086
swiftc -swift-version 6 -O $SWIFT_SANDBOX_FLAG -module-cache-path /tmp/swift-module-cache \
    -I "$BINDINGS/swift/Sources/CPlasmaBenchPlasma" \
    "$BINDINGS/swift/Sources/PlasmaBenchPlasma/PlasmaBench.swift" \
    "$RUNNERS/swift/bench_swift.swift" \
    -L "$TARGET" -lplasma_bench_plasma -Xlinker -rpath -Xlinker "$TARGET" \
    -o "$TARGET/bench_swift"
run_and_collect "$TARGET/bench_swift"

echo "==> [4/8] Kotlin / JNI"
if [ -n "${JAVA_HOME:-}" ] && [ -d "$JAVA_HOME/include" ]; then
    JAVA_HOME_DIR="$JAVA_HOME"
elif [ -d "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home" ]; then
    JAVA_HOME_DIR="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
elif command -v javac >/dev/null 2>&1; then
    JAVA_HOME_DIR="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
else
    echo "FAIL: JAVA_HOME / javac not found for JNI benchmark" >&2
    exit 1
fi
JNI_LIB="$TARGET/libplasma_bench_jni.$LIB_EXT"
clang -shared -fPIC -O3 -Wall -Wextra -Werror -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/$JNI_OS_INC" \
    -I"$BINDINGS/kotlin/jni" "$BINDINGS/kotlin/jni/plasma_bench_jni.c" \
    -L"$TARGET" -lplasma_bench_plasma -Wl,-rpath,"$TARGET" -o "$JNI_LIB"

if command -v kotlinc >/dev/null 2>&1; then
    KOTLIN_BENCH_JAR="$TARGET/plasma_bench_kotlin.jar"
    kotlinc -Werror "$BINDINGS/kotlin/src/main/kotlin/blood/plasma_bench/PlasmaBench.kt" \
        "$RUNNERS/kotlin/BenchKotlin.kt" \
        -include-runtime -d "$KOTLIN_BENCH_JAR"
    run_and_collect "$JAVA_HOME_DIR/bin/java" -jar "$KOTLIN_BENCH_JAR" "$JNI_LIB"
elif [ "$STRICT" -eq 1 ]; then
    echo "FAIL: kotlinc not found in --strict mode" >&2
    exit 1
elif [ "$CHECK_REGRESSION" -eq 1 ] && [ -f "$BASELINE" ] && grep -q '"kotlin_jni"' "$BASELINE"; then
    echo "FAIL: kotlinc not found, but regression baseline $BASELINE requires kotlin_jni" >&2
    exit 1
else
    echo "NOTE: kotlinc not installed locally — benchmarking Java/Raw JNI (labeled java_raw_jni; real BenchKotlin.kt enforced in CI --strict mode)"
    mkdir -p "$TARGET/bench_jni_classes"
    "$JAVA_HOME_DIR/bin/javac" -d "$TARGET/bench_jni_classes" "$RUNNERS/kotlin/PlasmaBenchNative.java"
    run_and_collect "$JAVA_HOME_DIR/bin/java" -cp "$TARGET/bench_jni_classes" blood.plasma_bench.PlasmaBenchNative "$JNI_LIB"
fi

echo "==> [5/8] C# (.NET Release)"
if command -v dotnet >/dev/null 2>&1; then
    run_and_collect dotnet run --project "$RUNNERS/csharp/BenchRunner.csproj" -c Release -- "$BENCH_LIB"
elif [ "$STRICT" -eq 1 ] || [ "$CHECK_REGRESSION" -eq 1 ] || [ "$CHECK_INVARIANTS" -eq 1 ]; then
    echo "FAIL: dotnet not found in strict/gated benchmark mode" >&2
    exit 1
else
    echo "SKIP: dotnet not installed locally"
fi

echo "==> [6/8] Go (cgo)"
: > "$TMP_OUT"
(cd "$BINDINGS/go" && CGO_LDFLAGS="-L$TARGET -lplasma_bench_plasma -Wl,-rpath,$TARGET" go test -count=1 -v -run TestRunBenchmarks .) > "$TMP_OUT"
grep '^{' "$TMP_OUT" | tee -a "$JSONL_OUT"

echo "==> [7/8] Python 3 (ctypes)"
BENCH_LIB="$BENCH_LIB" run_and_collect python3 "$RUNNERS/python/bench_python.py"

echo "==> [8/8] Node.js WASM32 + .wasm size"
run_and_collect node "$RUNNERS/ts/bench_wasm.ts"

BLOOD_VER="$(blood --version | head -n 1)"
EXTRA_ARGS=()
if [ -n "$BLOOD_BENCH_LOG" ]; then
    EXTRA_ARGS+=(--blood-bench-log "$BLOOD_BENCH_LOG")
fi
if [ "$STRICT" -eq 1 ]; then
    EXTRA_ARGS+=(--strict-kotlin)
fi
if [ "$CHECK_REGRESSION" -eq 1 ]; then
    EXTRA_ARGS+=(--check-regression "$BASELINE" --max-ratio "$MAX_RATIO")
    if [ -n "$CROSS_CPU_MAX_RATIO" ]; then
        EXTRA_ARGS+=(--cross-cpu-max-ratio "$CROSS_CPU_MAX_RATIO")
    fi
    if [ -n "$CROSS_CPU_SPILL_RATIO" ]; then
        EXTRA_ARGS+=(--cross-cpu-spill-ratio "$CROSS_CPU_SPILL_RATIO")
    fi
fi
if [ "$CHECK_INVARIANTS" -eq 1 ]; then
    EXTRA_ARGS+=(--check-invariants "$BASELINE")
fi

if [ "$UPDATE_README" -eq 1 ]; then
    python3 "$ROOT/benches/report.py" \
        --jsonl "$JSONL_OUT" \
        --json-out "$ROOT/benches/results.json" \
        --md-out "$ROOT/benches/RESULTS.md" \
        --chart-out "$ROOT/benches/chart.svg" \
        --blood-version "$BLOOD_VER" \
        --update-readme "$ROOT/README.md" \
        ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}
elif [ "$CHECK_REGRESSION" -eq 1 ] || [ "$CHECK_INVARIANTS" -eq 1 ]; then
    python3 "$ROOT/benches/report.py" \
        --jsonl "$JSONL_OUT" \
        --json-out "$TARGET/bench_results_ci.json" \
        --md-out "$TARGET/bench_results_ci.md" \
        --blood-version "$BLOOD_VER" \
        ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}
else
    python3 "$ROOT/benches/report.py" \
        --jsonl "$JSONL_OUT" \
        --json-out "$ROOT/benches/results.json" \
        --md-out "$ROOT/benches/RESULTS.md" \
        --blood-version "$BLOOD_VER" \
        ${EXTRA_ARGS[@]+"${EXTRA_ARGS[@]}"}
fi

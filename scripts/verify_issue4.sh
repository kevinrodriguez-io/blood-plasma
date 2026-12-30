#!/bin/sh
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TARGET="$ROOT/target"
PULSE_BINDINGS="$ROOT/apps/pulse/bindings"
PULSE_TESTS="$ROOT/apps/pulse/tests"
DUAL="$TARGET/dual_link"
SKIP_BLOOD_BUILD=0

for arg in "$@"; do
  case "$arg" in
    --skip-blood-build) SKIP_BLOOD_BUILD=1 ;;
    *)
      echo "Usage: $0 [--skip-blood-build]" >&2
      exit 2
      ;;
  esac
done

UNAME_S="$(uname -s)"
if [ "$UNAME_S" = "Darwin" ]; then
  SHLIB_EXT="dylib"
  JNI_OS_DIR="darwin"
else
  SHLIB_EXT="so"
  JNI_OS_DIR="linux"
fi

if [ -n "${BLOOD:-}" ]; then
  BLOOD_BIN="$BLOOD"
elif command -v blood >/dev/null 2>&1; then
  BLOOD_BIN="$(command -v blood)"
else
  BLOOD_BIN="${HOME}/.blood/bin/blood"
fi

if [ -n "${JAVA_HOME:-}" ]; then
  JAVA_HOME_DIR="$JAVA_HOME"
elif [ -d "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home" ]; then
  JAVA_HOME_DIR="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
elif [ "$UNAME_S" = "Darwin" ] && [ -x /usr/libexec/java_home ]; then
  JAVA_HOME_DIR="$(/usr/libexec/java_home)"
elif command -v javac >/dev/null 2>&1; then
  JAVA_HOME_DIR="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
else
  echo "ERROR: Could not locate JDK (set JAVA_HOME or install javac)." >&2
  exit 1
fi

echo "================================================================"
echo " BLOOD PLASMA ISSUE #4 VERIFICATION SUITE ($UNAME_S)"
echo " 16-Thread Stress + Sanitizers + Dual-Staticlib --rt-prefix Link"
echo "================================================================"

mkdir -p "$TARGET" "$DUAL/ledger_bindings" "$DUAL/pulse_bindings" "$DUAL/mods"

if [ "$SKIP_BLOOD_BUILD" -eq 0 ]; then
  if [ ! -x "$BLOOD_BIN" ]; then
    echo "ERROR: blood compiler not found at '$BLOOD_BIN' (set BLOOD=/path/to/blood or pass --skip-blood-build)." >&2
    exit 1
  fi
  echo "==> 0. Building plasma CLI, libpulse_plasma.$SHLIB_EXT, and prefixed staticlibs (clean staging workspace)"
  (cd "$ROOT" && "$BLOOD_BIN" build pkg/plasma -o "$TARGET/plasma")
  (cd "$ROOT" && "$BLOOD_BIN" build pulse_core --emit cdylib -o "$TARGET/libpulse_plasma.$SHLIB_EXT")

  # Stage an isolated Blood workspace under target/dual_link/ws so --rt-prefix FFI glue
  # is generated with matching --rt-prefix ABI hashes without mutating tracked files.
  WS="$DUAL/ws"
  rm -rf "$WS"
  mkdir -p "$WS/ledger_pkg" "$WS/pulse_pkg"
  cp -R "$ROOT/pkg/plasma_rt" "$WS/plasma_rt"
  if [ -f "$ROOT/package.lock" ]; then
    cp "$ROOT/package.lock" "$WS/package.lock"
  fi
  cat > "$WS/workspace.blood" << 'EOF'
Workspace {
    members: [
        "plasma_rt"
        "ledger_pkg"
        "pulse_pkg"
    ]
}
EOF
  cp "$ROOT/examples/ledger/package.blood" "$WS/ledger_pkg/package.blood"
  cp "$ROOT/examples/ledger/ledger.blood" "$WS/ledger_pkg/ledger.blood"
  cp "$ROOT/apps/pulse/core/package.blood" "$WS/pulse_pkg/package.blood"
  cp "$ROOT/apps/pulse/core/pulse.blood" "$WS/pulse_pkg/pulse.blood"

  "$TARGET/plasma" generate "$WS/ledger_pkg/ledger.blood" \
    --rt-prefix ledger_rt --targets c,swift \
    --out "$DUAL/ledger_bindings" \
    --blood-out "$WS/ledger_pkg/ledger_plasma_ffi.blood"
  "$TARGET/plasma" generate "$WS/pulse_pkg/pulse.blood" \
    --rt-prefix pulse_rt --targets c,swift \
    --out "$DUAL/pulse_bindings" \
    --blood-out "$WS/pulse_pkg/pulse_plasma_ffi.blood"

  (cd "$WS" && "$BLOOD_BIN" build ledger --emit staticlib --rt-prefix ledger_rt -o "$DUAL/libledger_rt.a")
  (cd "$WS" && "$BLOOD_BIN" build pulse_core --emit staticlib --rt-prefix pulse_rt -o "$DUAL/libpulse_rt.a")
else
  if [ ! -x "$TARGET/plasma" ] || [ ! -f "$TARGET/libpulse_plasma.$SHLIB_EXT" ] || [ ! -f "$DUAL/libledger_rt.a" ] || [ ! -f "$DUAL/libpulse_rt.a" ]; then
    echo "ERROR: --skip-blood-build passed but required Blood artifacts are missing in $TARGET / $DUAL." >&2
    exit 1
  fi
  "$TARGET/plasma" generate "$ROOT/examples/ledger/ledger.blood" \
    --rt-prefix ledger_rt --targets c,swift --out "$DUAL/ledger_bindings"
  "$TARGET/plasma" generate "$ROOT/apps/pulse/core/pulse.blood" \
    --rt-prefix pulse_rt --targets c,swift --out "$DUAL/pulse_bindings"
fi

echo "==> 1. C++23 16-Thread PulseBoard Stress (AddressSanitizer)"
clang++ -std=c++23 -Wall -Wextra -Werror -g -fsanitize=address -fno-omit-frame-pointer \
  -I"$PULSE_BINDINGS/cpp" "$PULSE_TESTS/stress_cpp.cpp" \
  -L"$TARGET" -lpulse_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/pulse_stress_cpp_asan"
"$TARGET/pulse_stress_cpp_asan"

echo "==> 2. C++23 16-Thread PulseBoard Stress (ThreadSanitizer)"
clang++ -std=c++23 -Wall -Wextra -Werror -g -fsanitize=thread \
  -I"$PULSE_BINDINGS/cpp" "$PULSE_TESTS/stress_cpp.cpp" \
  -L"$TARGET" -lpulse_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/pulse_stress_cpp_tsan"
"$TARGET/pulse_stress_cpp_tsan"

echo "==> 3. Rust 16-Thread PulseBoard Stress"
rustc --edition 2021 --crate-type lib --crate-name pulse_plasma "$PULSE_BINDINGS/rust/lib.rs" \
  -L native="$TARGET" -l dylib=pulse_plasma -o "$TARGET/libpulse_plasma.rlib"
rustc --edition 2021 "$PULSE_TESTS/stress_rust.rs" \
  --extern pulse_plasma="$TARGET/libpulse_plasma.rlib" \
  -L native="$TARGET" -C link-arg=-Wl,-rpath,"$TARGET" -o "$TARGET/pulse_stress_rust"
"$TARGET/pulse_stress_rust"

echo "==> 4. Swift 6 16-Thread PulseBoard Stress"
if command -v swiftc >/dev/null 2>&1; then
  mkdir -p /tmp/swift-module-cache
  swiftc -swift-version 6 -disable-sandbox -module-cache-path /tmp/swift-module-cache \
    -I "$PULSE_BINDINGS/swift/Sources/CPulsePlasma" \
    "$PULSE_BINDINGS/swift/Sources/PulsePlasma/Pulse.swift" "$PULSE_TESTS/stress_swift.swift" \
    -L "$TARGET" -lpulse_plasma -Xlinker -rpath -Xlinker "$TARGET" -o "$TARGET/pulse_stress_swift"
  "$TARGET/pulse_stress_swift"
else
  echo "SKIP: swiftc not installed on $UNAME_S"
fi

echo "==> 5. Go 16-Goroutine PulseBoard Stress (go test -race)"
(cd "$PULSE_BINDINGS/go" && CGO_LDFLAGS="-L$TARGET -lpulse_plasma -Wl,-rpath,$TARGET" go test -race -count=1 -v .)

echo "==> 6. Kotlin / JVM JNI 16-Thread PulseBoard Stress (-Xcheck:jni)"
clang -shared -fPIC -Wall -Wextra -Werror -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/$JNI_OS_DIR" \
  -I"$PULSE_BINDINGS/kotlin/jni" "$PULSE_BINDINGS/kotlin/jni/pulse_jni.c" \
  -L"$TARGET" -lpulse_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/libpulse_jni.$SHLIB_EXT"
mkdir -p "$TARGET/pulse_stress_jni_classes"
"$JAVA_HOME_DIR/bin/javac" -d "$TARGET/pulse_stress_jni_classes" \
  "$PULSE_TESTS/PlasmaTrapError.java" \
  "$ROOT/apps/pulse/kotlin/PulseNative.java" \
  "$PULSE_TESTS/PulseStressTest.java"
"$JAVA_HOME_DIR/bin/java" -Xcheck:jni -cp "$TARGET/pulse_stress_jni_classes" \
  blood.pulse.PulseStressTest "$TARGET/libpulse_jni.$SHLIB_EXT"

echo "==> 7. Dual-Staticlib Swift 6 Binary Link Test (--rt-prefix ledger_rt + --rt-prefix pulse_rt)"
if command -v swiftc >/dev/null 2>&1; then
  swiftc -swift-version 6 -disable-sandbox -module-cache-path /tmp/swift-module-cache \
    -parse-as-library -emit-module -emit-object \
    -module-name LedgerPlasma \
    -I "$DUAL/ledger_bindings/swift/Sources/CLedgerPlasma" \
    "$DUAL/ledger_bindings/swift/Sources/LedgerPlasma/Ledger.swift" \
    -emit-module-path "$DUAL/mods/LedgerPlasma.swiftmodule" \
    -o "$DUAL/mods/LedgerPlasma.o"

  swiftc -swift-version 6 -disable-sandbox -module-cache-path /tmp/swift-module-cache \
    -parse-as-library -emit-module -emit-object \
    -module-name PulsePlasma \
    -I "$DUAL/pulse_bindings/swift/Sources/CPulsePlasma" \
    "$DUAL/pulse_bindings/swift/Sources/PulsePlasma/Pulse.swift" \
    -emit-module-path "$DUAL/mods/PulsePlasma.swiftmodule" \
    -o "$DUAL/mods/PulsePlasma.o"

  swiftc -swift-version 6 -disable-sandbox -module-cache-path /tmp/swift-module-cache \
    -parse-as-library \
    -I "$DUAL/mods" \
    -I "$DUAL/ledger_bindings/swift/Sources/CLedgerPlasma" \
    -I "$DUAL/pulse_bindings/swift/Sources/CPulsePlasma" \
    "$PULSE_TESTS/dual_staticlib_swift.swift" \
    "$DUAL/mods/LedgerPlasma.o" "$DUAL/mods/PulsePlasma.o" \
    "$DUAL/libledger_rt.a" "$DUAL/libpulse_rt.a" \
    -o "$DUAL/dual_staticlib_swift"

  "$DUAL/dual_staticlib_swift"
else
  echo "SKIP: swiftc not installed on $UNAME_S"
fi

echo ""
echo "ALL ISSUE #4 STRESS, SANITIZER & DUAL-STATICLIB TESTS PASSED!"

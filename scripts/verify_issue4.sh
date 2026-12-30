#!/bin/sh
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TARGET="$ROOT/target"
PULSE_BINDINGS="$ROOT/apps/pulse/bindings"
PULSE_TESTS="$ROOT/apps/pulse/tests"
DUAL="$TARGET/dual_link"
JAVA_HOME_DIR="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"

echo "================================================================"
echo " BLOOD PLASMA ISSUE #4 VERIFICATION SUITE"
echo " 16-Thread Stress + Sanitizers + Dual-Staticlib --rt-prefix Link"
echo "================================================================"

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
mkdir -p /tmp/swift-module-cache
swiftc -swift-version 6 -disable-sandbox -module-cache-path /tmp/swift-module-cache \
  -I "$PULSE_BINDINGS/swift/Sources/CPulsePlasma" \
  "$PULSE_BINDINGS/swift/Sources/PulsePlasma/Pulse.swift" "$PULSE_TESTS/stress_swift.swift" \
  -L "$TARGET" -lpulse_plasma -Xlinker -rpath -Xlinker "$TARGET" -o "$TARGET/pulse_stress_swift"
"$TARGET/pulse_stress_swift"

echo "==> 5. Go 16-Goroutine PulseBoard Stress (go test -race)"
(cd "$PULSE_BINDINGS/go" && CGO_LDFLAGS="-L$TARGET -lpulse_plasma -Wl,-rpath,$TARGET" go test -race -count=1 -v .)

echo "==> 6. Kotlin / JVM JNI 16-Thread PulseBoard Stress"
clang -shared -fPIC -Wall -Wextra -Werror -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/darwin" \
  -I"$PULSE_BINDINGS/kotlin/jni" "$PULSE_BINDINGS/kotlin/jni/pulse_jni.c" \
  -L"$TARGET" -lpulse_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/libpulse_jni.dylib"
mkdir -p "$TARGET/pulse_stress_jni_classes"
"$JAVA_HOME_DIR/bin/javac" -d "$TARGET/pulse_stress_jni_classes" \
  "$PULSE_TESTS/PlasmaTrapError.java" \
  "$ROOT/apps/pulse/kotlin/PulseNative.java" \
  "$PULSE_TESTS/PulseStressTest.java"
"$JAVA_HOME_DIR/bin/java" -cp "$TARGET/pulse_stress_jni_classes" \
  blood.pulse.PulseStressTest "$TARGET/libpulse_jni.dylib"

echo "==> 7. Dual-Staticlib Swift 6 Binary Link Test (--rt-prefix ledger_rt + --rt-prefix pulse_rt)"
mkdir -p "$DUAL/ledger_bindings" "$DUAL/pulse_bindings" "$DUAL/mods"
"$TARGET/plasma" generate "$ROOT/examples/ledger/ledger.blood" \
  --rt-prefix ledger_rt --targets c,swift --out "$DUAL/ledger_bindings"
"$TARGET/plasma" generate "$ROOT/apps/pulse/core/pulse.blood" \
  --rt-prefix pulse_rt --targets c,swift --out "$DUAL/pulse_bindings"

if [ ! -f "$DUAL/libledger_rt.a" ] || [ ! -f "$DUAL/libpulse_rt.a" ]; then
  echo "ERROR: Missing staticlibs in $DUAL (build with: blood build ledger --emit staticlib --rt-prefix ledger_rt -o $DUAL/libledger_rt.a && blood build pulse_core --emit staticlib --rt-prefix pulse_rt -o $DUAL/libpulse_rt.a)" >&2
  exit 1
fi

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

echo ""
echo "ALL ISSUE #4 STRESS, SANITIZER & DUAL-STATICLIB TESTS PASSED!"

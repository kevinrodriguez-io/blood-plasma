#!/bin/sh
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TARGET="$ROOT/target"
BINDINGS="$ROOT/examples/ledger/bindings"
TESTS="$ROOT/examples/ledger/tests"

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

if [ -n "${JAVA_HOME:-}" ] && [ -d "$JAVA_HOME/include" ]; then
    JAVA_HOME_DIR="$JAVA_HOME"
elif [ -d "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home" ]; then
    JAVA_HOME_DIR="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
else
    JAVA_HOME_DIR="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
fi

echo "==> 1. C11 (-Wall -Wextra -Werror)"
clang -std=c11 -Wall -Wextra -Werror -pthread -I"$BINDINGS/c" "$TESTS/test_c.c" \
  -L"$TARGET" -lledger_plasma -Wl,-rpath,"$TARGET" -lm -o "$TARGET/test_c"
"$TARGET/test_c"

echo "==> 2. C++23 ($CXX_BIN)"
"$CXX_BIN" -std=c++23 -Wall -Wextra -Werror -pthread -I"$BINDINGS/cpp" "$TESTS/test_cpp.cpp" \
  -L"$TARGET" -lledger_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/test_cpp"
"$TARGET/test_cpp"

echo "==> 3. Rust"
rustc --edition 2021 --crate-type lib --crate-name ledger_plasma "$BINDINGS/rust/lib.rs" \
  -L native="$TARGET" -l dylib=ledger_plasma -o "$TARGET/libledger_plasma.rlib"
rustc --edition 2021 "$TESTS/test_rust.rs" \
  --extern ledger_plasma="$TARGET/libledger_plasma.rlib" \
  -L native="$TARGET" -C link-arg=-Wl,-rpath,"$TARGET" -o "$TARGET/test_rust"
"$TARGET/test_rust"

echo "==> 4. Swift 6 + SwiftUI @Observable"
mkdir -p /tmp/swift-module-cache
# shellcheck disable=SC2086
swiftc -swift-version 6 $SWIFT_SANDBOX_FLAG -module-cache-path /tmp/swift-module-cache \
  -I "$BINDINGS/swift/Sources/CLedgerPlasma" \
  "$BINDINGS/swift/Sources/LedgerPlasma/Ledger.swift" "$TESTS/test_swift.swift" \
  -L "$TARGET" -lledger_plasma -Xlinker -rpath -Xlinker "$TARGET" -o "$TARGET/test_swift"
"$TARGET/test_swift"

echo "==> 5. Python 3 (ctypes)"
LEDGER_LIB="$TARGET/libledger_plasma.$LIB_EXT" python3 "$TESTS/test_python.py"

echo "==> 6. Go (cgo -race)"
(cd "$BINDINGS/go" && CGO_LDFLAGS="-L$TARGET -lledger_plasma -Wl,-rpath,$TARGET" go test -race -count=1 -v .)

echo "==> 7. JVM / Kotlin JNI Native Bridge (-Xcheck:jni)"
clang -shared -fPIC -Wall -Wextra -Werror -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/$JNI_OS_INC" \
  -I"$BINDINGS/kotlin/jni" "$BINDINGS/kotlin/jni/ledger_jni.c" \
  -L"$TARGET" -lledger_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/libledger_jni.$LIB_EXT"
mkdir -p "$TARGET/jni_classes"
"$JAVA_HOME_DIR/bin/javac" -d "$TARGET/jni_classes" "$TESTS/PlasmaTrapError.java" "$TESTS/LedgerNative.java"
"$JAVA_HOME_DIR/bin/java" -Xcheck:jni -cp "$TARGET/jni_classes" blood.ledger.LedgerNative "$TARGET/libledger_jni.$LIB_EXT"

echo "==> 8. TypeScript / Node (Erasable TS Wire Codec)"
node "$TESTS/test_ts_wire.ts"

echo ""
echo "ALL LIVE CROSS-LANGUAGE INTEGRATION TESTS PASSED!"

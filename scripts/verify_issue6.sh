#!/bin/sh
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
TARGET="$ROOT/target"
BINDINGS="$ROOT/examples/rich_ffi/bindings"
TESTS="$ROOT/examples/rich_ffi/tests"

echo "==> 1. C11 (-Wall -Wextra -Werror)"
clang -std=c11 -Wall -Wextra -Werror -I"$BINDINGS/c" "$TESTS/test_c.c" \
  -L"$TARGET" -lrich_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/test_rich_c"
"$TARGET/test_rich_c"

echo "==> 2. C++23 (-Wall -Wextra -Werror)"
clang++ -std=c++23 -Wall -Wextra -Werror -I"$BINDINGS/cpp" "$TESTS/test_cpp.cpp" \
  -L"$TARGET" -lrich_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/test_rich_cpp"
"$TARGET/test_rich_cpp"

echo "==> 3. Rust"
rustc --edition 2021 --crate-type lib --crate-name rich_plasma "$BINDINGS/rust/lib.rs" \
  -L native="$TARGET" -l dylib=rich_plasma -o "$TARGET/librich_plasma.rlib"
rustc --edition 2021 "$TESTS/test_rust.rs" \
  --extern rich_plasma="$TARGET/librich_plasma.rlib" \
  -L native="$TARGET" -C link-arg=-Wl,-rpath,"$TARGET" -o "$TARGET/test_rich_rust"
"$TARGET/test_rich_rust"

echo "==> 4. Swift 6"
SWIFT_CACHE="$TARGET/swift-module-cache"
mkdir -p "$SWIFT_CACHE"
swiftc -swift-version 6 -disable-sandbox -module-cache-path "$SWIFT_CACHE" \
  -I "$BINDINGS/swift/Sources/CRichPlasma" \
  "$BINDINGS/swift/Sources/RichPlasma/Rich.swift" "$TESTS/test_swift.swift" \
  -L "$TARGET" -lrich_plasma -Xlinker -rpath -Xlinker "$TARGET" -o "$TARGET/test_rich_swift"
"$TARGET/test_rich_swift"

echo "==> 5. Python 3 (ctypes + memoryview)"
python3 "$TESTS/test_python.py"

echo "==> 6. Go (go vet + cgo -race)"
(cd "$BINDINGS/go" && CGO_LDFLAGS="-L$TARGET -lrich_plasma -Wl,-rpath,$TARGET" go vet . && CGO_LDFLAGS="-L$TARGET -lrich_plasma -Wl,-rpath,$TARGET" go test -race -count=1 -v .)

echo "==> 7. JVM / Kotlin JNI Native Bridge (NewDirectByteBuffer)"
UNAME_S="$(uname -s)"
if [ "$UNAME_S" = "Darwin" ]; then
  JNI_OS_INC="darwin"
  SHLIB_EXT="dylib"
  DEFAULT_JAVA_HOME="$(/usr/libexec/java_home 2>/dev/null || echo /opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home)"
else
  JNI_OS_INC="linux"
  SHLIB_EXT="so"
  DEFAULT_JAVA_HOME="/usr/lib/jvm/default-java"
fi
JAVA_HOME_DIR="${JAVA_HOME:-$DEFAULT_JAVA_HOME}"
if [ ! -f "$JAVA_HOME_DIR/include/jni.h" ] && [ -f "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home/include/jni.h" ]; then
  JAVA_HOME_DIR="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
fi
clang -shared -fPIC -Wall -Wextra -Werror -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/$JNI_OS_INC" \
  -I"$BINDINGS/kotlin/jni" "$BINDINGS/kotlin/jni/rich_jni.c" \
  -L"$TARGET" -lrich_plasma -Wl,-rpath,"$TARGET" -o "$TARGET/librich_jni.$SHLIB_EXT"
mkdir -p "$TARGET/rich_jni_classes"
"$JAVA_HOME_DIR/bin/javac" -d "$TARGET/rich_jni_classes" "$TESTS/RichNative.java"
"$JAVA_HOME_DIR/bin/java" -cp "$TARGET/rich_jni_classes" blood.rich.RichNative "$TARGET/librich_jni.$SHLIB_EXT"

echo "==> 8. TypeScript + Browser ESM (.ts & .mjs over live WASM32)"
node "$TESTS/test_ts_wasm.ts"
node "$TESTS/test_mjs_wasm.mjs"

if command -v rustdoc >/dev/null 2>&1; then
  echo "==> 9. Rustdoc doctest check"
  rustdoc --edition 2021 --test "$BINDINGS/rust/lib.rs" \
    --extern rich_plasma="$TARGET/librich_plasma.rlib" \
    -L native="$TARGET" -L dependency="$TARGET"
fi
if command -v wasm-tools >/dev/null 2>&1; then
  echo "==> 10. WIT schema validation (wasm-tools)"
  wasm-tools component wit "$BINDINGS/wit/rich.wit" >/dev/null
fi

echo ""
echo "ALL ISSUE #6 LIVE CROSS-LANGUAGE TESTS PASSED!"

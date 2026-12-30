#!/bin/sh
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)"
TARGET="$ROOT/target"
BINDINGS="$ROOT/apps/pulse/bindings"
PORT="${PULSE_PORT:-18787}"
URL="http://127.0.0.1:$PORT"
ADDR="127.0.0.1:$PORT"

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

if [ -n "${JAVA_HOME:-}" ] && [ -d "$JAVA_HOME/include" ]; then
    JAVA_HOME_DIR="$JAVA_HOME"
elif [ -d "/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home" ]; then
    JAVA_HOME_DIR="/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home"
else
    JAVA_HOME_DIR="$(dirname "$(dirname "$(readlink -f "$(command -v javac)")")")"
fi

echo "================================================================"
echo " BLOOD PLASMA PROOF OF FIRE — 5 Runtimes, 1 Shared Blood Core ($OS_NAME)"
echo "================================================================"

if [ "${1:-}" != "--skip-build" ]; then
echo "==> [Build 1/3] Compiling Rust worker linked to libpulse_plasma.$LIB_EXT..."
rustc --edition 2021 --crate-type lib --crate-name pulse_plasma "$BINDINGS/rust/lib.rs" \
  -L native="$TARGET" -l dylib=pulse_plasma -o "$TARGET/libpulse_plasma.rlib"
rustc --edition 2021 "$ROOT/apps/pulse/rust-worker/main.rs" \
  --extern pulse_plasma="$TARGET/libpulse_plasma.rlib" \
  -L native="$TARGET" -C link-arg=-Wl,-rpath,"$TARGET" \
  -o "$TARGET/pulse_rust_worker"

echo "==> [Build 2/3] Compiling Swift 6 + SwiftUI client linked to libpulse_plasma.$LIB_EXT..."
mkdir -p /tmp/swift-module-cache
# shellcheck disable=SC2086
swiftc -swift-version 6 $SWIFT_SANDBOX_FLAG -module-cache-path /tmp/swift-module-cache \
  -I "$BINDINGS/swift/Sources/CPulsePlasma" \
  "$BINDINGS/swift/Sources/PulsePlasma/Pulse.swift" \
  "$ROOT/apps/pulse/swift/PulseSwiftUIView.swift" \
  "$ROOT/apps/pulse/swift/PulseSwiftClient.swift" \
  -L "$TARGET" -lpulse_plasma -Xlinker -rpath -Xlinker "$TARGET" \
  -o "$TARGET/pulse_swift_client"

echo "==> [Build 3/3] Compiling Kotlin/JVM native JNI bridge -> libpulse_jni.$LIB_EXT..."
clang -shared -fPIC -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/$JNI_OS_INC" \
  -I"$BINDINGS/kotlin/jni" "$BINDINGS/kotlin/jni/pulse_jni.c" \
  -L"$TARGET" -lpulse_plasma -Wl,-rpath,"$TARGET" \
  -o "$TARGET/libpulse_jni.$LIB_EXT"
mkdir -p "$TARGET/pulse_jni_classes"
"$JAVA_HOME_DIR/bin/javac" -d "$TARGET/pulse_jni_classes" "$ROOT/apps/pulse/kotlin/PulseNative.java"
fi

echo ""
echo "==> [Live 1/5] Starting tiny Node.js server backed by pulse_plasma.wasm ($URL)..."
PULSE_PORT="$PORT" node "$ROOT/apps/pulse/server/server.ts" &
SERVER_PID=$!
trap 'kill "$SERVER_PID" 2>/dev/null || true' EXIT

# Wait until server responds on /api/health
i=0
while [ "$i" -lt 40 ]; do
  if curl -fsS "$URL/api/health" >/dev/null 2>&1; then
    break
  fi
  sleep 0.1
  i=$((i + 1))
done
echo "[health] $(curl -fsS "$URL/api/health")"

echo ""
echo "==> [Live 2/5] Running Web Client (fetching /pulse_plasma.wasm + /pulse.mjs)..."
PULSE_URL="$URL" node "$ROOT/apps/pulse/web/test_web_client.mjs"

echo ""
echo "==> [Live 3/5] Running Swift 6 + SwiftUI Client (native Blood + @Observable)..."
PULSE_URL="$URL" "$TARGET/pulse_swift_client"

echo ""
echo "==> [Live 4/5] Running Kotlin / JVM JNI Client (native Blood via JNI, -Xcheck:jni)..."
"$JAVA_HOME_DIR/bin/java" -Xcheck:jni -cp "$TARGET/pulse_jni_classes" blood.pulse.PulseNative "$TARGET/libpulse_jni.$LIB_EXT" "$URL"

echo ""
echo "==> [Live 5/5] Running Rust Worker (--drain, claiming & executing via native Blood)..."
PULSE_ADDR="$ADDR" "$TARGET/pulse_rust_worker" --drain

echo ""
echo "==> [Final Verification] Inspecting shared board snapshot from Node WASM server..."
SNAP="$(curl -fsS "$URL/api/snapshot")"
echo "$SNAP"
node -e '
const snap = JSON.parse(process.argv[1]);
if (snap.tasks.length !== 4) throw new Error("expected 4 tasks, got " + snap.tasks.length);
for (const t of snap.tasks) {
  if (t.status !== "Done") throw new Error("task not Done: " + JSON.stringify(t));
  if (t.assignee !== "rust-worker-arm64") throw new Error("wrong assignee: " + JSON.stringify(t));
  if (!(t.latency_us > 0)) throw new Error("missing latency: " + JSON.stringify(t));
}
if (!(snap.avg_latency_us > 0)) throw new Error("avg_latency_us not positive");
console.log("\nPROOF OF FIRE PASSED: 4/4 tasks created by Node, Web(WASM), Swift6/SwiftUI, and Kotlin/JNI were drained & completed by Rust Worker — ALL sharing ONE Blood Plasma core!");
' "$SNAP"

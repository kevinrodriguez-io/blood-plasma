#!/bin/sh
set -eu

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd)"
TARGET="$ROOT/target"
BINDINGS="$ROOT/apps/pulse/bindings"
PORT="${PULSE_PORT:-18787}"
URL="http://127.0.0.1:$PORT"
ADDR="127.0.0.1:$PORT"

echo "================================================================"
echo " BLOOD PLASMA PROOF OF FIRE — 5 Runtimes, 1 Shared Blood Core"
echo "================================================================"

if [ "${1:-}" != "--skip-build" ]; then
echo "==> [Build 1/3] Compiling Rust worker linked to libpulse_plasma.dylib..."
rustc --edition 2021 --crate-type lib --crate-name pulse_plasma "$BINDINGS/rust/lib.rs" \
  -L native="$TARGET" -l dylib=pulse_plasma -o "$TARGET/libpulse_plasma.rlib"
rustc --edition 2021 "$ROOT/apps/pulse/rust-worker/main.rs" \
  --extern pulse_plasma="$TARGET/libpulse_plasma.rlib" \
  -L native="$TARGET" -C link-arg=-Wl,-rpath,"$TARGET" \
  -o "$TARGET/pulse_rust_worker"

echo "==> [Build 2/3] Compiling Swift 6 + SwiftUI client linked to libpulse_plasma.dylib..."
mkdir -p /tmp/swift-module-cache
swiftc -swift-version 6 -disable-sandbox -module-cache-path /tmp/swift-module-cache \
  -I "$BINDINGS/swift/Sources/CPulsePlasma" \
  "$BINDINGS/swift/Sources/PulsePlasma/Pulse.swift" \
  "$ROOT/apps/pulse/swift/PulseSwiftUIView.swift" \
  "$ROOT/apps/pulse/swift/PulseSwiftClient.swift" \
  -L "$TARGET" -lpulse_plasma -Xlinker -rpath -Xlinker "$TARGET" \
  -o "$TARGET/pulse_swift_client"

echo "==> [Build 3/3] Compiling Kotlin/JVM native JNI bridge -> libpulse_jni.dylib..."
JAVA_HOME_DIR="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
clang -shared -fPIC -I"$JAVA_HOME_DIR/include" -I"$JAVA_HOME_DIR/include/darwin" \
  -I"$BINDINGS/kotlin/jni" "$BINDINGS/kotlin/jni/pulse_jni.c" \
  -L"$TARGET" -lpulse_plasma -Wl,-rpath,"$TARGET" \
  -o "$TARGET/libpulse_jni.dylib"
mkdir -p "$TARGET/pulse_jni_classes"
"$JAVA_HOME_DIR/bin/javac" -d "$TARGET/pulse_jni_classes" "$ROOT/apps/pulse/kotlin/PulseNative.java"
else
JAVA_HOME_DIR="${JAVA_HOME:-/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home}"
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
echo "==> [Live 3/5] Running Swift 6 + SwiftUI Client (native Blood arm64 + @Observable)..."
PULSE_URL="$URL" "$TARGET/pulse_swift_client"

echo ""
echo "==> [Live 4/5] Running Kotlin / JVM JNI Client (native Blood arm64 via JNI, -Xcheck:jni)..."
"$JAVA_HOME_DIR/bin/java" -Xcheck:jni -cp "$TARGET/pulse_jni_classes" blood.pulse.PulseNative "$TARGET/libpulse_jni.dylib" "$URL"

echo ""
echo "==> [Live 5/5] Running Rust Worker (--drain, claiming & executing via native Blood arm64)..."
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

package blood.pulse;

import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

public final class PulseNative {
    public static native void registerCurrentThread();
    public static native void unregisterCurrentThread();
    public static native int lastTrapCode();
    public static native String lastTrapMsg();
    public static native long abiHash();
    public static native int wireVersion();
    public static native int pulse_priority_score(int urgency, int impact);
    public static native double pulse_summarize_samples(byte[] samples);
    public static native byte[] pulse_format_badge(byte[] input);
    public static native byte[] pulse_pulse_board_new(byte[] input);
    public static native long pulse_pulse_board_revision(long handle);
    public static native long pulse_pulse_board_task_count(long handle);
    public static native byte[] pulse_pulse_board_add_task(long handle, byte[] input);
    public static native byte[] pulse_pulse_board_claim_next(long handle, byte[] input);
    public static native byte[] pulse_pulse_board_complete_task(long handle, byte[] input);
    public static native byte[] pulse_pulse_board_snapshot(long handle, byte[] input);
    public static native byte[] pulse_pulse_board_snapshot_json(long handle, byte[] input);
    public static native int pulse_pulse_board_drop(long handle);

    private static byte[] encodeStr(String s) {
        byte[] b = s.getBytes(StandardCharsets.UTF_8);
        ByteBuffer bb = ByteBuffer.allocate(4 + b.length).order(ByteOrder.LITTLE_ENDIAN);
        bb.putInt(b.length).put(b);
        return bb.array();
    }

    private static byte[] encodeTaskArgs(String title, int urgency, int impact) {
        byte[] b = title.getBytes(StandardCharsets.UTF_8);
        ByteBuffer bb = ByteBuffer.allocate(4 + b.length + 8).order(ByteOrder.LITTLE_ENDIAN);
        bb.putInt(b.length).put(b).putInt(urgency).putInt(impact);
        return bb.array();
    }

    public static void main(String[] args) throws Exception {
        System.load(args[0]);
        String baseUrl = args.length > 1 ? args[1] : "http://127.0.0.1:8787";

        long hash = abiHash();
        if (hash == 0L || wireVersion() != 1) throw new AssertionError("ABI mismatch");

        String title = "Sync Jetpack Compose StateFlow";
        int urgency = 8;
        int impact = 10;

        // 1. Tier 0 direct JNI scalar call into Blood arm64
        int localScore = pulse_priority_score(urgency, impact);
        if (localScore != 88) throw new AssertionError("expected 88, got " + localScore);

        // 2. Tier 1 packed C-layout MetricSample array (2 x 24B) into Blood arm64
        ByteBuffer sb = ByteBuffer.allocate(48).order(ByteOrder.LITTLE_ENDIAN);
        sb.putLong(1).putDouble(50.0).putDouble(1.0);
        sb.putLong(2).putDouble(90.0).putDouble(3.0);
        double avg = pulse_summarize_samples(sb.array());
        if (Math.abs(avg - 80.0) > 1e-9) throw new AssertionError("summarize_samples=" + avg);

        // 3. Tier 2 wire `format_badge` + local Blood `PulseBoard` handle
        byte[] badgeWire = pulse_format_badge(encodeTaskArgs(title, urgency, impact));
        ByteBuffer br = ByteBuffer.wrap(badgeWire).order(ByteOrder.LITTLE_ENDIAN);
        if (br.get() != 0) throw new AssertionError("format_badge returned error");
        int blen = br.getInt();
        String localBadge = new String(badgeWire, 5, blen, StandardCharsets.UTF_8);
        if (!"[P0:88] Sync Jetpack Compose StateFlow".equals(localBadge)) {
            throw new AssertionError("unexpected badge: " + localBadge);
        }

        byte[] newWire = pulse_pulse_board_new(encodeStr("Kotlin Local"));
        long handle = ByteBuffer.wrap(newWire).order(ByteOrder.LITTLE_ENDIAN).getLong();
        pulse_pulse_board_add_task(handle, encodeTaskArgs(title, urgency, impact));
        if (pulse_pulse_board_revision(handle) != 2L) throw new AssertionError("rev != 2");
        if (pulse_pulse_board_drop(handle) != 1) throw new AssertionError("drop failed");

        // 4. Post live to Node.js WASM server & verify exact Blood parity!
        String payload = String.format("{\"title\":\"%s\",\"urgency\":%d,\"impact\":%d}", title, urgency, impact);
        HttpClient client = HttpClient.newHttpClient();
        HttpRequest req = HttpRequest.newBuilder()
                .uri(URI.create(baseUrl + "/api/tasks"))
                .header("Content-Type", "application/json")
                .POST(HttpRequest.BodyPublishers.ofString(payload))
                .build();
        HttpResponse<String> resp = client.send(req, HttpResponse.BodyHandlers.ofString());
        if (resp.statusCode() != 201) {
            throw new AssertionError("Node server returned " + resp.statusCode() + ": " + resp.body());
        }
        if (!resp.body().contains(localBadge) || !resp.body().contains("\"priority\":88")) {
            throw new AssertionError("Kotlin/JNI Blood != Node WASM Blood: " + resp.body());
        }

        System.out.printf("[kotlin-jni-client] ABI 0x%016x | local Blood == Node WASM -> %s%n", hash, localBadge);
    }
}

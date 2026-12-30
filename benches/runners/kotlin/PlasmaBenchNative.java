package blood.plasma_bench;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.Locale;

/** Local fallback when kotlinc is not installed; explicitly reports lang="java_raw_jni". */
public final class PlasmaBenchNative {
    public static native long abiHash();
    public static native int wireVersion();
    public static native long plasma_bench_add_cents(long a, long b);
    public static native double plasma_bench_sum_candles(byte[] candles);
    public static native double plasma_bench_sum_soa_columns(byte[] open, byte[] close);
    public static native long plasma_bench_soa_candle_book_new(int count);
    public static native double plasma_bench_soa_candle_book_sum_spread(long handle);
    public static native int plasma_bench_soa_candle_book_drop(long handle);
    public static native byte[] plasma_bench_echo_small_str(byte[] input);
    public static native byte[] plasma_bench_build_snapshot(byte[] input);
    public static native byte[] plasma_bench_build_spill_payload(byte[] input);

    static volatile long sinkI64;
    static volatile double sinkF64;
    static volatile int sinkInt;

    private static int decodeSnapshot(byte[] out) {
        ByteBuffer bb = ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN);
        long id = bb.getLong();
        int ownerLen = bb.getInt();
        byte[] ownerBytes = new byte[ownerLen];
        bb.get(ownerBytes);
        String owner = new String(ownerBytes, StandardCharsets.UTF_8);
        long bal = bb.getLong();
        int nTags = bb.getInt();
        int acc = (int) (id ^ bal) + owner.length();
        for (int i = 0; i < nTags; i++) {
            int tl = bb.getInt();
            byte[] tb = new byte[tl];
            bb.get(tb);
            acc += new String(tb, StandardCharsets.UTF_8).length();
        }
        if (bb.get() != 0) {
            int nl = bb.getInt();
            byte[] nb = new byte[nl];
            bb.get(nb);
            acc += new String(nb, StandardCharsets.UTF_8).length();
        }
        return acc;
    }

    private static void runBench(String name, int iters, Runnable fn) {
        int warm = Math.max(iters / 4, 1);
        for (int w = 0; w < 3; w++) {
            for (int i = 0; i < warm; i++) fn.run();
        }
        double[] samples = new double[21];
        for (int s = 0; s < samples.length; s++) {
            long t0 = System.nanoTime();
            for (int i = 0; i < iters; i++) fn.run();
            long dt = System.nanoTime() - t0;
            samples[s] = (double) dt / (double) iters;
        }
        Arrays.sort(samples);
        double med = samples[samples.length / 2];
        double p95 = samples[(samples.length * 95) / 100];
        double ops = med > 0.0 ? 1e9 / med : 0.0;
        System.out.printf(
            Locale.ROOT,
            "{\"lang\":\"java_raw_jni\",\"bench\":\"%s\",\"median_ns\":%.3f,\"p95_ns\":%.3f,\"ops_per_sec\":%.1f}%n",
            name, med, p95, ops);
    }

    public static void main(String[] args) {
        System.load(args[0]);
        if (abiHash() == 0L) throw new AssertionError("ABI mismatch");

        ByteBuffer c1k = ByteBuffer.allocate(1000 * 24).order(ByteOrder.LITTLE_ENDIAN);
        ByteBuffer c10k = ByteBuffer.allocate(10000 * 24).order(ByteOrder.LITTLE_ENDIAN);
        ByteBuffer o1k = ByteBuffer.allocate(1000 * 8).order(ByteOrder.LITTLE_ENDIAN);
        ByteBuffer cl1k = ByteBuffer.allocate(1000 * 8).order(ByteOrder.LITTLE_ENDIAN);
        ByteBuffer o10k = ByteBuffer.allocate(10000 * 8).order(ByteOrder.LITTLE_ENDIAN);
        ByteBuffer cl10k = ByteBuffer.allocate(10000 * 8).order(ByteOrder.LITTLE_ENDIAN);
        for (int i = 0; i < 10000; i++) {
            double o = 100.0 + i * 0.25;
            double cl = o + 0.5;
            c10k.putLong(i).putDouble(o).putDouble(cl);
            o10k.putDouble(o);
            cl10k.putDouble(cl);
            if (i < 1000) {
                c1k.putLong(i).putDouble(o).putDouble(cl);
                o1k.putDouble(o);
                cl1k.putDouble(cl);
            }
        }
        byte[] c1kArr = c1k.array(), c10kArr = c10k.array();
        byte[] o1kArr = o1k.array(), cl1kArr = cl1k.array();
        byte[] o10kArr = o10k.array(), cl10kArr = cl10k.array();
        long book10k = plasma_bench_soa_candle_book_new(10000);

        final long[] acc = new long[] { 0L };
        runBench("tier0_add_cents", 300_000, () -> { acc[0] = plasma_bench_add_cents(acc[0], 7L); });
        sinkI64 = acc[0];
        runBench("tier1_pod_1k", 5_000, () -> { sinkF64 = plasma_bench_sum_candles(c1kArr); });
        runBench("tier1_pod_10k", 1_000, () -> { sinkF64 = plasma_bench_sum_candles(c10kArr); });
        runBench("tier1_soa_1k", 5_000, () -> { sinkF64 = plasma_bench_sum_soa_columns(o1kArr, cl1kArr); });
        runBench("tier1_soa_10k", 1_000, () -> { sinkF64 = plasma_bench_sum_soa_columns(o10kArr, cl10kArr); });
        runBench("tier1_soa_book_10k", 1_500, () -> { sinkF64 = plasma_bench_soa_candle_book_sum_spread(book10k); });
        runBench("tier2_small_str", 15_000, () -> {
            byte[] sb = "blood-plasma-ffi".getBytes(StandardCharsets.UTF_8);
            byte[] in = ByteBuffer.allocate(4 + sb.length).order(ByteOrder.LITTLE_ENDIAN).putInt(sb.length).put(sb).array();
            byte[] out = plasma_bench_echo_small_str(in);
            int n = ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN).getInt();
            sinkInt = new String(out, 4, n, StandardCharsets.UTF_8).length();
        });
        runBench("tier2_snapshot", 8_000, () -> {
            byte[] in = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(42L).array();
            byte[] out = plasma_bench_build_snapshot(in);
            sinkInt = decodeSnapshot(out);
        });
        runBench("tier2_spill_64k", 800, () -> {
            byte[] in = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(65536).array();
            byte[] out = plasma_bench_build_spill_payload(in);
            int n = ByteBuffer.wrap(out).order(ByteOrder.LITTLE_ENDIAN).getInt();
            sinkInt = new String(out, 4, n, StandardCharsets.UTF_8).length();
        });

        plasma_bench_soa_candle_book_drop(book10k);
    }
}

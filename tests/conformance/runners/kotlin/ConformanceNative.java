package blood.conformance;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

public final class ConformanceNative {
    public static native long abiHash();
    public static native int wireVersion();
    public static native boolean conformance_echo_bool(boolean v);
    public static native byte conformance_echo_i8(byte v);
    public static native byte conformance_echo_u8(byte v);
    public static native short conformance_echo_i16(short v);
    public static native short conformance_echo_u16(short v);
    public static native int conformance_echo_i32(int v);
    public static native int conformance_echo_u32(int v);
    public static native long conformance_echo_i64(long v);
    public static native long conformance_echo_u64(long v);
    public static native float conformance_echo_f32(float v);
    public static native double conformance_echo_f64(double v);
    public static native int conformance_echo_priority(int p);
    public static native int conformance_f32_bits(float v);
    public static native long conformance_f64_bits(double v);
    public static native byte[] conformance_echo_extremes(byte[] x);
    public static native double conformance_sum_outer_padded(byte[] xs);
    public static native double conformance_dot_f64_slices(byte[] a, byte[] b);
    public static native byte[] conformance_echo_str(byte[] input);
    public static native byte[] conformance_make_spill_str(byte[] input);
    public static native byte[] conformance_trigger_trap_wire(byte[] input);
    public static native byte[] conformance_stress_counter_new(byte[] input);
    public static native long conformance_stress_counter_value(long handle);
    public static native long conformance_stress_counter_add(long handle, long delta);
    public static native byte[] conformance_stress_counter_label(long handle, byte[] input);
    public static native int conformance_stress_counter_drop(long handle);

    private static byte[] packStr(String s) {
        byte[] b = s.getBytes(StandardCharsets.UTF_8);
        ByteBuffer bb = ByteBuffer.allocate(4 + b.length).order(ByteOrder.LITTLE_ENDIAN);
        bb.putInt(b.length).put(b);
        return bb.array();
    }

    private static String unpackStr(byte[] wire) {
        ByteBuffer r = ByteBuffer.wrap(wire).order(ByteOrder.LITTLE_ENDIAN);
        int n = r.getInt();
        return new String(wire, 4, n, StandardCharsets.UTF_8);
    }

    public static void main(String[] args) throws Exception {
        System.load(args[0]);
        if (abiHash() == 0L || wireVersion() != 1) throw new AssertionError("ABI mismatch");
        if (!conformance_echo_bool(true) || conformance_echo_bool(false)) throw new AssertionError("bool");
        if (conformance_echo_i8(Byte.MIN_VALUE) != Byte.MIN_VALUE) throw new AssertionError("i8");
        if (conformance_echo_i64(Long.MIN_VALUE) != Long.MIN_VALUE) throw new AssertionError("i64");
        if (conformance_echo_u64(-1L) != -1L) throw new AssertionError("u64");
        if (!Float.isNaN(conformance_echo_f32(Float.NaN))) throw new AssertionError("f32 NaN");
        if (!Double.isNaN(conformance_echo_f64(Double.NaN))) throw new AssertionError("f64 NaN");
        if (conformance_f32_bits(Float.intBitsToFloat(0x80000000)) != 0x80000000) throw new AssertionError("f32 -0.0");
        if (conformance_f64_bits(Double.longBitsToDouble(Long.MIN_VALUE)) != Long.MIN_VALUE) throw new AssertionError("f64 -0.0");

        // Blittable multi-slice dot_f64_slices
        ByteBuffer ab = ByteBuffer.allocate(24).order(ByteOrder.LITTLE_ENDIAN).putDouble(1.0).putDouble(2.0).putDouble(3.0);
        ByteBuffer bb = ByteBuffer.allocate(24).order(ByteOrder.LITTLE_ENDIAN).putDouble(4.0).putDouble(5.0).putDouble(6.0);
        if (Math.abs(conformance_dot_f64_slices(ab.array(), bb.array()) - 32.0) > 1e-12) throw new AssertionError("dot_f64_slices");

        // Unicode + 70 KiB spill
        String uni = "مرحبا שלום 👨‍👩‍👧‍👦 🏳️‍🌈 血液プラズマ";
        if (!uni.equals(unpackStr(conformance_echo_str(packStr(uni))))) throw new AssertionError("unicode");
        ByteBuffer spIn = ByteBuffer.allocate(5).order(ByteOrder.LITTLE_ENDIAN).putInt(70000).put((byte) 'J');
        String spill = unpackStr(conformance_make_spill_str(spIn.array()));
        if (spill.length() != 70000 || spill.charAt(0) != 'J') throw new AssertionError("spill");

        // Cross-thread handle handoff + 4-thread parallel independent handles + double-close + use-after-close
        byte[] nb = "jvm".getBytes(StandardCharsets.UTF_8);
        ByteBuffer cb = ByteBuffer.allocate(4 + nb.length + 8).order(ByteOrder.LITTLE_ENDIAN).putInt(nb.length).put(nb).putLong(10L);
        byte[] cout = conformance_stress_counter_new(cb.array());
        long h = ByteBuffer.wrap(cout).order(ByteOrder.LITTLE_ENDIAN).getLong(1);
        for (int round = 0; round < 2; round++) {
            Thread th = new Thread(() -> { for (int j = 0; j < 500; j++) conformance_stress_counter_add(h, 1L); });
            th.start();
            th.join();
        }
        if (conformance_stress_counter_value(h) != 1010L) throw new AssertionError("handoff value");

        final Throwable[] threadErr = new Throwable[1];
        Thread[] ths = new Thread[4];
        for (int i = 0; i < 4; i++) {
            final int tid = i;
            ths[i] = new Thread(() -> {
                try {
                    byte[] tn = ("jvm-" + tid).getBytes(StandardCharsets.UTF_8);
                    ByteBuffer tcb = ByteBuffer.allocate(4 + tn.length + 8).order(ByteOrder.LITTLE_ENDIAN)
                        .putInt(tn.length).put(tn).putLong(tid * 100L);
                    byte[] tcout = conformance_stress_counter_new(tcb.array());
                    long lh = ByteBuffer.wrap(tcout).order(ByteOrder.LITTLE_ENDIAN).getLong(1);
                    for (int j = 0; j < 250; j++) conformance_stress_counter_add(lh, 1L);
                    if (conformance_stress_counter_value(lh) != tid * 100L + 250L) throw new AssertionError("parallel value");
                    if (!uni.equals(unpackStr(conformance_echo_str(packStr(uni))))) throw new AssertionError("parallel echo");
                    if (conformance_stress_counter_drop(lh) != 1) throw new AssertionError("parallel drop");
                } catch (Throwable t) {
                    threadErr[0] = t;
                }
            });
            ths[i].start();
        }
        for (Thread th : ths) th.join();
        if (threadErr[0] != null) throw new AssertionError("parallel worker failed", threadErr[0]);

        if (conformance_stress_counter_drop(h) != 1 || conformance_stress_counter_drop(h) != 0) throw new AssertionError("double-close");
        boolean sawUac = false;
        try { conformance_stress_counter_label(h, new byte[0]); } catch (IllegalStateException e) { sawUac = true; }
        if (!sawUac) throw new AssertionError("use-after-close");

        // Trap propagation & recovery
        ByteBuffer trIn = ByteBuffer.allocate(4 + 4 + 4).order(ByteOrder.LITTLE_ENDIAN).putInt(1).putInt(4).put("boom".getBytes(StandardCharsets.UTF_8));
        boolean sawTrap = false;
        try { conformance_trigger_trap_wire(trIn.array()); } catch (IllegalStateException e) { sawTrap = e.getMessage().toLowerCase().contains("trap"); }
        if (!sawTrap) throw new AssertionError("trap");
        ByteBuffer okIn = ByteBuffer.allocate(4 + 4 + 2).order(ByteOrder.LITTLE_ENDIAN).putInt(0).putInt(2).put("ok".getBytes(StandardCharsets.UTF_8));
        if (!"ok:ok".equals(unpackStr(conformance_trigger_trap_wire(okIn.array())))) throw new AssertionError("post-trap recovery");

        System.out.println("PASS: JVM JNI universal conformance smoke test!");
    }
}

package blood.ledger;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

public final class LedgerNative {
    public static native long abiHash();
    public static native int wireVersion();
    public static native long ledger_add_cents(long a, long b);
    public static native long ledger_fee_bps(long amountCents, int bps);
    public static native double ledger_sum_candles(byte[] candles);
    public static native byte[] ledger_greet_owner(byte[] input);
    public static native byte[] ledger_audited_transfer(Object auditSink, byte[] input);
    public static native byte[] ledger_ledger_new(byte[] input);
    public static native long ledger_ledger_balance(long handle);
    public static native byte[] ledger_ledger_deposit(long handle, byte[] input);
    public static native byte[] ledger_ledger_large_report(long handle, byte[] input);
    public static native byte[] ledger_ledger_deposit_audited(long handle, Object auditSink, byte[] input);
    public static native int ledger_ledger_drop(long handle);

    static final class JavaAuditSink {
        int feeCalls = 0;
        int txCalls = 0;
        boolean failNext = false;
        boolean crashNext = false;
        boolean bigReply = false;
        long reentrantHandle = 0L;
        boolean sawReentrant = false;
    }

    // Exact static dispatchers invoked by generated `ledger_jni.c`
    public static long dispatch_AuditSink_fee_override(Object target, long amountCents) {
        JavaAuditSink sink = (JavaAuditSink) target;
        sink.feeCalls++;
        return amountCents / 10;
    }

    public static byte[] dispatch_AuditSink_on_tx(Object target, byte[] inBytes) {
        JavaAuditSink sink = (JavaAuditSink) target;
        sink.txCalls++;
        ByteBuffer r = ByteBuffer.wrap(inBytes).order(ByteOrder.LITTLE_ENDIAN);
        int slen = r.getInt();
        String owner = new String(inBytes, 4, slen, StandardCharsets.UTF_8);
        r.position(4 + slen);
        long delta = r.getLong();

        if (sink.reentrantHandle != 0L) {
            long h = sink.reentrantHandle;
            sink.reentrantHandle = 0L;
            try {
                byte[] mb = "re".getBytes(StandardCharsets.UTF_8);
                ByteBuffer sub = ByteBuffer.allocate(8 + 4 + mb.length).order(ByteOrder.LITTLE_ENDIAN);
                sub.putLong(1L).putInt(mb.length).put(mb);
                ledger_ledger_deposit_audited(h, target, sub.array());
            } catch (RuntimeException e) {
                if (e.getMessage() != null && e.getMessage().contains("status 4")) {
                    sink.sawReentrant = true;
                }
            }
        }

        if (sink.crashNext) {
            throw new IllegalArgumentException("unexpected jvm callback bug");
        }
        if (sink.failNext) {
            ByteBuffer w = ByteBuffer.allocate(1 + 4 + 8 + 8).order(ByteOrder.LITTLE_ENDIAN);
            w.put((byte) 1).putInt(0).putLong(77L).putLong(delta);
            return w.array();
        }
        String res = sink.bigReply ? "J".repeat(5200) : ("jvm:" + owner + ":" + delta);
        byte[] rb = res.getBytes(StandardCharsets.UTF_8);
        ByteBuffer w = ByteBuffer.allocate(1 + 4 + rb.length).order(ByteOrder.LITTLE_ENDIAN);
        w.put((byte) 0).putInt(rb.length).put(rb);
        return w.array();
    }

    private static byte[] packStr(String s) {
        byte[] b = s.getBytes(StandardCharsets.UTF_8);
        ByteBuffer bb = ByteBuffer.allocate(4 + b.length).order(ByteOrder.LITTLE_ENDIAN);
        bb.putInt(b.length).put(b);
        return bb.array();
    }

    private static byte[] packStrI64(String s, long v) {
        byte[] b = s.getBytes(StandardCharsets.UTF_8);
        ByteBuffer bb = ByteBuffer.allocate(4 + b.length + 8).order(ByteOrder.LITTLE_ENDIAN);
        bb.putInt(b.length).put(b).putLong(v);
        return bb.array();
    }

    private static byte[] packI64Str(long v, String s) {
        byte[] b = s.getBytes(StandardCharsets.UTF_8);
        ByteBuffer bb = ByteBuffer.allocate(8 + 4 + b.length).order(ByteOrder.LITTLE_ENDIAN);
        bb.putLong(v).putInt(b.length).put(b);
        return bb.array();
    }

    private static String readOkStr(byte[] wire) {
        ByteBuffer r = ByteBuffer.wrap(wire).order(ByteOrder.LITTLE_ENDIAN);
        if (r.get() != 0) throw new AssertionError("expected Ok tag");
        int n = r.getInt();
        return new String(wire, 5, n, StandardCharsets.UTF_8);
    }

    public static void main(String[] args) {
        System.load(args[0]);
        long hash = abiHash();
        if (hash == 0L || wireVersion() != 1) throw new AssertionError("ABI check failed");
        if (ledger_add_cents(150, 275) != 425) throw new AssertionError("add_cents failed");
        if (ledger_fee_bps(10000, 25) != 25) throw new AssertionError("fee_bps failed");

        // Tier 1 packed C-layout Candle array (2 x 24 bytes)
        ByteBuffer cb = ByteBuffer.allocate(48).order(ByteOrder.LITTLE_ENDIAN);
        cb.putLong(1).putDouble(10.0).putDouble(12.5);
        cb.putLong(2).putDouble(12.5).putDouble(15.0);
        if (Math.abs(ledger_sum_candles(cb.array()) - 5.0) > 1e-9) throw new AssertionError("sum_candles failed");

        // Tier 2 string wire roundtrip
        byte[] greetOut = ledger_greet_owner(packStr("Kotlin/JVM"));
        ByteBuffer gr = ByteBuffer.wrap(greetOut).order(ByteOrder.LITTLE_ENDIAN);
        int glen = gr.getInt();
        String gstr = new String(greetOut, 4, glen, StandardCharsets.UTF_8);
        if (!"Blood Plasma welcomes Kotlin/JVM!".equals(gstr)) throw new AssertionError("greet failed: " + gstr);

        // Tier 2 object lifecycle + spill buffer (> 4 KiB)
        byte[] newOut = ledger_ledger_new(packStrI64("Frank", 1000L));
        ByteBuffer nr = ByteBuffer.wrap(newOut).order(ByteOrder.LITTLE_ENDIAN);
        if (nr.get() != 0) throw new AssertionError("Ledger.new failed");
        long handle = nr.getLong();
        if (ledger_ledger_balance(handle) != 1000L) throw new AssertionError("balance failed");

        ByteBuffer rb = ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(300);
        byte[] bigOut = ledger_ledger_large_report(handle, rb.array());
        ByteBuffer br = ByteBuffer.wrap(bigOut).order(ByteOrder.LITTLE_ENDIAN);
        int blen = br.getInt();
        String big = new String(bigOut, 4, blen, StandardCharsets.UTF_8);
        if (blen <= 6000 || !big.contains("[299] owner=Frank balance=1000")) throw new AssertionError("spill failed");

        // Bidirectional JNI foreign service (Direct + Wire + Typed Error + Reverse Spill + Re-entrancy)
        JavaAuditSink sink = new JavaAuditSink();
        String xfer = readOkStr(ledger_audited_transfer(sink, packStrI64("Frank", 1000L)));
        if (!"jvm:Frank:900|net=900|fee=100".equals(xfer) || sink.feeCalls != 1 || sink.txCalls != 1) {
            throw new AssertionError("audited_transfer failed: " + xfer);
        }

        sink.failNext = true;
        byte[] errWire = ledger_audited_transfer(sink, packStrI64("Frank", 1000L));
        ByteBuffer er = ByteBuffer.wrap(errWire).order(ByteOrder.LITTLE_ENDIAN);
        if (er.get() != 1 || er.getInt() != 0 || er.getLong() != 77L || er.getLong() != 900L) {
            throw new AssertionError("JNI error propagation failed");
        }
        sink.failNext = false;

        sink.bigReply = true;
        String bigX = readOkStr(ledger_audited_transfer(sink, packStrI64("Frank", 1000L)));
        if (bigX.length() <= 5200 || !bigX.endsWith("|net=900|fee=100")) {
            throw new AssertionError("JNI reverse spill failed");
        }
        sink.bigReply = false;

        sink.reentrantHandle = handle;
        String dep = readOkStr(ledger_ledger_deposit_audited(handle, sink, packI64Str(250L, "jni-audit")));
        if (!sink.sawReentrant || !"jvm:Frank:250|bal=1250".equals(dep) || ledger_ledger_balance(handle) != 1250L) {
            throw new AssertionError("JNI deposit_audited/re-entrancy failed: " + dep);
        }

        sink.crashNext = true;
        boolean sawCbFail = false;
        try {
            ledger_audited_transfer(sink, packStrI64("Frank", 1000L));
        } catch (IllegalStateException e) {
            if (e.getMessage() != null && e.getMessage().contains("status 5")) sawCbFail = true;
        }
        if (!sawCbFail) throw new AssertionError("expected status 5 on unexpected JNI callback exception");

        boolean sawMethodFail = false;
        try {
            ledger_ledger_deposit_audited(handle, sink, packI64Str(999L, "crash"));
        } catch (IllegalStateException e) {
            if (e.getMessage() != null && e.getMessage().contains("status 5")) sawMethodFail = true;
        }
        if (!sawMethodFail) throw new AssertionError("expected status 5 on DepositAudited callback exception");
        if (ledger_ledger_balance(handle) != 1250L) throw new AssertionError("handle corrupted after callback crash");
        sink.crashNext = false;

        String rec = readOkStr(ledger_ledger_deposit_audited(handle, sink, packI64Str(100L, "after-crash")));
        if (!"jvm:Frank:100|bal=1350".equals(rec) || ledger_ledger_balance(handle) != 1350L) {
            throw new AssertionError("post-crash JNI deposit_audited failed: " + rec);
        }

        if (ledger_ledger_drop(handle) != 1) throw new AssertionError("drop failed");
        System.out.println("PASS: JVM/Kotlin JNI native bridge live test (with bidirectional services, reverse spill, errors & re-entrancy)!");
    }
}

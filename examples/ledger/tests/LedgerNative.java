package blood.ledger;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;

public final class LedgerNative {
    public static native void registerCurrentThread();
    public static native void unregisterCurrentThread();
    public static native void guardEnter();
    public static native void guardLeave();
    public static native PlasmaTrapError lastTrap();
    public static native int lastTrapCode();
    public static native String lastTrapMsg();
    public static native long abiHash();
    public static native int wireVersion();
    public static native long ledger_add_cents(long a, long b);
    public static native long ledger_fee_bps(long amountCents, int bps);
    public static native long ledger_checked_positive(long n);
    public static native double ledger_sum_candles(byte[] candles);
    public static native byte[] ledger_greet_owner(byte[] input);
    public static native byte[] ledger_audited_transfer(Object auditSink, byte[] input);
    public static native byte[] ledger_ledger_new(byte[] input);
    public static native long ledger_ledger_balance(long handle);
    public static native byte[] ledger_ledger_deposit(long handle, byte[] input);
    public static native byte[] ledger_ledger_large_report(long handle, byte[] input);
    public static native byte[] ledger_ledger_note_at(long handle, byte[] input);
    public static native byte[] ledger_ledger_deposit_audited(long handle, Object auditSink, byte[] input);
    public static native int ledger_ledger_drop(long handle);
    public static native int asyncCancel(long handle);
    public static native byte[] asyncAwait(long handle);
    public static native int asyncFree(long handle);
    public static native byte[] streamNext(long subHandle);
    public static native int streamClose(long subHandle);
    public static native int streamFree(long subHandle);
    public static native long watchNext(long watchHandle);
    public static native long ledger_fetch_quote_async_start(byte[] input);
    public static native long ledger_stream_ticks_subscribe(byte[] input, int capacity);
    public static native long ledger_ledger_watch(long handle);
    public static native int ledger_ledger_unwatch(long handle, long watchHandle);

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

        // Zero-polling JNI async, CancellationException on cancel, bounded push streams & watch
        long ah = ledger_fetch_quote_async_start(packStrI64("BTC", 5L));
        if (ah == 0L) throw new AssertionError("JNI async start failed");
        String quote = readOkStr(asyncAwait(ah));
        if (!"QUOTE:BTC@5ms".equals(quote)) throw new AssertionError("JNI async quote mismatch: " + quote);

        long t0 = System.nanoTime();
        long slowH = ledger_fetch_quote_async_start(packStrI64("SLOW", 10000L));
        Thread canceller = new Thread(() -> {
            try { Thread.sleep(25); } catch (InterruptedException ignored) {}
            asyncCancel(slowH);
        });
        canceller.start();
        boolean sawCancel = false;
        try {
            asyncAwait(slowH);
        } catch (java.util.concurrent.CancellationException e) {
            sawCancel = true;
        }
        try { canceller.join(); } catch (InterruptedException ignored) {}
        if (!sawCancel) throw new AssertionError("Expected CancellationException from JNI asyncAwait");
        if ((System.nanoTime() - t0) > 2_000_000_000L) throw new AssertionError("JNI cancel took too long");

        byte[] sb = "BTC".getBytes(StandardCharsets.UTF_8);
        ByteBuffer sbb = ByteBuffer.allocate(4 + sb.length + 4 + 8).order(ByteOrder.LITTLE_ENDIAN);
        sbb.putInt(sb.length).put(sb).putInt(5).putLong(0L);
        long sub = ledger_stream_ticks_subscribe(sbb.array(), 2);
        if (sub == 0L) throw new AssertionError("JNI stream subscribe failed");
        int ticks = 0;
        while (true) {
            byte[] frame = streamNext(sub);
            if (frame == null) break;
            ticks++;
            long ts = ByteBuffer.wrap(frame).order(ByteOrder.LITTLE_ENDIAN).getLong();
            if (ts != ticks) throw new AssertionError("JNI stream ts mismatch: " + ts);
        }
        if (ticks != 5) throw new AssertionError("JNI stream expected 5 ticks, got " + ticks);
        if (streamFree(sub) != 1) throw new AssertionError("JNI streamFree failed");

        long wh = ledger_ledger_watch(handle);
        if (wh == 0L) throw new AssertionError("JNI watch failed");
        long[] watchRev = new long[] { 0L };
        Thread wth = new Thread(() -> { watchRev[0] = watchNext(wh); });
        wth.start();
        try { Thread.sleep(10); } catch (InterruptedException ignored) {}
        ledger_ledger_deposit(handle, packI64Str(50L, "jni-watch"));
        try { wth.join(); } catch (InterruptedException ignored) {}
        if (watchRev[0] <= 0L) throw new AssertionError("JNI watchNext did not wake on deposit");
        if (ledger_ledger_unwatch(handle, wh) != 1) throw new AssertionError("JNI unwatch failed");

        // Intentional Blood traps throw genuine blood.ledger.PlasmaTrapError (never silent 0 or JVM crash)
        registerCurrentThread();
        boolean sawOv = false;
        try {
            ledger_add_cents(Long.MAX_VALUE, 1L);
        } catch (PlasmaTrapError e) {
            if (e.code != 0 && e.trapMessage.contains("integer_overflow")) sawOv = true;
        }
        if (!sawOv) throw new AssertionError("Expected PlasmaTrapError on integer_overflow");

        boolean sawReq = false;
        try {
            ledger_checked_positive(0L);
        } catch (PlasmaTrapError e) {
            if (e.code != 0 && e.trapMessage.contains("requires_violation")) sawReq = true;
        }
        if (!sawReq) throw new AssertionError("Expected PlasmaTrapError on requires_violation");
        if (ledger_checked_positive(21L) != 21L) throw new AssertionError("checked_positive recovery failed");

        boolean sawBc = false;
        try {
            byte[] badIdx = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(999L).array();
            ledger_ledger_note_at(handle, badIdx);
        } catch (PlasmaTrapError e) {
            if (e.code != 0 && e.trapMessage.contains("bounds_check")) sawBc = true;
        }
        if (!sawBc) throw new AssertionError("Expected PlasmaTrapError on bounds_check");

        byte[] okIdx = ByteBuffer.allocate(8).order(ByteOrder.LITTLE_ENDIAN).putLong(0L).array();
        byte[] noteWire = ledger_ledger_note_at(handle, okIdx);
        ByteBuffer noteBuf = ByteBuffer.wrap(noteWire).order(ByteOrder.LITTLE_ENDIAN);
        int noteLen = noteBuf.getInt();
        String noteStr = new String(noteWire, 4, noteLen, StandardCharsets.UTF_8);
        if (!"jni-audit".equals(noteStr) || lastTrapCode() != 0 || lastTrap() != null) {
            throw new AssertionError("post-trap note_at failed: " + noteStr);
        }

        // Cross-thread async worker trap propagates cleanly as PlasmaTrapError
        long trapAh = ledger_fetch_quote_async_start(packStrI64("__TRAP__", 0L));
        if (trapAh == 0L) throw new AssertionError("JNI trap async start failed");
        boolean sawAsyncTrap = false;
        try {
            asyncAwait(trapAh);
        } catch (PlasmaTrapError e) {
            if (e.code == 1 && e.trapMessage.contains("integer_overflow")) sawAsyncTrap = true;
        }
        if (!sawAsyncTrap) throw new AssertionError("Expected PlasmaTrapError from trapped JNI async worker");

        // Cross-thread StreamSink worker trap yields buffered items first, then throws PlasmaTrapError
        byte[] tsb = "__TRAP__".getBytes(StandardCharsets.UTF_8);
        ByteBuffer tsbb = ByteBuffer.allocate(4 + tsb.length + 4 + 8).order(ByteOrder.LITTLE_ENDIAN);
        tsbb.putInt(tsb.length).put(tsb).putInt(2).putLong(0L);
        long trapSub = ledger_stream_ticks_subscribe(tsbb.array(), 4);
        if (trapSub == 0L) throw new AssertionError("JNI trap stream subscribe failed");
        int seenTrapTicks = 0;
        boolean sawStreamTrap = false;
        try {
            while (true) {
                byte[] frame = streamNext(trapSub);
                if (frame == null) break;
                seenTrapTicks++;
                long ts = ByteBuffer.wrap(frame).order(ByteOrder.LITTLE_ENDIAN).getLong();
                if (ts != seenTrapTicks) throw new AssertionError("unexpected trap stream ts: " + ts);
            }
        } catch (PlasmaTrapError e) {
            if (e.code == 1 && e.trapMessage.contains("integer_overflow")) sawStreamTrap = true;
        } finally {
            streamFree(trapSub);
        }
        if (seenTrapTicks != 2 || !sawStreamTrap) {
            throw new AssertionError("Expected 2 buffered ticks + stream PlasmaTrapError, got ticks=" + seenTrapTicks + " trap=" + sawStreamTrap);
        }

        // Service-method mutating trap poisons handle -> status 8 (NOT status 4) + clean drop
        byte[] doomedWire = ledger_ledger_new(packStrI64("DoomedSvc", 100L));
        long doomedHandle = ByteBuffer.wrap(doomedWire).order(ByteOrder.LITTLE_ENDIAN).getLong(1);
        boolean sawSvcTrap = false;
        try {
            ledger_ledger_deposit_audited(doomedHandle, sink, packI64Str(Long.MAX_VALUE, "ov"));
        } catch (PlasmaTrapError e) {
            if (e.code == 1 && e.trapMessage.contains("integer_overflow")) sawSvcTrap = true;
        }
        if (!sawSvcTrap) throw new AssertionError("Expected PlasmaTrapError on JNI deposit_audited overflow");

        boolean sawPoison = false;
        try {
            ledger_ledger_note_at(doomedHandle, okIdx);
        } catch (IllegalStateException e) {
            if (e.getMessage() != null && e.getMessage().contains("status 8")) sawPoison = true;
        }
        if (!sawPoison) throw new AssertionError("Expected status 8 on poisoned JNI handle");
        if (ledger_ledger_drop(doomedHandle) != 1) throw new AssertionError("drop on poisoned JNI handle failed");

        // Nested guardEnter/guardLeave + unregisterCurrentThread + re-entry
        guardEnter();
        guardEnter();
        if (ledger_checked_positive(7L) != 7L) throw new AssertionError("nested guard call failed");
        guardLeave();
        guardLeave();

        if (ledger_ledger_drop(handle) != 1) throw new AssertionError("drop failed");
        unregisterCurrentThread();
        if (ledger_checked_positive(8L) != 8L) throw new AssertionError("re-entry after unregister failed");
        unregisterCurrentThread();
        System.out.println("PASS: JVM/Kotlin JNI native bridge live test (with services, async/cancel, push streams, watch, trap firewall & poison)!");
    }
}

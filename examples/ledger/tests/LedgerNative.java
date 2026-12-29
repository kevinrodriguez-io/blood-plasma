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
    public static native byte[] ledger_ledger_new(byte[] input);
    public static native long ledger_ledger_balance(long handle);
    public static native byte[] ledger_ledger_deposit(long handle, byte[] input);
    public static native byte[] ledger_ledger_large_report(long handle, byte[] input);
    public static native int ledger_ledger_drop(long handle);

    private static byte[] packStr(String s) {
        byte[] b = s.getBytes(StandardCharsets.UTF_8);
        ByteBuffer bb = ByteBuffer.allocate(4 + b.length).order(ByteOrder.LITTLE_ENDIAN);
        bb.putInt(b.length).put(b);
        return bb.array();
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
        byte[] nameBytes = "Frank".getBytes(StandardCharsets.UTF_8);
        ByteBuffer nb = ByteBuffer.allocate(4 + nameBytes.length + 8).order(ByteOrder.LITTLE_ENDIAN);
        nb.putInt(nameBytes.length).put(nameBytes).putLong(1000L);
        byte[] newOut = ledger_ledger_new(nb.array());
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

        if (ledger_ledger_drop(handle) != 1) throw new AssertionError("drop failed");
        System.out.println("PASS: JVM/Kotlin JNI native bridge live test against Blood arm64 dylib!");
    }
}

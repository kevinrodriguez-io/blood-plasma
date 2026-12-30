package blood.rich;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.DoubleBuffer;
import java.nio.FloatBuffer;

public class RichNative {
    public static native long abiHash();
    public static native int wireVersion();
    public static native ByteBuffer directBuffer(long ptr, long byteLen);
    public static native int rich_slice_drop_f64(long handle);
    public static native int rich_slice_drop_u8(long handle);
    public static native int rich_particle_soa_drop(long handle);
    public static native byte[] rich_echo_port(byte[] input);
    public static native byte[] rich_make_f64_ramp(byte[] input);
    public static native byte[] rich_make_particles(byte[] input);
    public static native double rich_weighted_x_sum(byte[] particles_x, byte[] particles_y, byte[] particles_mass);

    private static byte[] u32LE(int v) {
        return ByteBuffer.allocate(4).order(ByteOrder.LITTLE_ENDIAN).putInt(v).array();
    }

    public static void main(String[] args) {
        System.load(args[0]);
        long hash = abiHash();
        if (hash == 0L || wireVersion() != 1) {
            throw new AssertionError("ABI/wire check failed");
        }

        // 1. Refinement check at FFI entry: port=0 must throw IllegalStateException (status 1, no trap!)
        boolean rejected = false;
        try {
            rich_echo_port(new byte[]{0, 0});
        } catch (IllegalStateException ex) {
            rejected = ex.getMessage().contains("status 1");
        }
        if (!rejected) throw new AssertionError("Expected STATUS_BAD_INPUT for port=0");

        // 2. Zero-copy OwnedSlice<f64> via JNI NewDirectByteBuffer
        byte[] rampDesc = rich_make_f64_ramp(u32LE(5));
        ByteBuffer rd = ByteBuffer.wrap(rampDesc).order(ByteOrder.LITTLE_ENDIAN);
        long ptr = rd.getLong();
        long len = rd.getLong();
        long cap = rd.getLong();
        long handle = rd.getLong();
        if (len != 5 || cap < 5 || handle == 0L) throw new AssertionError("Invalid OwnedSlice descriptor");
        DoubleBuffer db = directBuffer(ptr, len * 8L).order(ByteOrder.LITTLE_ENDIAN).asDoubleBuffer();
        if (Math.abs(db.get(4) - 6.0) > 1e-9) throw new AssertionError("Expected ramp[4]==6.0, got " + db.get(4));
        if (rich_slice_drop_f64(handle) != 1) throw new AssertionError("slice drop failed");

        // 3. Zero-copy Particle.SoA via JNI NewDirectByteBuffer + weighted_x_sum round-trip
        byte[] soaDesc = rich_make_particles(u32LE(4));
        ByteBuffer sd = ByteBuffer.wrap(soaDesc).order(ByteOrder.LITTLE_ENDIAN);
        long plen = sd.getLong();
        long phandle = sd.getLong();
        long colX = sd.getLong();
        long colY = sd.getLong();
        long colMass = sd.getLong();
        if (plen != 4 || phandle == 0L) throw new AssertionError("Invalid SoA descriptor");
        ByteBuffer xb = directBuffer(colX, plen * 8L).order(ByteOrder.LITTLE_ENDIAN);
        ByteBuffer yb = directBuffer(colY, plen * 8L).order(ByteOrder.LITTLE_ENDIAN);
        ByteBuffer mb = directBuffer(colMass, plen * 4L).order(ByteOrder.LITTLE_ENDIAN);
        DoubleBuffer xdb = xb.asDoubleBuffer();
        DoubleBuffer ydb = yb.asDoubleBuffer();
        FloatBuffer mfb = mb.asFloatBuffer();
        if (Math.abs(xdb.get(3) - 7.0) > 1e-9 || Math.abs(ydb.get(1) - (-2.5)) > 1e-9 || Math.abs(mfb.get(2) - 3.0f) > 1e-6) {
            throw new AssertionError("Particle.SoA column mismatch");
        }
        byte[] xArr = new byte[(int)(plen * 8)]; xb.get(xArr);
        byte[] yArr = new byte[(int)(plen * 8)]; yb.get(yArr);
        byte[] mArr = new byte[(int)(plen * 4)]; mb.get(mArr);
        double wsum = rich_weighted_x_sum(xArr, yArr, mArr);
        if (Math.abs(wsum - 50.0) > 1e-9) throw new AssertionError("weighted_x_sum expected 50.0, got " + wsum);
        if (rich_particle_soa_drop(phandle) != 1) throw new AssertionError("soa drop failed");

        System.out.println("PASS: JVM/Kotlin JNI Issue #6 live test (NewDirectByteBuffer OwnedSlice & std.SoA + refinement guard)!");
    }
}

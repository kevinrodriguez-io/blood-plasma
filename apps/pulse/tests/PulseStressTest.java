package blood.pulse;

import java.nio.ByteBuffer;
import java.nio.ByteOrder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.atomic.AtomicInteger;
import java.util.concurrent.atomic.AtomicReference;

public final class PulseStressTest {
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

    private static byte[] encodeCompleteArgs(long id, double latencyUs) {
        ByteBuffer bb = ByteBuffer.allocate(16).order(ByteOrder.LITTLE_ENDIAN);
        bb.putLong(id).putDouble(latencyUs);
        return bb.array();
    }

    public static void main(String[] args) throws Exception {
        System.load(args[0]);
        if (PulseNative.abiHash() == 0L || PulseNative.wireVersion() != 1) {
            throw new AssertionError("ABI check failed");
        }

        byte[] newWire = PulseNative.pulse_pulse_board_new(encodeStr("Jvm16ThreadStress"));
        long board = ByteBuffer.wrap(newWire).order(ByteOrder.LITTLE_ENDIAN).getLong();
        if (board == 0L) throw new AssertionError("board creation failed");

        final int waves = 2;
        final int numThreads = 16;
        final int itersPerThread = 25;
        final AtomicInteger completed = new AtomicInteger(0);
        final AtomicReference<Throwable> firstError = new AtomicReference<>(null);

        for (int wave = 0; wave < waves; wave++) {
            final int w = wave;
            CountDownLatch ready = new CountDownLatch(numThreads);
            CountDownLatch start = new CountDownLatch(1);
            List<Thread> threads = new ArrayList<>(numThreads);

            for (int tid = 0; tid < numThreads; tid++) {
                final int id = tid;
                Thread th = new Thread(() -> {
                    ready.countDown();
                    try {
                        start.await();
                        ByteBuffer sb = ByteBuffer.allocate(48).order(ByteOrder.LITTLE_ENDIAN);
                        sb.putLong(id).putDouble(40.0).putDouble(1.0);
                        sb.putLong(id + 1).putDouble(80.0).putDouble(3.0);
                        byte[] sampleBytes = sb.array();

                        for (int i = 0; i < itersPerThread; i++) {
                            String title = "jvm-w" + w + "-t" + id + "-i" + i;
                            byte[] addOut = PulseNative.pulse_pulse_board_add_task(
                                    board, encodeTaskArgs(title, (i % 10) + 1, ((id + i) % 10) + 1));
                            ByteBuffer ar = ByteBuffer.wrap(addOut).order(ByteOrder.LITTLE_ENDIAN);
                            if (ar.get() != 0 || ar.getLong() <= 0L) {
                                throw new AssertionError("add_task failed");
                            }
                            if (i % 5 == 0) {
                                byte[] snapJson = PulseNative.pulse_pulse_board_snapshot_json(board, new byte[0]);
                                if (snapJson.length < 16) throw new AssertionError("snapshot_json too small");
                            }
                            if (PulseNative.pulse_pulse_board_task_count(board) <= 0L) {
                                throw new AssertionError("task_count <= 0");
                            }
                            double avg = PulseNative.pulse_summarize_samples(sampleBytes);
                            if (Math.abs(avg - 70.0) > 1e-9) {
                                throw new AssertionError("summarize_samples=" + avg);
                            }
                            if (i % 4 == 0) {
                                byte[] cl = PulseNative.pulse_pulse_board_claim_next(board, encodeStr("jvm-worker-" + id));
                                ByteBuffer cr = ByteBuffer.wrap(cl).order(ByteOrder.LITTLE_ENDIAN);
                                if (cr.get() != 0) {
                                    long taskId = cr.getLong();
                                    byte[] compOut = PulseNative.pulse_pulse_board_complete_task(
                                            board, encodeCompleteArgs(taskId, 28.5));
                                    if (compOut[0] != 0) throw new AssertionError("complete_task failed");
                                    completed.incrementAndGet();
                                }
                            }
                        }
                    } catch (Throwable t) {
                        firstError.compareAndSet(null, t);
                    }
                }, "pulse-jni-stress-" + w + "-" + id);
                threads.add(th);
                th.start();
            }

            ready.await();
            start.countDown();
            for (Thread th : threads) {
                th.join();
            }
        }

        if (firstError.get() != null) {
            throw new AssertionError("Worker failed", firstError.get());
        }
        long expected = (long) waves * numThreads * itersPerThread;
        long actualCount = PulseNative.pulse_pulse_board_task_count(board);
        long actualRev = PulseNative.pulse_pulse_board_revision(board);
        if (actualCount != expected) {
            throw new AssertionError("Expected " + expected + " tasks, got " + actualCount);
        }
        if (actualRev < expected + 1L) {
            throw new AssertionError("Expected rev >= " + (expected + 1L) + ", got " + actualRev);
        }
        if (completed.get() <= 0 || PulseNative.lastTrapCode() != 0) {
            throw new AssertionError("Unexpected state: completed=" + completed.get() + " trap=" + PulseNative.lastTrapCode());
        }
        if (PulseNative.pulse_pulse_board_drop(board) != 1) {
            throw new AssertionError("drop failed");
        }
        System.out.printf("PASS: Kotlin/JVM JNI 16-thread PulseBoard stress (%d waves x %d OS threads = %d tasks, %d completed, clean thread teardown)!%n",
                waves, numThreads, expected, completed.get());
    }
}

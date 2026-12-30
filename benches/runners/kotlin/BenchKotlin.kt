package blood.plasma_bench

import java.util.Locale

private var sinkI64: Long = 0L
private var sinkF64: Double = 0.0
private var sinkInt: Int = 0

private fun runBench(name: String, iters: Int, fn: () -> Unit) {
    val warm = maxOf(iters / 4, 1)
    repeat(3) {
        repeat(warm) { fn() }
    }
    val samples = DoubleArray(21)
    for (s in samples.indices) {
        val t0 = System.nanoTime()
        repeat(iters) { fn() }
        val dt = System.nanoTime() - t0
        samples[s] = dt.toDouble() / iters.toDouble()
    }
    samples.sort()
    val med = samples[samples.size / 2]
    val p95 = samples[(samples.size * 95) / 100]
    val ops = if (med > 0.0) 1e9 / med else 0.0
    println(
        String.format(
            Locale.ROOT,
            "{\"lang\":\"kotlin_jni\",\"bench\":\"%s\",\"median_ns\":%.3f,\"p95_ns\":%.3f,\"ops_per_sec\":%.1f}",
            name, med, p95, ops,
        )
    )
}

fun main(args: Array<String>) {
    require(args.isNotEmpty()) { "Pass path to libplasma_bench_jni shared library" }
    System.load(args[0])
    PlasmaBenchPlasma.verifyAbi()

    val c10k = List(10_000) { i ->
        val o = 100.0 + i * 0.25
        BenchCandle(ts = i.toLong(), open = o, close = o + 0.5)
    }
    val open10k = List(10_000) { i -> 100.0 + i * 0.25 }
    val close10k = List(10_000) { i -> 100.5 + i * 0.25 }
    val c1k = c10k.subList(0, 1_000)
    val open1k = open10k.subList(0, 1_000)
    val close1k = close10k.subList(0, 1_000)
    val book10k = SoaCandleBook.create(10_000u)

    var acc = 0L
    runBench("tier0_add_cents", 300_000) { acc = addCents(acc, 7L) }
    sinkI64 = acc

    runBench("tier1_pod_1k", 2_000) { sinkF64 = sumCandles(c1k) }
    runBench("tier1_pod_10k", 300) { sinkF64 = sumCandles(c10k) }
    runBench("tier1_soa_1k", 3_000) { sinkF64 = sumSoaColumns(open1k, close1k) }
    runBench("tier1_soa_10k", 400) { sinkF64 = sumSoaColumns(open10k, close10k) }
    runBench("tier1_soa_book_10k", 2_000) { sinkF64 = book10k.sumSpread() }
    runBench("tier2_small_str", 15_000) { sinkInt = echoSmallStr("blood-plasma-ffi").length }
    runBench("tier2_snapshot", 8_000) { sinkInt = buildSnapshot(42uL).tags.size }
    runBench("tier2_spill_64k", 800) { sinkInt = buildSpillPayload(65_536u).length }

    book10k.close()
    if (sinkI64 == Long.MIN_VALUE && sinkF64 == -1.0 && sinkInt == -1) println("")
}

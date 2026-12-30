import Foundation
#if canImport(Dispatch)
import Dispatch
#endif

@inline(never)
func blackBox<T>(_ x: T) -> T { x }

func runBench(_ name: String, iters: Int, _ body: () -> Void) {
    let warm = max(iters / 4, 1)
    for _ in 0..<2 {
        for _ in 0..<warm { body() }
    }
    var samples: [Double] = []
    samples.reserveCapacity(9)
    for _ in 0..<9 {
        let t0 = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<iters { body() }
        let dt = DispatchTime.now().uptimeNanoseconds &- t0
        samples.append(Double(dt) / Double(iters))
    }
    samples.sort()
    let med = samples[samples.count / 2]
    let p95 = samples[(samples.count * 95) / 100]
    let ops = med > 0 ? 1e9 / med : 0
    let medStr = String(format: "%.3f", med)
    let p95Str = String(format: "%.3f", p95)
    let opsStr = String(format: "%.1f", ops)
    print("{\"lang\":\"swift6\",\"bench\":\"\(name)\",\"median_ns\":\(medStr),\"p95_ns\":\(p95Str),\"ops_per_sec\":\(opsStr)}")
}

@main
struct SwiftBenchMain {
    static func main() throws {
        try PlasmaBenchPlasma.verifyABI()

        var c10k: [BenchCandle] = []
        var open10k: [Double] = []
        var close10k: [Double] = []
        c10k.reserveCapacity(10_000)
        open10k.reserveCapacity(10_000)
        close10k.reserveCapacity(10_000)
        for i in 0..<10_000 {
            let o = 100.0 + Double(i) * 0.25
            let cl = o + 0.5
            c10k.append(BenchCandle(ts: Int64(i), open: o, close: cl))
            open10k.append(o)
            close10k.append(cl)
        }
        let c1k = Array(c10k.prefix(1_000))
        let open1k = Array(open10k.prefix(1_000))
        let close1k = Array(close10k.prefix(1_000))
        let book10k = SoaCandleBook(count: 10_000)

        var acc: Int64 = 0
        runBench("tier0_add_cents", iters: 2_000_000) {
            acc = blackBox(addCents(a: acc, b: 7))
        }
        _ = blackBox(acc)

        runBench("tier1_pod_1k", iters: 5_000) {
            _ = blackBox(sumCandles(candles: c1k))
        }
        runBench("tier1_pod_10k", iters: 1_000) {
            _ = blackBox(sumCandles(candles: c10k))
        }
        runBench("tier1_soa_1k", iters: 20_000) {
            _ = blackBox(sumSoaColumns(open: open1k, close: close1k))
        }
        runBench("tier1_soa_10k", iters: 3_000) {
            _ = blackBox(sumSoaColumns(open: open10k, close: close10k))
        }
        runBench("tier1_soa_book_10k", iters: 3_000) {
            _ = blackBox(book10k.sumSpread())
        }
        runBench("tier2_small_str", iters: 30_000) {
            _ = blackBox(echoSmallStr(s: "blood-plasma-ffi"))
        }
        runBench("tier2_snapshot", iters: 15_000) {
            _ = blackBox(buildSnapshot(id: 42))
        }
        runBench("tier2_spill_64k", iters: 1_500) {
            _ = blackBox(buildSpillPayload(byteLen: 65_536))
        }
        book10k.close()
    }
}

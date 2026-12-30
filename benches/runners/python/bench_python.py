import json
import os
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "benches/bindings/python"))

from plasma_bench import BenchCandle, PlasmaBenchLibrary

lib_ext = "dylib" if sys.platform == "darwin" else "so"
lib_path = Path(os.environ.get("BENCH_LIB", ROOT / f"target/libplasma_bench_plasma.{lib_ext}"))
lib = PlasmaBenchLibrary(lib_path)


def run_bench(name: str, iters: int, fn) -> None:
    warm = max(iters // 4, 1)
    for _ in range(warm):
        fn()
    samples = []
    for _ in range(21):
        t0 = time.perf_counter_ns()
        for _ in range(iters):
            fn()
        dt = time.perf_counter_ns() - t0
        samples.append(dt / iters)
    samples.sort()
    med = samples[len(samples) // 2]
    p95 = samples[(len(samples) * 95) // 100]
    ops = 1e9 / med if med > 0 else 0.0
    print(json.dumps({"lang": "python3", "bench": name, "median_ns": round(med, 3), "p95_ns": round(p95, 3), "ops_per_sec": round(ops, 1)}))


c10k = [BenchCandle(ts=i, open=100.0 + i * 0.25, close=100.5 + i * 0.25) for i in range(10_000)]
c1k = c10k[:1_000]
open10k = [100.0 + i * 0.25 for i in range(10_000)]
close10k = [100.5 + i * 0.25 for i in range(10_000)]
open1k = open10k[:1_000]
close1k = close10k[:1_000]
book10k = lib.create_soa_candle_book(10_000)

acc_box = [0]
def _step_add() -> int:
    acc_box[0] = lib.add_cents(acc_box[0], 7)
    return acc_box[0]

run_bench("tier0_add_cents", 20_000, _step_add)
run_bench("tier1_pod_1k", 80, lambda: lib.sum_candles(c1k))
run_bench("tier1_pod_10k", 12, lambda: lib.sum_candles(c10k))
run_bench("tier1_soa_1k", 200, lambda: lib.sum_soa_columns(open1k, close1k))
run_bench("tier1_soa_10k", 30, lambda: lib.sum_soa_columns(open10k, close10k))
run_bench("tier1_soa_book_10k", 1_000, lambda: book10k.sum_spread())
run_bench("tier2_small_str", 2_000, lambda: lib.echo_small_str("blood-plasma-ffi"))
run_bench("tier2_snapshot", 800, lambda: lib.build_snapshot(42))
run_bench("tier2_spill_64k", 200, lambda: lib.build_spill_payload(65_536))

book10k.close()

extern crate plasma_bench_plasma;

use std::hint::black_box;
use std::time::Instant;

fn run_bench<F: FnMut()>(name: &str, iters: usize, mut f: F) {
    let warm = (iters / 4).max(1);
    for _ in 0..2 {
        for _ in 0..warm {
            f();
        }
    }
    let mut samples = [0.0_f64; 21];
    for s in samples.iter_mut() {
        let t0 = Instant::now();
        for _ in 0..iters {
            f();
        }
        *s = t0.elapsed().as_nanos() as f64 / iters as f64;
    }
    samples.sort_by(|a, b| a.partial_cmp(b).unwrap());
    let med = samples[samples.len() / 2];
    let p95 = samples[(samples.len() * 95) / 100];
    let ops = if med > 0.0 { 1e9 / med } else { 0.0 };
    println!(
        "{{\"lang\":\"rust\",\"bench\":\"{}\",\"median_ns\":{:.3},\"p95_ns\":{:.3},\"ops_per_sec\":{:.1}}}",
        name, med, p95, ops
    );
}

fn main() {
    plasma_bench_plasma::verify_abi().expect("ABI mismatch");

    let mut c10k = Vec::with_capacity(10_000);
    let mut open10k = Vec::with_capacity(10_000);
    let mut close10k = Vec::with_capacity(10_000);
    for i in 0..10_000_i64 {
        let o = 100.0 + (i as f64) * 0.25;
        let cl = o + 0.5;
        c10k.push(plasma_bench_plasma::BenchCandle { ts: i, open: o, close: cl });
        open10k.push(o);
        close10k.push(cl);
    }
    let c1k = &c10k[..1_000];
    let open1k = &open10k[..1_000];
    let close1k = &close10k[..1_000];
    let book10k = plasma_bench_plasma::SoaCandleBook::new(10_000);

    let mut acc: i64 = 0;
    run_bench("tier0_add_cents", 1_000_000, || {
        acc = black_box(plasma_bench_plasma::add_cents(black_box(acc), 7));
    });
    black_box(acc);

    run_bench("tier1_pod_1k", 10_000, || {
        black_box(plasma_bench_plasma::sum_candles(black_box(c1k)));
    });
    run_bench("tier1_pod_10k", 1_500, || {
        black_box(plasma_bench_plasma::sum_candles(black_box(&c10k)));
    });
    run_bench("tier1_soa_1k", 10_000, || {
        black_box(plasma_bench_plasma::sum_soa_columns(black_box(open1k), black_box(close1k)));
    });
    run_bench("tier1_soa_10k", 1_500, || {
        black_box(plasma_bench_plasma::sum_soa_columns(black_box(&open10k), black_box(&close10k)));
    });
    run_bench("tier1_soa_book_10k", 1_500, || {
        black_box(book10k.sum_spread());
    });
    run_bench("tier2_small_str", 25_000, || {
        black_box(plasma_bench_plasma::echo_small_str(black_box("blood-plasma-ffi")));
    });
    run_bench("tier2_snapshot", 10_000, || {
        black_box(plasma_bench_plasma::build_snapshot(black_box(42)));
    });
    run_bench("tier2_spill_64k", 1_000, || {
        black_box(plasma_bench_plasma::build_spill_payload(black_box(65_536)));
    });
}

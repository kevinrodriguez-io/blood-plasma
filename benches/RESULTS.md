# Blood Plasma Cross-Language Benchmark Results

_Measured on `Apple M4 Max` (Darwin `arm64`) with `blood 0.0.26 (#26b18274, store vintage #33f2e756)` (`--release` `-O3`), median of 9 timed rounds._

**WASM32 Binary Size (`plasma_bench_plasma.wasm`, zero imports):** `38.6 KiB` raw / **`15.2 KiB` gzip-9** (`15,580` bytes)

| Benchmark | C11 | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **6.95 ns** | **4.43 ns** | **5.10 ns** | **8.15 ns** | **8.13 ns** | 26.0 ns | 241.5 ns | **7.43 ns** |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 488.6 ns | 484.7 ns | 1.10 µs | 812.7 ns | 516.8 ns | 554.0 ns | 306.80 µs | 4.14 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 5.17 µs | 5.19 µs | 19.67 µs | 8.99 µs | 5.55 µs | 5.33 µs | 3.41 ms | 32.69 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 435.1 ns | 435.4 ns | 434.2 ns | 811.6 ns | 472.8 ns | 506.3 ns | 100.96 µs | 2.72 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 4.96 µs | 4.92 µs | 4.92 µs | 7.95 µs | 5.27 µs | 5.16 µs | 1.03 ms | 22.13 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 5.04 µs | 5.00 µs | 5.04 µs | 5.11 µs | 5.36 µs | 5.13 µs | 5.26 µs | 6.10 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 34.8 ns | 113.2 ns | 207.9 ns | 210.3 ns | 212.6 ns | 372.0 ns | 2.28 µs | 710.3 ns |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 107.0 ns | 357.5 ns | 521.4 ns | 288.5 ns | 800.2 ns | 530.6 ns | 6.98 µs | 1.83 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 4.46 µs | 8.60 µs | 7.10 µs | 9.05 µs | 15.39 µs | 10.50 µs | 15.05 µs | 10.37 µs |

### Architectural Context vs. Published UniFFI & BoltFFI Reference Ranges

| Workload | Blood Plasma (Measured Native Rust / C11) | BoltFFI (Published Ref.) | UniFFI (Published Ref.) |
|---|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **4.43 ns** / **6.95 ns** | ~1.5–2.5 ns (Direct C) | ~15–40 ns (C ABI / JNA) |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 484.7 ns / 488.6 ns | ~1–4 µs (Zero-copy slice) | ~25–80 µs (RustBuffer copy/ser) |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 5.19 µs / 5.17 µs | ~10–35 µs (Zero-copy slice) | ~250–800 µs (RustBuffer copy/ser) |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 113.2 ns / 34.8 ns | ~40–85 ns (Wire) | ~120–350 ns (RustBuffer alloc) |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 8.60 µs / 4.46 µs | ~8–25 µs (Wire alloc+copy) | ~18–45 µs (RustBuffer alloc+copy) |

> Reproduce locally: `sh benches/run_benchmarks.sh` (JSON in `benches/results.json`, full report in `benches/RESULTS.md`).

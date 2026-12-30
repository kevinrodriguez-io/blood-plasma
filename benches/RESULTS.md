# Blood Plasma Cross-Language Benchmark Results

_Measured on `Apple M4 Max` (Darwin `arm64`) with `blood 0.0.26 (#26b18274, store vintage #33f2e756)` (`--release` `-O3`), median of **21 timed rounds** (`p95` = 20th/21 sorted round, end-to-end encode + FFI + decode across all runners)._

**WASM32 Binary Size (`plasma_bench_plasma.wasm`, zero imports):** `41.2 KiB` raw / **`16.1 KiB` gzip-9** (`16,516` bytes)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Java/Raw JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **6.80 ns** | **4.09 ns** | **6.42 ns** | **8.13 ns** | **8.21 ns** | 19.9 ns | 267.6 ns | **7.71 ns** |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 487.3 ns | 501.5 ns | 1.15 µs | 810.4 ns | 532.5 ns | 557.4 ns | 322.95 µs | 4.15 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 5.67 µs | 5.30 µs | 19.63 µs | 8.62 µs | 5.74 µs | 5.70 µs | 3.40 ms | 39.86 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 476.7 ns | 435.8 ns | 440.3 ns | 852.4 ns | 498.4 ns | 515.3 ns | 100.90 µs | 2.50 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 5.25 µs | 4.92 µs | 4.97 µs | 7.97 µs | 5.47 µs | 5.67 µs | 1.02 ms | 22.20 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 5.26 µs | 4.99 µs | 5.07 µs | 5.03 µs | 5.52 µs | 5.74 µs | 5.22 µs | 6.04 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 45.8 ns | 115.3 ns | 204.4 ns | 224.4 ns | 220.4 ns | 378.1 ns | 2.27 µs | 735.8 ns |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 260.0 ns | 338.3 ns | 545.8 ns | 471.0 ns | 828.9 ns | 548.5 ns | 6.91 µs | 1.83 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 23.00 µs | 9.18 µs | 7.30 µs | 9.55 µs | 16.74 µs | 10.48 µs | 15.38 µs | 10.36 µs |

### Methodology & 3-Tier Architecture Notes

- **Tier 0 (`Direct`)**: register-passed scalars (`add_cents`) with zero buffer allocation or serialization.
- **Tier 1 (`Blittable` / `std.SoA`)**: contiguous `@repr(C)` POD struct slices (`sum_candles`), contiguous `std.SoA` f64 column slices (`sum_soa_columns`), and stateful in-Blood `SoaCandleBook` handles (`sum_spread`, ~5 µs for 10,000 rows even from Python and Node WASM32 because data stays in Blood memory).
- **Tier 2 (`PWF v1` Wire)**: every runner performs full end-to-end wire encode, Blood FFI call, and output decode (including allocating & decoding all snapshot fields and 64 KiB `std.hot` spill drains).
- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full report in `benches/RESULTS.md`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).

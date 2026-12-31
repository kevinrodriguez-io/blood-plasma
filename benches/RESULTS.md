# Blood Plasma Cross-Language Benchmark Results

_Measured on `Apple M2 Pro (Virtual)` (Darwin `arm64`) with `blood 0.0.26 (#26b18274, store vintage #33f2e756)` (`--release` `-O3`), median of **21 timed rounds** (`p95` = 20th/21 sorted round, end-to-end encode + FFI + decode across all runners)._

**WASM32 Binary Size (`plasma_bench_plasma.wasm`, zero imports):** `128.8 KiB` raw / **`47.9 KiB` gzip-9** (`49,034` bytes)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **4.86 ns** | 15.1 ns | 30.9 ns | 25.3 ns | 23.1 ns | 78.0 ns | 753.0 ns | 37.8 ns |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 996.1 ns | 983.2 ns | 1.88 µs | 3.48 µs | 1.02 µs | 1.10 µs | 431.06 µs | 7.30 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 10.46 µs | 10.24 µs | 33.16 µs | 31.24 µs | 10.10 µs | 10.28 µs | 4.73 ms | 73.55 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 967.3 ns | 930.4 ns | 969.5 ns | 3.04 µs | 1.01 µs | 1.11 µs | 134.05 µs | 5.65 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 10.23 µs | 10.67 µs | 10.42 µs | 30.98 µs | 10.09 µs | 10.16 µs | 1.39 ms | 42.73 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 10.75 µs | 10.80 µs | 10.44 µs | 10.34 µs | 10.56 µs | 10.71 µs | 11.24 µs | 9.52 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 90.8 ns | 201.5 ns | 605.3 ns | 242.7 ns | 318.2 ns | 856.2 ns | 3.16 µs | 1.22 µs |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 463.1 ns | 610.8 ns | 1.60 µs | 506.7 ns | 1.10 µs | 1.25 µs | 8.16 µs | 2.89 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 38.55 µs | 15.26 µs | 10.80 µs | 26.35 µs | 22.94 µs | 18.25 µs | 26.78 µs | 25.88 µs |

### Methodology & 3-Tier Architecture Notes

- **Tier 0 (`Direct`)**: register-passed scalars (`add_cents`) with zero buffer allocation or serialization.
- **Tier 1 (`Blittable` / `std.SoA`)**: contiguous `@repr(C)` POD struct slices (`sum_candles`), contiguous `std.SoA` f64 column slices (`sum_soa_columns`), and stateful in-Blood `SoaCandleBook` handles (`sum_spread`, 9.52 µs–11.24 µs for 10,000 rows even from Python and Node WASM32 because data stays in Blood memory).
- **Tier 2 (`PWF v1` Wire)**: every runner performs full end-to-end wire encode, Blood FFI call, and output decode (including allocating & decoding all snapshot fields and 64 KiB `std.hot` spill drains).
- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full report in `benches/RESULTS.md`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).

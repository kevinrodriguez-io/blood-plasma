# Blood Plasma Cross-Language Benchmark Results

_Measured on `Apple M4 Max` (Darwin `arm64`) with `blood 0.0.26 (#26b18274, store vintage #33f2e756)` (`--release` `-O3`), median of **21 timed rounds** (`p95` = 20th/21 sorted round, end-to-end encode + FFI + decode across all runners)._

**WASM32 Binary Size (`plasma_bench_plasma.wasm`, zero imports):** `137.9 KiB` raw / **`51.8 KiB` gzip-9** (`53,014` bytes)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Java/Raw JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **7.23 ns** | **4.36 ns** | **6.71 ns** | **7.21 ns** | **8.52 ns** | 19.9 ns | 268.0 ns | **7.51 ns** |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 536.0 ns | 526.3 ns | 1.20 µs | 876.6 ns | 558.6 ns | 562.3 ns | 319.02 µs | 4.11 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 5.75 µs | 5.81 µs | 22.53 µs | 9.62 µs | 5.88 µs | 5.87 µs | 3.52 ms | 37.81 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 488.5 ns | 487.5 ns | 478.2 ns | 921.9 ns | 486.1 ns | 529.4 ns | 103.68 µs | 2.84 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 5.39 µs | 5.59 µs | 5.50 µs | 8.89 µs | 5.45 µs | 5.59 µs | 1.02 ms | 23.83 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 5.67 µs | 5.73 µs | 5.66 µs | 5.64 µs | 5.64 µs | 5.76 µs | 6.02 µs | 6.62 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 38.8 ns | 120.5 ns | 213.8 ns | 243.0 ns | 220.4 ns | 421.4 ns | 2.36 µs | 739.7 ns |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 118.1 ns | 364.0 ns | 541.4 ns | 509.3 ns | 834.2 ns | 612.4 ns | 7.09 µs | 1.86 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 5.53 µs | 9.37 µs | 7.67 µs | 10.25 µs | 16.88 µs | 11.44 µs | 16.64 µs | 10.63 µs |

### Methodology & 3-Tier Architecture Notes

- **Tier 0 (`Direct`)**: register-passed scalars (`add_cents`) with zero buffer allocation or serialization.
- **Tier 1 (`Blittable` / `std.SoA`)**: contiguous `@repr(C)` POD struct slices (`sum_candles`), contiguous `std.SoA` f64 column slices (`sum_soa_columns`), and stateful in-Blood `SoaCandleBook` handles (`sum_spread`, ~5 µs for 10,000 rows even from Python and Node WASM32 because data stays in Blood memory).
- **Tier 2 (`PWF v1` Wire)**: every runner performs full end-to-end wire encode, Blood FFI call, and output decode (including allocating & decoding all snapshot fields and 64 KiB `std.hot` spill drains).
- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full report in `benches/RESULTS.md`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).

# Blood Plasma Cross-Language Benchmark Results

![Blood Plasma cross-language latency chart](chart.svg)

## Primary Run — Darwin `arm64` (`Apple M1 (Virtual)`)

_Measured on `Apple M1 (Virtual)` (Darwin `arm64`) with `blood 0.0.26 (#26b18274, store vintage #33f2e756)` (`--release` `-O3`), median of **21 timed rounds** (`p95` = 20th/21 sorted round, end-to-end encode + FFI + decode across all runners)._

**WASM32 Binary Size (`plasma_bench_plasma.wasm`, zero imports):** `122.2 KiB` raw / **`45.1 KiB` gzip-9** (`46,201` bytes)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **5.11 ns** | 15.6 ns | 27.9 ns | 26.2 ns | 30.4 ns | 92.2 ns | 746.6 ns | 44.8 ns |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 1.23 µs | 1.32 µs | 2.91 µs | 6.33 µs | 1.30 µs | 1.26 µs | 588.57 µs | 10.85 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 13.01 µs | 12.67 µs | 36.51 µs | 47.75 µs | 13.97 µs | 11.52 µs | 6.02 ms | 147.45 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 1.15 µs | 1.21 µs | 1.02 µs | 3.64 µs | 1.43 µs | 1.22 µs | 162.75 µs | 8.27 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 12.41 µs | 12.31 µs | 11.10 µs | 35.73 µs | 13.18 µs | 12.60 µs | 1.67 ms | 75.21 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 13.39 µs | 13.72 µs | 12.10 µs | 12.68 µs | 14.73 µs | 12.25 µs | 12.07 µs | 10.94 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 109.8 ns | 262.8 ns | 568.7 ns | 268.0 ns | 486.2 ns | 923.6 ns | 3.33 µs | 2.05 µs |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 625.1 ns | 852.9 ns | 2.22 µs | 638.1 ns | 1.52 µs | 1.25 µs | 10.36 µs | 4.63 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 44.75 µs | 20.61 µs | 17.98 µs | 38.18 µs | 48.52 µs | 24.63 µs | 32.03 µs | 35.65 µs |

### Methodology & 3-Tier Architecture Notes

- **Tier 0 (`Direct`)**: register-passed scalars (`add_cents`) with zero buffer allocation or serialization.
- **Tier 1 (`Blittable` / `std.SoA`)**: contiguous `@repr(C)` POD struct slices (`sum_candles`), contiguous `std.SoA` f64 column slices (`sum_soa_columns`), and stateful in-Blood `SoaCandleBook` handles (`sum_spread`, 10.94 µs–14.73 µs for 10,000 rows even from Python and Node WASM32 because data stays in Blood memory).
- **Tier 2 (`PWF v1` Wire)**: every runner performs full end-to-end wire encode, Blood FFI call, and output decode (including allocating & decoding all snapshot fields and 64 KiB `std.hot` spill drains).
- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full dual-OS + `p95` report in `benches/RESULTS.md`, chart in `benches/chart.svg`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).

### Primary `p95` Latency (20th of 21 Timed Rounds)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **8.31 ns** | 20.8 ns | 35.2 ns | 55.3 ns | 46.5 ns | 96.4 ns | 792.1 ns | 94.2 ns |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 2.02 µs | 1.83 µs | 4.46 µs | 14.81 µs | 1.51 µs | 1.96 µs | 975.13 µs | 22.57 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 15.21 µs | 19.54 µs | 39.54 µs | 199.34 µs | 16.77 µs | 12.22 µs | 8.69 ms | 218.00 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 1.53 µs | 1.47 µs | 1.25 µs | 6.12 µs | 1.82 µs | 1.35 µs | 226.98 µs | 14.08 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 14.14 µs | 14.77 µs | 13.48 µs | 52.19 µs | 17.09 µs | 15.52 µs | 2.21 ms | 105.97 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 17.84 µs | 17.83 µs | 14.94 µs | 14.46 µs | 19.30 µs | 13.63 µs | 16.10 µs | 13.79 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 135.4 ns | 537.6 ns | 894.2 ns | 375.5 ns | 845.8 ns | 1.24 µs | 3.77 µs | 2.59 µs |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 1.30 µs | 1.24 µs | 4.18 µs | 1.14 µs | 2.34 µs | 1.48 µs | 22.30 µs | 7.00 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 53.24 µs | 28.93 µs | 27.27 µs | 98.42 µs | 76.05 µs | 30.88 µs | 40.74 µs | 48.04 µs |

## Linux Baseline — Linux `x86_64` (`AMD EPYC 9V74 80-Core Processor`)

_Measured on `AMD EPYC 9V74 80-Core Processor` (Linux `x86_64`) with `blood 0.0.26 (#9278c48e, store vintage #33f2e756)` (`--release` `-O3`), median of **21 timed rounds** (`p95` = 20th/21 sorted round, end-to-end encode + FFI + decode across all runners)._

**WASM32 Binary Size (`plasma_bench_plasma.wasm`, zero imports):** `124.0 KiB` raw / **`45.9 KiB` gzip-9** (`47,002` bytes)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **6.67 ns** | 10.9 ns | 18.3 ns | 18.3 ns | 33.7 ns | 81.3 ns | 969.7 ns | 47.9 ns |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 796.6 ns | 796.1 ns | 1.87 µs | 3.94 µs | 845.0 ns | 896.2 ns | 529.56 µs | 9.43 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 8.17 µs | 8.17 µs | 18.36 µs | 33.55 µs | 8.21 µs | 8.28 µs | 6.23 ms | 58.05 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 797.9 ns | 798.2 ns | 802.4 ns | 3.89 µs | 844.7 ns | 892.4 ns | 201.81 µs | 5.34 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 8.16 µs | 8.17 µs | 8.19 µs | 29.55 µs | 8.22 µs | 8.33 µs | 2.04 ms | 38.00 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 8.36 µs | 8.37 µs | 8.38 µs | 8.40 µs | 8.40 µs | 8.48 µs | 9.30 µs | 8.42 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 55.7 ns | 133.9 ns | 384.9 ns | 148.6 ns | 273.6 ns | 1.02 µs | 4.90 µs | 2.10 µs |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 321.8 ns | 425.1 ns | 1.37 µs | 441.9 ns | 1.15 µs | 1.35 µs | 11.93 µs | 3.80 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 42.13 µs | 27.15 µs | 9.90 µs | 19.43 µs | 65.66 µs | 27.18 µs | 17.89 µs | 15.94 µs |

### Methodology & 3-Tier Architecture Notes

- **Tier 0 (`Direct`)**: register-passed scalars (`add_cents`) with zero buffer allocation or serialization.
- **Tier 1 (`Blittable` / `std.SoA`)**: contiguous `@repr(C)` POD struct slices (`sum_candles`), contiguous `std.SoA` f64 column slices (`sum_soa_columns`), and stateful in-Blood `SoaCandleBook` handles (`sum_spread`, 8.36 µs–9.30 µs for 10,000 rows even from Python and Node WASM32 because data stays in Blood memory).
- **Tier 2 (`PWF v1` Wire)**: every runner performs full end-to-end wire encode, Blood FFI call, and output decode (including allocating & decoding all snapshot fields and 64 KiB `std.hot` spill drains).
- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full dual-OS + `p95` report in `benches/RESULTS.md`, chart in `benches/chart.svg`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).

### Linux Baseline `p95` Latency (20th of 21 Timed Rounds)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **6.92 ns** | 11.0 ns | 18.3 ns | 20.6 ns | 52.4 ns | 84.1 ns | 976.7 ns | 88.1 ns |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 799.4 ns | 799.3 ns | 1.87 µs | 13.33 µs | 846.9 ns | 941.2 ns | 556.75 µs | 17.98 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 8.20 µs | 8.18 µs | 18.45 µs | 97.19 µs | 8.30 µs | 8.31 µs | 6.46 ms | 148.04 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 799.7 ns | 801.5 ns | 805.8 ns | 4.38 µs | 857.5 ns | 926.7 ns | 202.96 µs | 9.58 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 8.17 µs | 8.18 µs | 8.21 µs | 31.35 µs | 8.25 µs | 8.57 µs | 2.16 ms | 68.13 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 8.40 µs | 8.40 µs | 8.41 µs | 8.44 µs | 8.42 µs | 8.76 µs | 9.32 µs | 8.55 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 56.5 ns | 135.6 ns | 388.6 ns | 340.2 ns | 342.1 ns | 1.22 µs | 5.87 µs | 2.44 µs |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 327.9 ns | 433.1 ns | 1.38 µs | 681.8 ns | 1.23 µs | 1.55 µs | 12.14 µs | 4.37 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 42.70 µs | 27.21 µs | 9.96 µs | 20.49 µs | 67.52 µs | 51.01 µs | 18.04 µs | 18.86 µs |

## Benchmark Gates Enforced in CI

- **Tier 0 register ceiling**: C11 and Rust `<= 50 ns`, Node WASM32 `<= 120 ns` (`add_cents`).
- **Tier 1 zero-copy ceiling**: C11 and Rust `sum_candles` (1k) `<= 5 µs`; `sum_soa_columns` (1k) `<= 1.5x` AoS.
- **Tier 1 in-Blood `std.SoA`**: `SoaCandleBook.sum_spread` (10k rows) `<= 50 µs` across every language.
- **Tier 2 inline vs. spill**: `echo_small_str` (4 KiB scratch) strictly faster than `build_spill_payload` (64 KiB `std.hot` spill).
- **WASM32 binary size**: raw and gzip-9 bytes must stay within `1.15x` of the checked-in baseline.
- **Regression cap**: same-CPU median `<= 2.5x` (with a 4 ns sub-10 ns jitter cushion).

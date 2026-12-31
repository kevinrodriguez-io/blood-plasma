# Blood Plasma Cross-Language Benchmark Results

![Blood Plasma cross-language latency chart](chart.svg)

## Primary Run — Darwin `arm64` (`Apple M2 Pro (Virtual)`)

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
- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full dual-OS + `p95` report in `benches/RESULTS.md`, chart in `benches/chart.svg`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).

### Primary `p95` Latency (20th of 21 Timed Rounds)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **5.19 ns** | 15.6 ns | 31.8 ns | 26.8 ns | 25.5 ns | 86.7 ns | 763.0 ns | 55.8 ns |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 1.12 µs | 1.15 µs | 1.92 µs | 8.83 µs | 1.07 µs | 1.12 µs | 451.02 µs | 10.11 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 10.85 µs | 11.40 µs | 35.24 µs | 41.11 µs | 10.78 µs | 10.53 µs | 5.89 ms | 160.96 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 1.08 µs | 1.04 µs | 1.01 µs | 3.49 µs | 1.06 µs | 1.11 µs | 144.49 µs | 15.31 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 10.53 µs | 16.14 µs | 10.99 µs | 34.38 µs | 10.23 µs | 10.42 µs | 1.46 ms | 69.84 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 11.28 µs | 14.91 µs | 10.98 µs | 10.92 µs | 10.72 µs | 10.94 µs | 11.39 µs | 9.87 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 94.0 ns | 250.7 ns | 618.8 ns | 301.9 ns | 418.1 ns | 907.2 ns | 3.21 µs | 1.34 µs |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 518.0 ns | 653.4 ns | 1.62 µs | 607.0 ns | 1.23 µs | 1.29 µs | 8.31 µs | 3.46 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 42.54 µs | 18.76 µs | 10.89 µs | 39.31 µs | 26.69 µs | 19.61 µs | 27.47 µs | 30.46 µs |

## Linux Baseline — Linux `x86_64` (`INTEL(R) XEON(R) PLATINUM 8573C`)

_Measured on `INTEL(R) XEON(R) PLATINUM 8573C` (Linux `x86_64`) with `blood 0.0.26 (#9278c48e, store vintage #33f2e756)` (`--release` `-O3`), median of **21 timed rounds** (`p95` = 20th/21 sorted round, end-to-end encode + FFI + decode across all runners)._

**WASM32 Binary Size (`plasma_bench_plasma.wasm`, zero imports):** `130.7 KiB` raw / **`48.7 KiB` gzip-9** (`49,915` bytes)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **7.13 ns** | 12.4 ns | 23.6 ns | 18.0 ns | 32.2 ns | 112.5 ns | 924.5 ns | 52.6 ns |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 528.1 ns | 535.1 ns | 1.68 µs | 4.09 µs | 620.5 ns | 648.1 ns | 554.51 µs | 7.80 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 5.58 µs | 5.59 µs | 24.03 µs | 47.88 µs | 5.82 µs | 5.71 µs | 6.33 ms | 56.44 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 537.8 ns | 541.3 ns | 555.1 ns | 3.94 µs | 633.0 ns | 653.5 ns | 217.06 µs | 4.62 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 5.60 µs | 5.60 µs | 5.63 µs | 32.63 µs | 5.95 µs | 5.76 µs | 2.21 ms | 34.69 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 5.79 µs | 5.81 µs | 5.85 µs | 5.85 µs | 6.21 µs | 5.99 µs | 6.69 µs | 5.93 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 57.8 ns | 128.1 ns | 416.2 ns | 164.8 ns | 546.1 ns | 1.14 µs | 5.34 µs | 2.27 µs |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 351.8 ns | 463.6 ns | 1.45 µs | 482.1 ns | 1.17 µs | 1.57 µs | 12.22 µs | 4.22 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 26.23 µs | 10.55 µs | 11.60 µs | 27.13 µs | 47.64 µs | 27.00 µs | 20.65 µs | 17.39 µs |

### Methodology & 3-Tier Architecture Notes

- **Tier 0 (`Direct`)**: register-passed scalars (`add_cents`) with zero buffer allocation or serialization.
- **Tier 1 (`Blittable` / `std.SoA`)**: contiguous `@repr(C)` POD struct slices (`sum_candles`), contiguous `std.SoA` f64 column slices (`sum_soa_columns`), and stateful in-Blood `SoaCandleBook` handles (`sum_spread`, 5.79 µs–6.69 µs for 10,000 rows even from Python and Node WASM32 because data stays in Blood memory).
- **Tier 2 (`PWF v1` Wire)**: every runner performs full end-to-end wire encode, Blood FFI call, and output decode (including allocating & decoding all snapshot fields and 64 KiB `std.hot` spill drains).
- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full dual-OS + `p95` report in `benches/RESULTS.md`, chart in `benches/chart.svg`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).

### Linux Baseline `p95` Latency (20th of 21 Timed Rounds)

| Benchmark | C11 (End-to-End) | Rust | Swift 6 | Kotlin/JNI | C# (.NET) | Go (cgo) | Python 3 | Node WASM32 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Tier 0: `add_cents(a, b)` (register i64) | **7.31 ns** | 12.6 ns | 24.4 ns | 24.1 ns | 63.4 ns | 115.7 ns | 940.9 ns | 145.4 ns |
| Tier 1: `sum_candles` (1,000 `@repr(C)` POD structs) | 529.4 ns | 538.1 ns | 1.69 µs | 11.92 µs | 1.02 µs | 682.9 ns | 567.87 µs | 22.48 µs |
| Tier 1: `sum_candles` (10,000 `@repr(C)` POD structs) | 5.60 µs | 5.63 µs | 25.17 µs | 124.93 µs | 6.19 µs | 5.92 µs | 6.83 ms | 113.28 µs |
| Tier 1: `sum_soa_columns` (1,000 `std.SoA` f64 columns) | 541.2 ns | 543.4 ns | 559.8 ns | 4.77 µs | 643.0 ns | 698.4 ns | 219.93 µs | 12.12 µs |
| Tier 1: `sum_soa_columns` (10,000 `std.SoA` f64 columns) | 5.61 µs | 5.61 µs | 5.69 µs | 73.79 µs | 6.01 µs | 6.49 µs | 2.33 ms | 59.21 µs |
| Tier 1: `SoaCandleBook.sum_spread` (10,000 in-Blood `std.SoA`) | 5.87 µs | 5.83 µs | 5.87 µs | 5.93 µs | 6.27 µs | 6.34 µs | 6.90 µs | 6.49 µs |
| Tier 2: `echo_small_str` (16 B string, 4 KiB inline scratch) | 58.7 ns | 159.3 ns | 418.4 ns | 604.6 ns | 714.8 ns | 1.39 µs | 5.91 µs | 3.12 µs |
| Tier 2: `build_snapshot` (medium struct, 8 tags + `Option`) | 357.7 ns | 470.0 ns | 1.45 µs | 1.32 µs | 3.78 µs | 1.90 µs | 13.54 µs | 5.05 µs |
| Tier 2: `build_spill_payload` (64 KiB `std.hot` spill + drain) | 30.68 µs | 10.68 µs | 11.79 µs | 33.15 µs | 70.01 µs | 30.57 µs | 20.90 µs | 23.36 µs |

## Benchmark Gates Enforced in CI

- **Tier 0 register ceiling**: C11 and Rust `<= 50 ns`, Node WASM32 `<= 120 ns` (`add_cents`).
- **Tier 1 zero-copy ceiling**: C11 and Rust `sum_candles` (1k) `<= 5 µs`; `sum_soa_columns` (1k) `<= 1.5x` AoS.
- **Tier 1 in-Blood `std.SoA`**: `SoaCandleBook.sum_spread` (10k rows) `<= 50 µs` across every language.
- **Tier 2 inline vs. spill**: `echo_small_str` (4 KiB scratch) strictly faster than `build_spill_payload` (64 KiB `std.hot` spill).
- **WASM32 binary size**: raw and gzip-9 bytes must stay within `1.15x` of the checked-in baseline.
- **Regression cap**: same-CPU median `<= 2.5x` (with a 4 ns sub-10 ns jitter cushion).

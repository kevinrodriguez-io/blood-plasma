# Blood Plasma (`blood-plasma`)

A **self-hosted Pure Blood** multi-language FFI bindings generator for the [Blood](https://github.com/anomalyco/blood) ecosystem — inspired by BoltFFI's 3-tier zero-copy architecture, fixing UniFFI's historical flaws, and engineered with **Swift 6 / SwiftUI**, **Kotlin / Android / Jetpack Compose / KMP**, and **WebAssembly** as first-class citizens.

## Native Blood Syntax (Compiler-Checked `@deriver`)

No `.udl` files and no comment hacks — Blood Plasma uses Blood's native `std.meta` `@deriver(...)` traits so typos and invalid options fail `blood check` immediately:

```blood
@repr(C) @derive(Copy, Eq, Show, plasma_rt.Data)
pub struct MetricSample {
    pub ts_ms: i64
    pub latency_us: f64
    pub load: f64
}

@derive(Copy, Eq, Show, plasma_rt.Error)
pub enum PulseError {
    EmptyTitle
    TaskNotFound { id: u64 }
}

@derive(plasma_rt.Object)
@plasma_rt.Object(observable: true)
pub struct PulseBoard { /* ... */ }

@derive(plasma_rt.Export)
pub fn summarize_samples(samples: [MetricSample]) -> f64 { /* ... */ }
```

## Why Plasma (Lessons Learned from UniFFI)

| UniFFI Limitation | Blood Plasma Design |
|---|---|
| Separate `.udl` files drift from source; proc-macros hide contracts in opaque binary blobs | **Blood source is truth** via native `@derive(plasma_rt.*)` traits, emitting a human-readable, CI-diffable `.plasma.ir.json` + standard **WIT** (`.wit`) |
| Serializes everything through `RustBuffer` + global handle-map mutex contention | **3-Tier ABI**: Tier 0 register primitives, Tier 1 zero-copy `@repr(C)` POD structs & `[T]` slices, Tier 2 compact little-endian `PWF v1` wire format + 4 KiB inline scratch / `std.hot` spill dual path |
| Requires `unsafe` pointer glue in exported crates | **Zero `std.Unsafe`** in generated Blood FFI scaffolding — opaque cross-thread handles & spill buffers use Blood's built-in `std.hot` |
| Weak cross-FFI error & callback ergonomics | Maps Blood's **`fails { E }`** to Swift 6 typed `throws(E)`, Kotlin `sealed class` exceptions, Rust `Result<T, E>`, Go `(T, error)`, and **`needs { Service }`** to host protocols/interfaces |
| Manual mobile UI boilerplate | First-class **SwiftUI `@Observable @MainActor` stores** and **Kotlin Compose reactive stores** generated for observable Blood objects |

## Workspace Layout

- [workspace.blood](workspace.blood) — Blood workspace root
- [pkg/plasma_rt/](pkg/plasma_rt/) — Zero-`std.Unsafe` Blood FFI runtime (`WireWriter`, zero-copy `WireCursor`, dual-path `finish_out`/`drain_spill`, `std.hot` handles, `EventStream`, 64-bit FNV-1a `AbiHasher`, native `@deriver` traits)
- [pkg/plasma/](pkg/plasma/) — Self-hosted Pure Blood compiler & CLI (`inspect`, `generate`, `pack`, `check-abi`), IR (`@derive(std.Json)`), Blood parser, WIT emitter, Blood scaffolding generator, all 9 target backends (+ JDK 22+ Panama FFM, CPython `abi3`, and cgo-free Go `purego`), and native ecosystem packagers (`plasma pack`)
- [examples/ledger/](examples/ledger/) — Showcase Blood library verified live across C11, C++23, Rust, Swift 6/SwiftUI, Python 3, Go, JVM/Kotlin JNI, and Node TypeScript ([scripts/verify_all.sh](scripts/verify_all.sh))
- [apps/pulse/](apps/pulse/) — **5-Runtime Proof of Fire**: one shared Blood core (`apps/pulse/core`) compiled to native arm64 `.dylib` + `101 KB` zero-import `wasm32` `.wasm`, powering a **Node.js WASM server**, **Browser WASM Web app**, **Swift 6 / SwiftUI client**, **Kotlin / Compose + JNI client**, and **Rust native worker** ([apps/pulse/run_proof_of_fire.sh](apps/pulse/run_proof_of_fire.sh))

## Target Matrix

| Target | Generator | Key 2027 Features |
|---|---|---|
| **Swift / SwiftUI** (Tier 1) | [gen_swift.blood](pkg/plasma/gen_swift.blood) | Direct C ABI (`module.modulemap`), Swift 6 `Sendable` & typed `throws(E)`, `@Observable @MainActor` stores, `AsyncStream<T>`, `Package.swift` |
| **Kotlin / Android / Compose / KMP** (Tier 1) | [gen_kotlin.blood](pkg/plasma/gen_kotlin.blood) | Immutable `data class` & `sealed` errors, `AutoCloseable`, Compose `Store`, zero-JNA generated JNI C bridge (`*_jni.c`), KMP `expect` scaffolding, `build.gradle.kts` |
| **TypeScript / JS (WASM)** (Tier 1) | [gen_ts.blood](pkg/plasma/gen_ts.blood) | Zero-transpile erasable `.ts` + zero-bundler browser `.mjs`, `wasm32` linear memory (`blood_alloc`/`blood_free`), `Symbol.dispose`, `.wit` |
| **Python** | [gen_python.blood](pkg/plasma/gen_python.blood) | Zero-dependency `ctypes`, PEP 484 types, `@dataclass(frozen=True, slots=True)`, zero-copy `_C_*` POD structs, `with` context managers |
| **Rust** | [gen_rust.blood](pkg/plasma/gen_rust.blood) | `#[repr(C)]` PODs, zero-copy `&[T]`, `Result<T, E>`, RAII `Drop`, `Send + Sync` |
| **C (C11/C23)** | [gen_c.blood](pkg/plasma/gen_c.blood) | Clean `.h` ABI header + Clang `module.modulemap` |
| **C++ (C++20/23)** | [gen_cpp.blood](pkg/plasma/gen_cpp.blood) | Header-only wrapper, `std::span`, `std::string_view`, move-only RAII handles |
| **C# (.NET 9+)** | [gen_csharp.blood](pkg/plasma/gen_csharp.blood) | NativeAOT source-generated `[LibraryImport]`, `readonly record struct`, `ReadOnlySpan<T>`, `stackalloc`, `IDisposable` |
| **Go** | [gen_go.blood](pkg/plasma/gen_go.blood) | Thin `cgo`, `(T, error)` idioms, `io.Closer`, zero-copy slice pointers |

## Quickstart

```sh
export PATH="$HOME/.blood/bin:$PATH"

# 1. Check and test the entire Pure Blood workspace
blood check && blood test

# 2. Build the self-hosted Pure Blood `plasma` CLI
blood build plasma.cli.main -o target/plasma

# 3. Build Ledger native dylib & run the 8-language live verification suite
blood build ledger --emit cdylib -o target/libledger_plasma.dylib
sh scripts/verify_all.sh

# 4. Build Pulse native dylib + wasm32 & run the 5-runtime Proof of Fire
blood build pulse_core --emit cdylib -o target/libpulse_plasma.dylib
blood build pulse_core --target wasm32-unknown-unknown --emit cdylib -o target/pulse_plasma.wasm
sh apps/pulse/run_proof_of_fire.sh

# 5. One-command native ecosystem packaging (`plasma pack`)
./target/plasma pack apple examples/ledger --out dist/apple --zip
./target/plasma pack web examples/ledger --out dist/web
./target/plasma pack android examples/ledger --out dist/android
./target/plasma pack kmp examples/ledger --out dist/kmp
./target/plasma pack python examples/ledger --out dist/python
./target/plasma pack rust examples/ledger --out dist/rust
./target/plasma pack go examples/ledger --out dist/go          # or add --purego for CGO_ENABLED=0
./target/plasma pack csharp examples/ledger --out dist/csharp
./target/plasma pack cpp examples/ledger --out dist/cpp
sh scripts/verify_pack.sh
```

## Benchmarks

<!-- PLASMA_BENCHMARKS_START -->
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
<!-- PLASMA_BENCHMARKS_END -->

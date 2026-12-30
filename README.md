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
- [pkg/plasma/](pkg/plasma/) — Self-hosted Pure Blood compiler & CLI (`inspect`, `generate`, `check-abi`), IR (`@derive(std.Json)`), Blood parser, WIT emitter, Blood scaffolding generator, and all 9 target backends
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
```

## Benchmarks

<!-- PLASMA_BENCHMARKS_START -->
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
<!-- PLASMA_BENCHMARKS_END -->

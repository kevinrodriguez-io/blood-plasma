<p align="center">
  <img src="docs/assets/banner.svg" alt="Blood Plasma — Write your core once in Blood. Ship native SDKs to 9 languages and WebAssembly." width="100%" />
</p>

<p align="center">
  <a href="https://github.com/kevinrodriguez-io/blood-plasma/actions/workflows/ci.yml"><img src="https://github.com/kevinrodriguez-io/blood-plasma/actions/workflows/ci.yml/badge.svg" alt="CI" /></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-blue" alt="License: Apache-2.0" /></a>
  <img src="https://img.shields.io/badge/blood-0.0.26-dc2626" alt="Blood 0.0.26" />
  <img src="https://img.shields.io/badge/wasm32-47.9%20KiB%20gzip--9-22c55e" alt="WASM32 47.9 KiB gzip-9" />
  <img src="https://img.shields.io/badge/targets-9%20%2B%20WIT-0ea5e9" alt="9 Targets + WIT" />
  <a href="docs/index.md"><img src="https://img.shields.io/badge/docs-guide%20%26%20spec-8b5cf6" alt="Documentation" /></a>
</p>

<p align="center">
  <strong><a href="#quickstart">Quickstart</a></strong> ·
  <strong><a href="#one-contract-native-everywhere">Showcase</a></strong> ·
  <strong><a href="#targets">Targets</a></strong> ·
  <strong><a href="#benchmarks">Benchmarks</a></strong> ·
  <strong><a href="docs/index.md">Docs</a></strong> ·
  <strong><a href="CONTRIBUTING.md">Contributing</a></strong> ·
  <strong><a href="AGENTS.md">Agents</a></strong>
</p>

A self-hosted Pure Blood multi-language FFI bindings generator and native ecosystem packager for [Blood](https://github.com/anomalyco/blood). Built around a BoltFFI-inspired **3-tier zero-copy ABI**, with a **zero-`std.Unsafe` runtime** (`pkg/plasma_rt`), first-class **Swift 6 / SwiftUI**, **Kotlin / Android / Compose / KMP**, and **WebAssembly**, and CI-diffable IR + WIT contracts.

---

## One Contract, Native Everywhere

Annotate your Blood types and functions with native `@derive(plasma_rt.*)` traits. No `.udl` files and no comment macros—typos, private fields, and borrowing fields fail `blood check` immediately, and doc comments + refinement predicates (`where self > 0 && self <= 65535`) propagate to every target language.

```blood
@repr(C) @derive(Copy, Eq, Show, plasma_rt.Data)
pub struct Candle { pub ts: i64, pub open: f64, pub close: f64 }

@derive(Copy, Eq, Show, plasma_rt.Error)
pub enum LedgerError { InsufficientFunds { available: i64, requested: i64 }, InvalidAmount }

@derive(plasma_rt.Object) @plasma_rt.Object(observable: true)
pub struct Ledger { priv owner: str, priv balance_cents: i64, priv notes: Vec<str> }

@derive(plasma_rt.Export)
pub fn sum_candles(candles: [Candle]) -> f64 { /* zero-copy slice */ }

@derive(plasma_rt.Export)
pub fn Ledger.withdraw(mut l: Ledger, amount: i64, memo: str) -> i64 fails { LedgerError } { /* ... */ }
```

Then call the generated bindings idiomatically from any host runtime (excerpts from [examples/ledger/](examples/ledger/README.md)):

<details open>
<summary><strong>Swift 6 / SwiftUI</strong> — typed <code>throws(LedgerError)</code>, zero-copy <code>[Candle]</code>, <code>@Observable</code> stores</summary>

```swift
try LedgerPlasma.verifyABI()
let total = sumCandles(candles: [Candle(ts: 1, open: 10.0, close: 12.5)])
let ledger = try Ledger(owner: "Alice", initialCents: 1000)
let balance = try ledger.deposit(amount: 500, memo: "payroll")
```
</details>

<details>
<summary><strong>Kotlin / Android / Compose / KMP</strong> — sealed exceptions, <code>AutoCloseable</code>, JNI + Panama FFM</summary>

```kotlin
val total = sumCandles(listOf(Candle(ts = 1, open = 10.0, close = 12.5)))
Ledger.create("Alice", 1000).use { ledger ->
    val balance = ledger.deposit(amount = 500, memo = "payroll")
}
```
</details>

<details>
<summary><strong>TypeScript / WebAssembly</strong> — zero-transpile erasable <code>.ts</code>, browser <code>.mjs</code>, zero imports unless Service</summary>

```ts
const mod = await LedgerModule.load(wasmBytes, { auditSink });
const total = mod.sumCandles([{ ts: 1n, open: 10.0, close: 12.5 }]);
const acct = mod.createLedger("Grace", 1000n);
const balance = acct.deposit(500n, "payroll");
```
</details>

<details>
<summary><strong>Python 3.11+</strong> — CPython <code>abi3</code> wheel (or zero-dep <code>ctypes</code>), <code>.pyi</code> stubs, <code>with</code> handles</summary>

```python
with lib.create_ledger("Dave", 1000) as acct:
    total = lib.sum_candles([Candle(ts=1, open=10.0, close=12.5)])
    balance = acct.deposit(500, "payroll")
```
</details>

<details>
<summary><strong>Rust</strong> — <code>#[repr(C)]</code> + <code>offset_of!</code> asserts, <code>Result&lt;T, E&gt;</code>, <code>Drop</code>, <code>Send + Sync</code></summary>

```rust
ledger_plasma::verify_abi()?;
let mut acct = ledger_plasma::Ledger::new("Alice", 1000)?;
let balance = acct.deposit(500, "payroll")?;
```
</details>

See the full 5-runtime showcase in **[Pulse (`apps/pulse/`)](apps/pulse/README.md)**: one Blood core driving a Node.js WASM server, browser WASM client, Swift 6 / SwiftUI view, Kotlin / Compose view model, and Rust native worker.

![Pulse 5-runtime architecture overview](docs/assets/pulse-overview.svg)

---

## Why Blood Plasma

| Challenge in Existing FFI Tools | Blood Plasma Approach |
|---|---|
| Separate `.udl` files drift from source; proc-macros hide contracts in binary blobs | **Blood source is truth** via `@derive(plasma_rt.*)`, emitting CI-diffable `.plasma.ir.json` and standard **WIT** (`.wit`) |
| Everything serializes through a byte buffer + global handle mutex | **3-Tier ABI**: Tier 0 register scalars · Tier 1 zero-copy `@repr(C)` POD & `std.SoA` slices · Tier 2 compact little-endian `PWF v1` + 4 KiB inline scratch / `std.hot` spill |
| `unsafe` pointer glue scattered through exported runtime crates | **Zero `std.Unsafe`** in `pkg/plasma_rt/` and all data/object/async/stream glue (emitted only inside generated `layer S.Foreign` blocks where `extern service` dispatch requires it) |
| Weak typed errors and host callbacks across FFI | Maps `fails { E }` to Swift 6 `throws(E)`, Kotlin `sealed` exceptions, Rust `Result<T, E>`, Go `(T, error)`, and `needs { Service }` to `@repr(C)` vtables / WASM imports |
| Hand-rolled mobile UI stores and packaging scripts | Generates **SwiftUI `@Observable @MainActor`** & **Compose** stores plus XCFramework, npm/WASM, AAR, KMP, `abi3` wheel, Cargo, Go, NuGet, and CMake via `plasma pack` |

![Blood Plasma self-hosted pipeline and 3-tier ABI](docs/assets/architecture.svg)

> `pkg/plasma_rt` is **not** a daemon, VM, or separate `.so`/`.dll`—it compiles statically into your Pure Blood artifact with zero external dependencies.

---

## Quickstart

Requires **Blood `0.0.26`** (pinned in CI; see [ci_install_blood.sh](scripts/ci_install_blood.sh)). For `wasm32`, install matched LLVM `clang` + `lld` (`wasm-ld`)—details in [Installation](docs/getting-started/installation.md).

### Use Blood Plasma in your own Blood package

1. Add `plasma_rt` and export glob patterns in `package.blood`:
   ```blood
   Package {
       name: "my_core"
       version: "0.1.0"
       deps: [ Dep { name: "plasma_rt" } ]
       ffi: Ffi { symbols: ["my_core_*", "plasma_*", "@indirect"] }
   }
   ```
2. Annotate structs, errors, objects, and functions with `@derive(plasma_rt.*)` and run `blood check`.
3. Generate bindings + Blood glue and package native artifacts:
   ```sh
   plasma generate src/lib.blood --out bindings --targets all --wit --blood-out src/my_core_plasma_ffi.blood
   plasma pack apple . --out dist/apple --zip
   plasma pack web . --out dist/web
   ```
Follow the step-by-step **[First Library Tutorial](docs/getting-started/first-library.md)** for a complete Swift + Web walkthrough.

### Explore and verify this repository

```sh
export PATH="$HOME/.blood/bin:$PATH"

# 1. Fetch, typecheck, lint, test, and build the self-hosted CLI
blood pkg fetch && blood check && blood lint && blood test
blood build plasma.cli.main -o target/plasma

# 2. Inspect a contract and run the ABI compatibility checker
./target/plasma inspect examples/ledger/ledger.blood
./target/plasma check-abi examples/ledger/bindings/ledger.plasma.ir.json examples/ledger/bindings/ledger.plasma.ir.json

# 3. Build Ledger (native + wasm32) and run the 8-language integration suite
blood build ledger --emit cdylib -o target/libledger_plasma.dylib   # .so on Linux
bash scripts/build_wasm.sh ledger target/ledger_plasma.wasm
sh scripts/verify_all.sh

# 4. Run Pulse (5 runtimes, 1 Blood core) or package all platforms
blood build pulse_core --emit cdylib -o target/libpulse_plasma.dylib
bash scripts/build_wasm.sh pulse_core target/pulse_plasma.wasm
sh apps/pulse/run_proof_of_fire.sh
sh scripts/verify_pack.sh
```

---

## Targets

All 9 primary targets and WIT are lowered from one canonical `Contract` IR. Click any target for setup, idioms, and caveats:

| Target | Backends & Highlights | Guide |
|---|---|---|
| **Swift / SwiftUI** *(Tier 1)* | Direct C ABI, Swift 6 `Sendable` & typed `throws(E)`, `@Observable @MainActor` stores, `AsyncStream<T>`, XCFramework | [swift.md](docs/targets/swift.md) |
| **Kotlin / Android / KMP** *(Tier 1)* | Sealed errors, `AutoCloseable`, Compose `Store`, zero-JNA JNI C bridge, JDK 22+ **Panama FFM**, KMP scaffolding | [kotlin.md](docs/targets/kotlin.md) |
| **TypeScript / JS (WASM)** *(Tier 1)* | Erasable `.ts`, `.d.ts`, browser `.mjs`, `Symbol.dispose`, `.wit`, optional WASI Preview 2 component (`--component`) | [web-wasm.md](docs/targets/web-wasm.md) |
| **Python 3.11+** | CPython **`abi3`** wheel (default in `pack`) + zero-dep `ctypes`, PEP 484 stubs (`mypy`-checked), `memoryview` | [python.md](docs/targets/python.md) |
| **Rust** | `#[repr(C)]` + `offset_of!`, `&[T]`, `Result<T, E>`, `Future`/streams, `Drop`, `Send + Sync`, Cargo + `build.rs` | [rust.md](docs/targets/rust.md) |
| **C / C++** | C11/C23 `.h` with `_Static_assert` + Clang modulemap; header-only C++20/23 `std::span` + RAII + CMake | [c-cpp.md](docs/targets/c-cpp.md) |
| **C# (.NET 9+)** | Source-generated `[LibraryImport]`, `readonly record struct`, `ReadOnlySpan<T>`, `stackalloc`, NuGet `.nupkg` | [csharp.md](docs/targets/csharp.md) |
| **Go** | Thin `cgo` + optional cgo-free **`purego`** (`CGO_ENABLED=0`), `(T, error)`, `io.Closer`, zero-copy slice pointers | [go.md](docs/targets/go.md) |

---

## Benchmarks

![Blood Plasma cross-language FFI latency chart](benches/chart.svg)

<!-- PLASMA_BENCHMARKS_START -->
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
<!-- PLASMA_BENCHMARKS_END -->

See **[benches/RESULTS.md](benches/RESULTS.md)** for full **Darwin `arm64` + Linux `x86_64`** medians, `p95` latencies, and CI regression gates.

---

## Documentation

| Section | Start Here |
|---|---|
| **Getting Started** | [Installation](docs/getting-started/installation.md) · [First Library Tutorial](docs/getting-started/first-library.md) |
| **Guides** | [Objects & UI Stores](docs/guides/objects-and-ui-stores.md) · [Errors & Callbacks](docs/guides/errors-and-callbacks.md) · [Async & Streams](docs/guides/async-and-streams.md) · [Packaging](docs/guides/packaging-and-distribution.md) · [Dual Staticlibs](docs/guides/dual-staticlib.md) · [CI ABI Checks](docs/guides/ci-abi-checks.md) |
| **Reference** | [CLI](docs/reference/cli.md) · [`plasma.toml`](docs/reference/plasma-toml.md) · [Annotations](docs/reference/annotations.md) · [Type Mapping](docs/reference/type-mapping.md) · [Status Codes](docs/reference/status-codes.md) · [Glossary](docs/reference/glossary.md) |
| **Internals & RFCs** | [Architecture](docs/internals/architecture.md) · [PWF v1 Wire Format](docs/internals/pwf-v1.md) · [Handles & Concurrency](docs/internals/handles-and-concurrency.md) · [WASM32 Toolchain](docs/internals/wasm32-toolchain.md) · [RFC 0001](docs/rfcs/0001-upstream-blood-meta-export.md) |
| **Examples** | [Ledger](examples/ledger/README.md) · [Rich FFI](examples/rich_ffi/README.md) · [Pulse 5-Runtime Showcase](apps/pulse/README.md) |
| **Project** | [Contributing](CONTRIBUTING.md) · [Changelog](CHANGELOG.md) · [AI Agent Guide (`AGENTS.md`)](AGENTS.md) · [License](LICENSE) |

---

## License

Licensed under the **[Apache License, Version 2.0](LICENSE)**.

# Blood Plasma (`blood-plasma`)

A **self-hosted Pure Blood** multi-language FFI bindings generator and native ecosystem packager for the [Blood](https://github.com/anomalyco/blood) ecosystem. It uses a BoltFFI-inspired **3-tier zero-copy ABI**, fixes UniFFI's drift and serialization bottlenecks, emits **zero `std.Unsafe`** in Blood FFI glue, and ships **Swift 6 / SwiftUI**, **Kotlin / Android / Compose / KMP**, and **WebAssembly** as first-class targets.

**Jump to:** [For Humans](#for-humans) · [Quickstart](#quickstart) · [CLI Reference](#cli-reference) · [For Agents](#for-agents) · [Benchmarks](#benchmarks) · [Glossary](#glossary)

---

## Why Blood Plasma

| UniFFI Limitation | Blood Plasma Design |
|---|---|
| Separate `.udl` files drift from source; proc-macros hide contracts in opaque binary blobs | **Blood source is truth** via native `@derive(plasma_rt.*)` traits, emitting human-readable, CI-diffable `.plasma.ir.json` + standard **WIT** (`.wit`) |
| Serializes everything through `RustBuffer` + global handle-map mutex contention | **3-Tier ABI**: Tier 0 register scalars, Tier 1 zero-copy `@repr(C)` POD structs & `[T]` / `std.SoA` slices, Tier 2 compact little-endian `PWF v1` wire format + 4 KiB inline scratch / `std.hot` spill dual path |
| Requires `unsafe` pointer glue in exported crates | **Zero `std.Unsafe`** in `pkg/plasma_rt/` and generated Blood FFI scaffolding — cross-thread handles, spill buffers, async jobs, and streams use Blood's built-in `std.hot` + `std.sync` |
| Weak cross-FFI error & callback ergonomics | Maps Blood's **`fails { E }`** to Swift 6 typed `throws(E)`, Kotlin `sealed` exceptions, Rust `Result<T, E>`, Go `(T, error)`, and **`needs { Service }`** to native `@repr(C)` vtables / `wasm32` host imports |
| Manual mobile UI & packaging boilerplate | Generates **SwiftUI `@Observable @MainActor` stores**, **Kotlin Compose reactive stores**, and ready-to-ship XCFramework, npm/WASM, AAR, KMP, Python `abi3` wheel, Cargo, Go, NuGet, and CMake packages via `plasma pack` |

## How It Works

```mermaid
flowchart LR
    Src["Blood Source\n(@derive(plasma_rt.*))"] --> CLI["plasma CLI\n(Pure Blood)"]
    CLI --> IR[".plasma.ir.json\n(+ check-abi diff)"]
    CLI --> WIT["WIT (.wit)"]
    CLI --> Glue["*_plasma_ffi.blood\n(zero std.Unsafe)"]
    CLI --> Bind["9 Target Bindings\n(+ Panama, abi3, purego, KMP)"]
    Glue --> Native["Native cdylib / staticlib\n(+ --rt-prefix isolation)"]
    Glue --> Wasm["wasm32-unknown-unknown\n(zero-import unless Service)"]
    Native --> Pack["plasma pack\n(XCFramework, AAR, whl, nupkg, ...)"]
    Wasm --> Pack
```

No `.udl` files and no comment hacks — Blood Plasma uses Blood's native `std.meta` `@deriver(...)` traits so typos, invalid options, and forbidden `priv`/borrowing fields fail `blood check` immediately:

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

@derive(plasma_rt.Service)
pub service AuditSink {
    fn fee_override(amount_cents: i64) -> i64
    fn on_tx(owner: str, delta_cents: i64) -> str fails { PulseError }
}

@derive(plasma_rt.Object)
@plasma_rt.Object(observable: true)
pub struct PulseBoard { /* ... */ }

@derive(plasma_rt.Export)
pub fn summarize_samples(samples: [MetricSample]) -> f64 { /* ... */ }

@derive(plasma_rt.Async)
pub fn fetch_quote_async(symbol: str, delay_ms: u64) -> str needs { std.tasks.Tasks } fails { PulseError, std.tasks.Cancelled } { /* ... */ }

@derive(plasma_rt.Stream)
pub fn stream_ticks(symbol: str, count: u32, interval_ms: u64, sink: plasma_rt.StreamSink<MetricSample>) needs { std.tasks.Tasks } { /* ... */ }
```

> **Note on runtime:** `pkg/plasma_rt` is **not** a separate daemon, VM, or dynamically loaded `.so`/`.dll`. It is statically compiled Pure Blood with zero external dependencies (the benchmark `wasm32` artifact is `128.8 KiB` raw / `47.9 KiB` gzip-9 with zero imports).

---

## For Humans

### Quickstart

Requires Blood (`0.0.26` pinned in CI; see [scripts/ci_install_blood.sh](scripts/ci_install_blood.sh)). For `wasm32` builds, install matched LLVM `clang` + `lld` (`wasm-ld`) — [scripts/build_wasm.sh](scripts/build_wasm.sh) auto-discovers Homebrew LLVM on macOS and `clang-18`/`wasm-ld-18` on Linux without changing your default native compiler.

```sh
export PATH="$HOME/.blood/bin:$PATH"

# 1. Fetch deps, check, lint, and test the entire Pure Blood workspace
blood pkg fetch && blood check && blood lint && blood test

# 2. Build the self-hosted Pure Blood `plasma` CLI
blood build plasma.cli.main -o target/plasma

# 3. Inspect a Blood contract or check for breaking ABI changes
./target/plasma inspect examples/ledger/ledger.blood
./target/plasma check-abi old.plasma.ir.json new.plasma.ir.json

# 4. Build Ledger native dylib & run the 8-language live integration suite
blood build ledger --emit cdylib -o target/libledger_plasma.dylib   # .so on Linux
sh scripts/verify_all.sh

# 5. Build Pulse native dylib + wasm32 & run the 5-runtime Proof of Fire
blood build pulse_core --emit cdylib -o target/libpulse_plasma.dylib
bash scripts/build_wasm.sh pulse_core target/pulse_plasma.wasm
sh apps/pulse/run_proof_of_fire.sh

# 6. One-command native ecosystem packaging (`plasma pack`)
./target/plasma pack apple examples/ledger --out dist/apple --zip
./target/plasma pack web examples/ledger --out dist/web
./target/plasma pack android examples/ledger --out dist/android
./target/plasma pack kmp examples/ledger --out dist/kmp
./target/plasma pack python examples/ledger --out dist/python      # abi3 wheel (or --ctypes)
./target/plasma pack rust examples/ledger --out dist/rust
./target/plasma pack go examples/ledger --out dist/go              # or add --purego for CGO_ENABLED=0
./target/plasma pack csharp examples/ledger --out dist/csharp
./target/plasma pack cpp examples/ledger --out dist/cpp
sh scripts/verify_pack.sh
```

### Target Matrix

All 9 primary targets are generated from a single finalized `Contract` IR (`pkg/plasma/ir.blood` → `pkg/plasma/lower.blood`):

| Target | Generator(s) | Key Features |
|---|---|---|
| **Swift / SwiftUI** (Tier 1) | [gen_swift.blood](pkg/plasma/gen_swift.blood) | Direct C ABI (`module.modulemap`), Swift 6 `Sendable` & typed `throws(E)`, `@Observable @MainActor` stores, `AsyncStream<T>`, XCFramework `Package.swift` |
| **Kotlin / Android / Compose / KMP** (Tier 1) | [gen_kotlin.blood](pkg/plasma/gen_kotlin.blood), [gen_panama.blood](pkg/plasma/gen_panama.blood) | Immutable `data class` & `sealed` errors, `AutoCloseable`, Compose `Store`, zero-JNA generated JNI C bridge (`*_jni.c`), optional JDK 22+ **Panama FFM** zero-C-glue JVM backend, KMP `commonMain`/`androidMain`/`jvmMain`/`iosMain` scaffolding |
| **TypeScript / JS (WASM)** (Tier 1) | [gen_ts.blood](pkg/plasma/gen_ts.blood), [wit.blood](pkg/plasma/wit.blood) | Zero-transpile erasable `.ts`, `.d.ts`, zero-bundler browser `.mjs`, `wasm32` linear memory (`blood_alloc`/`blood_free`), `Symbol.dispose`, `.wit`, optional WASI Preview 2 component (`--component`) |
| **Python** | [gen_python.blood](pkg/plasma/gen_python.blood), [gen_python_abi3.blood](pkg/plasma/gen_python_abi3.blood) | Zero-dependency `ctypes` + CPython **`abi3`** C-extension (`--backend abi3`, default in `plasma pack`), PEP 484 / `.pyi` stubs (mypy-checked in CI), `@dataclass(frozen=True, slots=True)`, zero-copy `_C_*` / `memoryview`, `with` context managers |
| **Rust** | [gen_rust.blood](pkg/plasma/gen_rust.blood) | `#[repr(C)]` PODs + `offset_of!` asserts, zero-copy `&[T]`, `Result<T, E>`, `Future` / streams, RAII `Drop`, `Send + Sync`, Cargo crate + `build.rs` |
| **C (C11/C23)** | [gen_c.blood](pkg/plasma/gen_c.blood) | Clean `.h` ABI header with `_Static_assert` layout proofs + Clang `module.modulemap` |
| **C++ (C++20/23)** | [gen_cpp.blood](pkg/plasma/gen_cpp.blood) | Header-only wrapper, `std::span`, `std::string_view`, move-only RAII handles, CMake `find_package` config |
| **C# (.NET 9+)** | [gen_csharp.blood](pkg/plasma/gen_csharp.blood) | Source-generated `[LibraryImport]`, `readonly record struct`, `ReadOnlySpan<T>`, `stackalloc`, `IDisposable`, NuGet `.nupkg` (tested on .NET 10 in CI) |
| **Go** | [gen_go.blood](pkg/plasma/gen_go.blood), [gen_go_purego.blood](pkg/plasma/gen_go_purego.blood) | Thin `cgo` + optional cgo-free **`purego`** (`CGO_ENABLED=0`), `(T, error)` idioms, `io.Closer`, zero-copy slice pointers |

### CLI Reference

Built from [pkg/plasma/main.blood](pkg/plasma/main.blood). Exit codes: `0` success (or compatible `check-abi`), `1` parse/config/pack/I/O error or breaking `check-abi` diff, `2` invalid or missing CLI arguments.

```text
plasma inspect <source.blood | pkg-dir>
plasma generate <source.blood | pkg-dir> --out <dir>
                [--targets all|blood,c,cpp,rust,swift,kotlin,ts,python,csharp,go]
                [--wit | --no-wit] [--blood-out <file.blood>] [--rt-prefix <name>]
plasma pack <apple|web|android|kmp|python|rust|go|csharp|cpp|all> [<source.blood | pkg-dir>] [options]
plasma check-abi <old.plasma.ir.json> <new.plasma.ir.json>
```

Packaging configuration merges in order: **defaults → `package.blood` → `plasma.toml` → CLI flags** ([pack_config.blood](pkg/plasma/pack_config.blood)).

Key `plasma pack` flags:
- Common: `--out <dir>`, `--config <plasma.toml>`, `--package <name>`, `--release` / `--dev`, `--opt <0|1|2|3|s|z>`, `--strip`, `--dry-run`, `--skip-build`, `--blood <path>`
- Apple: `--slices <csv>`, `--rt-prefix <name>`, `--sign <identity>`, `--zip`, `--remote-url <url>`
- Web: `--wasm-opt` / `--no-wasm-opt`, `--wasm-ld <path>`, `--component`, `--npm-name <name>`
- Android / KMP: `--abis <csv>`, `--ndk <path>`, `--java-home <path>`, `--coroutines-jar <path>`, `--panama` / `--no-panama`, `--jvm-host`
- Python: `--backend <abi3|ctypes>` (or `--abi3` / `--ctypes`), `--no-wheel`
- Go / Rust / C++ / C#: `--purego`, `--go-module <path>`, `--link <dylib|shared|static>`, `--rid <rid>`, `--no-nupkg`

### Repository Map

Blood workspace root: [workspace.blood](workspace.blood) (7 member packages):

| Path | Blood Package | Purpose |
|---|---|---|
| [pkg/plasma_rt/](pkg/plasma_rt/) | `plasma_rt` | Zero-`std.Unsafe` Pure Blood FFI runtime: `WireWriter`, zero-copy `WireCursor`, `Data`/`Error` codecs, dual-path `finish_out`/`drain_spill`, `std.hot` object handles + 8-stripe parallel reads, `AsyncHandle` + `PlasmaCancel`, `StreamSink` + `NotifyHub` (`@Observable`), `AbiHasher`, and `@deriver` traits |
| [pkg/plasma/](pkg/plasma/) | `plasma` (`plasma.cli.main`) | Self-hosted CLI, lexer/parser, IR (`@derive(std.Json)`), lowering pass, docgen, WIT emitter, Blood scaffolding generator (`gen_blood.blood`), all 9+ target generators, `plasma.toml` config parser, and native packagers (`pack.blood`) |
| [examples/ledger/](examples/ledger/) | `ledger` | Showcase library exercising Tier 0/1/2, `fails`, `needs { AuditSink }`, observable `Ledger`, async + cancellation, push streams, and trap propagation across 8 languages |
| [examples/rich_ffi/](examples/rich_ffi/) | `rich_ffi` | Advanced type coverage: refinement types (`Port`, `Ratio`), `@repr(u32)` enums, `std.Uuid`, `std.url.Url`, `std.time.*`, `Set<T>`, tuples, recursive `Box<Expr>`, multi-error rows, `OwnedSlice<T>`, and `std.SoA` zero-copy views |
| [apps/pulse/](apps/pulse/) | `pulse_core` (`apps/pulse/core`) | **5-Runtime Proof of Fire**: one Blood core powering a Node.js WASM server, browser WASM web app, Swift 6 / SwiftUI client, Kotlin / Compose + JNI client, and Rust native worker |
| [fixtures/conformance/](fixtures/conformance/) | `conformance` | Canonical conformance contract (numeric extremes, `@align(16)`, nested structs, tagged enums, services, objects, async, streams) + 10M-iteration native fuzzer (`conformance.fuzz10m.main`) |
| [benches/core/](benches/core/) | `plasma_bench` | Cross-language & native `blood bench` benchmark core (`add_cents`, AoS, `std.SoA`, `SoaCandleBook`, small string, snapshot, 64 KiB spill) |
| [tests/conformance/](tests/conformance/) | — | Universal 9-language conformance matrix (`run_conformance.sh`), `test_check_abi.sh`, Playwright browser runner, and checked-in generated bindings |
| [scripts/](scripts/) | — | `build_wasm.sh`, `blood_wasm_ld.sh`, `check_bindings_drift.sh`, `verify_all.sh`, `verify_issue4.sh`, `verify_issue6.sh`, `verify_pack.sh`, CI installers |
| [docs/rfcs/](docs/rfcs/) | — | [RFC 0001](docs/rfcs/0001-upstream-blood-meta-export.md) — upstream `anomalyco/blood` `std.meta` `@export` and `blood meta --json` proposal |

### Verification & CI Suites

Mirrors [.github/workflows/ci.yml](.github/workflows/ci.yml) (runs on both `macos-15` and `ubuntu-24.04`):

| Suite | Command | What it proves |
|---|---|---|
| Core, lint & unit tests | `blood check && blood lint && blood test` | Typechecks, lints, and runs all Blood unit & `pkg/verify` tests |
| Wire & `@export` fuzzing | `blood test pkg/plasma_rt/fuzz_tests.blood -k "fuzz:" --fuzz 5000`<br>`blood test fixtures/conformance/conformance_tests.blood -k "fuzz:" --seeds 1:1000`<br>`blood run --release conformance.fuzz10m.main` | Adversarial PWF v1 decoder fuzzing + 10M-iteration release fuzz gate |
| Binding drift check | `bash scripts/check_bindings_drift.sh` | Verifies zero git diff across all 5 checked-in binding trees & `*_plasma_ffi.blood` files |
| Ledger (8 languages) | `sh scripts/verify_all.sh` | Live end-to-end tests in C11, C++23, Rust, Swift 6, Python 3, Go (`-race`), JVM/Kotlin JNI (`-Xcheck:jni`), and Node TS |
| Pulse (5 runtimes) | `sh apps/pulse/run_proof_of_fire.sh` | Node WASM server + Browser client + Swift 6 + Kotlin/JNI + Rust worker on one Blood core |
| Rich FFI (issue #6) | `sh scripts/verify_issue6.sh` | Requires `rich_ffi` cdylib + `rich_plasma.wasm`; validates refined types, std types, `Box`, multi-errors, `OwnedSlice`, `SoA`, rustdoc, and `wasm-tools component wit` |
| Stress, ASan/TSan & dual-staticlib (issue #4) | `sh scripts/verify_issue4.sh` | 16-thread `PulseBoard` stress under C++ ASan/TSan, Rust, Swift 6, Go `-race`, JNI `-Xcheck:jni`, plus dual-staticlib Swift linking via `--rt-prefix ledger_rt` & `pulse_rt` |
| Universal conformance | `bash tests/conformance/run_conformance.sh --strict` | `test_check_abi.sh` + all 9 languages + `tsc --strict` + `wasmtime` ABI verification + headless Chromium Playwright |
| Packaging | `sh scripts/verify_pack.sh` | End-to-end `plasma pack` checks (plus CI `auditwheel` on Linux and `mypy` on generated Python) |
| Benchmarks & gates | `bash benches/run_benchmarks.sh --check-regression --check-invariants --baseline benches/baselines/ci-macos-15.json --max-ratio 2.5 --strict` | Enforces latency regression caps, invariants, and WASM size gates (`ci-ubuntu-24.04.json` on Linux) |

---

## For Agents

Structured reference for AI coding agents working in this repository.

### Source of Truth & Generated Files

**Never hand-edit generated files.** Edit the generator (`pkg/plasma/*.blood`) or contract source (`*.blood`), rebuild `target/plasma`, regenerate, and verify zero drift with `bash scripts/check_bindings_drift.sh`.

| Contract Source (edit) | Generated Blood Glue (regenerate) | Generated Bindings Dir (regenerate) |
|---|---|---|
| `fixtures/conformance/conformance.blood` | `fixtures/conformance/conformance_plasma_ffi.blood` | `tests/conformance/bindings/` |
| `benches/core/bench_core.blood` | `benches/core/plasma_bench_plasma_ffi.blood` | `benches/bindings/` |
| `examples/ledger/ledger.blood` | `examples/ledger/ledger_plasma_ffi.blood` | `examples/ledger/bindings/` |
| `apps/pulse/core/pulse.blood` | `apps/pulse/core/pulse_plasma_ffi.blood` | `apps/pulse/bindings/` |
| `examples/rich_ffi/rich.blood` | `examples/rich_ffi/rich_plasma_ffi.blood` | `examples/rich_ffi/bindings/` |

### Change Playbook

| Task | Edit | Regenerate | Minimum Verification |
|---|---|---|---|
| Modify a target backend (e.g., Swift/TS/Python) | `pkg/plasma/gen_<lang>.blood` | Rebuild `target/plasma`, run `scripts/check_bindings_drift.sh` commands | `blood test`, relevant runner(s), `mypy` (Python) or `tsc --strict` (TS) |
| Modify ABI lowering, IR, or wire format | `pkg/plasma/ir.blood`, `lower.blood`, `gen_blood.blood`, `pkg/plasma_rt/{wire,codec,buf}.blood` | Regenerate **all 5** trees above | `blood check && blood lint && blood test`, `run_conformance.sh`, `verify_all.sh` |
| Modify object handles, async, or streams | `pkg/plasma_rt/{lib,handles,async_rt,stream}.blood` | Regenerate if generated call shape changed | `blood test`, `verify_issue4.sh` (ASan/TSan + `-race` + `-Xcheck:jni`) |
| Modify CLI or packagers | `pkg/plasma/{main,pack,pack_config,gen_pack_manifests}.blood` | — | `blood test pkg/plasma/pack_tests.blood`, `sh scripts/verify_pack.sh` |
| Modify a showcase/fixture contract | `<pkg>/<name>.blood` | Regenerate that package via `target/plasma generate ... --blood-out ...` | `blood check && blood test`, `check_bindings_drift.sh`, matching `verify_*` script |
| Update benchmark results | Run `bash benches/run_benchmarks.sh` | Updates `benches/results.json`, `benches/RESULTS.md`, and `PLASMA_BENCHMARKS` block in `README.md` | Keep `<!-- PLASMA_BENCHMARKS_START/END -->` intact |

### Hard Invariants & Footguns

1. **Always build WASM32 via `bash scripts/build_wasm.sh <pkg> <out.wasm>`.** It pairs matched LLVM `clang` + `scripts/blood_wasm_ld.sh` (`--allow-undefined` for `env.plasma_cb_*` imports) and catches LLVM bitcode version skew without polluting native `BLOOD_CC`. Do not rely on raw `blood build --target wasm32-unknown-unknown`.
2. **Zero `std.Unsafe` in `pkg/plasma_rt/` and generated Blood FFI scaffolding.** (Generated `layer S.Foreign` blocks use `provide { std.Unsafe }` strictly where required by `extern service` dispatch.)
3. **Zero binding drift.** CI runs `bash scripts/check_bindings_drift.sh`, which runs `git diff --exit-code` and `git status --porcelain` on all 5 generated trees and `*_plasma_ffi.blood` files.
4. **Preserve `<!-- PLASMA_BENCHMARKS_START -->` and `<!-- PLASMA_BENCHMARKS_END -->` in `README.md`.** `benches/report.py` patches between those markers.
5. **Dual-staticlib linking requires `--rt-prefix <ident>`.** Linking two Blood staticlibs into one binary collides on `blood_*` runtime symbols unless both `plasma generate --rt-prefix <pfx>` and `blood build --emit staticlib --rt-prefix <pfx>` use matching ASCII C identifiers (`[A-Za-z_][A-Za-z0-9_]*`).
6. **Runtime embedding hooks stay target-scoped:** native headers declare `<rt_prefix>_thread_enter`, `<rt_prefix>_thread_leave`, `<rt_prefix>_last_trap_code`, `<rt_prefix>_last_trap_msg`, `<rt_prefix>_cdylib_last_trap`; WASM32 uses `blood_alloc`, `blood_free`, `__blood_last_trap_ptr`, `blood_last_trap_code`.
7. **Status codes (`pkg/plasma_rt/lib.blood`):** `0` `STATUS_OK`, `1` `STATUS_BAD_INPUT`, `2` `STATUS_BAD_HANDLE`, `3` `STATUS_ALLOC_FAILED`, `4` `STATUS_REENTRANT`, `5` `STATUS_CALLBACK_FAILED`, `6` `STATUS_CANCELLED`, `7` `STATUS_PENDING`, `8` `STATUS_POISONED`. Stream poll codes: `0` `EMPTY`, `1` `ITEM`, `2` `CLOSED`, `3` `ERROR`.
8. **Upstream compiler boundary:** `plasma` currently parses `.blood` source itself and emits sibling `*_plasma_ffi.blood` glue because Blood `0.0.26` does not yet support `@export` on `std.meta.Item.Fn` or `blood meta --json`. Do not try to delete the parser or glue file without those upstream changes — see [RFC 0001](docs/rfcs/0001-upstream-blood-meta-export.md).
9. **Fast inner loop before full suites:**
   ```sh
   blood check && blood test && blood build plasma.cli.main -o target/plasma
   ./target/plasma generate <file.blood> --out target/gen_check --targets all --wit
   ```
   Use `--skip-build` / `--dry-run` on `plasma pack` when cross-toolchains (Xcode, Android NDK, `wasm-opt`, `kotlinc`) are unavailable locally.

### Machine-Readable Inspection & ABI Gates

- `./target/plasma inspect <path>` prints resolved module/namespace, `abi_hash`, aliases, refined types, struct layouts & tier tags, enums, errors, services, functions, and objects.
- `<dir>/<pfx>.plasma.ir.json` is canonical JSON (`@derive(std.Json)` on `Contract` in [pkg/plasma/ir.blood](pkg/plasma/ir.blood)).
- `./target/plasma check-abi <old.plasma.ir.json> <new.plasma.ir.json>` emits `[<kind>] <symbol>: <detail>` lines and exits `0` when compatible/additive or `1` on breaking changes.
- Note: [tests/conformance/run_conformance.sh](tests/conformance/run_conformance.sh) pins exact expected `abi_hash` constants for `wasmtime` checks (`conformance`, `pulse`); intentional ABI changes require regenerating bindings and updating those expected hashes.

---

## Benchmarks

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
- **Reproduce locally**: `bash benches/run_benchmarks.sh` (JSON in `benches/results.json`, full report in `benches/RESULTS.md`, native in-process Blood baseline via `blood bench benches/core/bench_native.blood`).
<!-- PLASMA_BENCHMARKS_END -->

---

## Roadmap & Upstream RFCs

- [RFC 0001: Upstream Blood Compiler Metadata & `@export` Support for `std.meta`](docs/rfcs/0001-upstream-blood-meta-export.md) — proposes `@export` attributes on `std.meta.Item.Fn` + package-level export hooks and `blood meta --json --target <triple>` so FFI generators can drop external `.blood` parsing and generated `*_plasma_ffi.blood` files.

---

## Glossary

| Term | Definition |
|---|---|
| **PWF v1 (Plasma Wire Format)** | Compact little-endian binary serialization format used for Tier 2 FFI calls (`WIRE_VERSION = 1`). Encodes primitives in little-endian, lengths/enum tags as `u32`, booleans/option tags/`Ok`-`Err` tags as `u8`, strings/bytes as `u32` length + raw UTF-8/bytes, durations/timestamps/instants as 64-bit nanoseconds, and UUIDs as 16 big-endian bytes, with a max nesting depth of 64 (`MAX_WIRE_DEPTH`). |
| **3-Tier ABI** | Blood Plasma's `PassMode` classification picking the cheapest safe transport per function: **Tier 0 (`Direct`)** passes scalars, `bool`, unit enums, and `u64` object handles in CPU registers; **Tier 1 (`Blittable`)** passes `@repr(C)` POD structs and contiguous `[T]` / `T.SoA.View` slices zero-copy via `(ptr, len)`; **Tier 2 (`Wire`)** uses PWF v1 for variable-size types, rich enums, `OwnedSlice<T>`/`T.SoA` returns, and any `fails { E }` signature. Each function takes the highest tier among its parameters, return type, and error row. |
| **4 KiB inline scratch / spill dual path** | Tier 2 return buffer strategy. Payloads ≤ 4,096 bytes copy straight into a caller-provided scratch buffer in one FFI call (`out_handle == 0`). Larger payloads stay in a `std.hot` handle (`out_handle != 0`) and are fetched into an exact-sized buffer via `<pfx>_buf_drain` (or released via `<pfx>_buf_free`). |
| **`@repr(C)` / POD** | C-compatible struct layout with no hidden tags or heap pointers (**Plain Old Data**), eligible for zero-copy Tier 1 transfer and verified against C/Rust/Swift/Go layout assertions. |
| **`std.SoA` (Structure of Arrays)** | Blood's columnar storage layout (`@derive(std.SoA)`). Stores each field in its own contiguous array rather than interleaving whole structs (**AoS** / Array of Structures), so loops over a subset of fields only touch those columns. |
| **`std.hot`** | Blood's built-in handle-box table used to hold linear and cross-thread values (objects, spill buffers, async handles, streams, watchers, `OwnedSlice`, `SoA`) behind opaque `u64` handles without `std.Unsafe`. |
| **`@deriver` / `@derive(plasma_rt.*)`** | Blood's compile-time `std.meta` derive hooks (`Data`, `Error`, `Object`, `Observable`, `Service`, `Export`, `Async`, `Stream`). Validates FFI contracts and generates wire codecs and layout proofs during `blood check`. |
| **`fails { E }` / `needs { Service }`** | Blood effect rows: `fails { E }` declares typed errors (mapped to Swift `throws(E)`, Kotlin `sealed` exceptions, Rust `Result<T, E>`, etc.); `needs { Service }` declares host callbacks/capabilities (invoked via `@repr(C)` vtables natively or host imports on `wasm32`). |
| **`abi_hash` (`AbiHasher`)** | 64-bit FNV-1a fingerprint of the contract checked at runtime via `<pfx>_abi_hash`. Returns `0` if any `@repr(C)` struct, `@repr(u32)` enum, or service vtable layout differs from LLVM's compiled layout. |
| **`--rt-prefix` / dual-staticlib** | Symbol-prefixing flag for Blood's embedding runtime hooks (`blood_*` → `<pfx>_*`) so multiple Blood static libraries can link into one native binary without symbol collisions. |
| **`STATUS_*` codes** | Standard `u32` return status codes for Tier 2, async, and callback calls: `0` OK, `1` bad input, `2` bad handle, `3` alloc failed, `4` re-entrant, `5` callback failed, `6` cancelled, `7` pending, `8` poisoned (post-trap object handle). |
| **`.plasma.ir.json`** | Human-readable, CI-diffable JSON intermediate representation extracted from Blood source before generating target bindings. |
| **WIT (`.wit`) / Component Model** | **WebAssembly Interface Types** — standard interface definition format for the WebAssembly Component Model, emitted alongside TS/JS bindings (optional `.component.wasm` assembly via `plasma pack web --component`). |
| **`.udl`** | Separate interface-definition file format used by UniFFI, which can drift from source. Plasma replaces it with Blood source annotations. |
| **KMP** | **Kotlin Multiplatform** — shared `expect`/`actual` bindings targeting Android (JNI), desktop JVM (JNI / Panama FFM), and iOS (`cinterop`). |
| **JNI / Panama FFM** | JVM native-call mechanisms: generated zero-JNA C bridges (`*_jni.c`) for Android/JVM, and JDK 22+ Foreign Function & Memory API (`Panama`) for zero-C-glue desktop JVM. |
| **`abi3` / `purego`** | Optional alternate backends: CPython's version-stable Limited API (`abi3`) and cgo-free Go bindings (`CGO_ENABLED=0` via `purego`). |
| **Timing units (`ns` / `µs` / `ms`)** | Nanoseconds (`ns`), microseconds (`1 µs = 1,000 ns`), and milliseconds (`1 ms = 1,000 µs = 1,000,000 ns`). Benchmarks store timings in raw `ns` and auto-scale display units (`ns` → `µs` → `ms`). |

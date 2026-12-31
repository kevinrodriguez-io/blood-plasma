# Contributing to Blood Plasma

Thanks for contributing! This guide covers local setup, repository layout, verification suites, and PR standards.

For AI coding assistants, see [AGENTS.md](AGENTS.md).

## Prerequisites

- **Blood `0.0.26`** (pinned in [.github/workflows/ci.yml](.github/workflows/ci.yml); install helper: [scripts/ci_install_blood.sh](scripts/ci_install_blood.sh)).
- **Matched LLVM `clang` + `wasm-ld`** for `wasm32-unknown-unknown` builds ([docs/getting-started/installation.md](docs/getting-started/installation.md)).
- Target toolchains only for the languages you touch (Swift 6, OpenJDK 22 + Kotlin 2.1.0, .NET 9/10, Go 1.23+, Rust 1.97+, Python 3.11+, Node.js 24, `wasmtime`, `binaryen`, Playwright).

## Repository Layout

Blood workspace root: [workspace.blood](workspace.blood) (7 member packages).

| Path | Package | Purpose |
|---|---|---|
| [pkg/plasma_rt/](pkg/plasma_rt/) | `plasma_rt` | Zero-`std.Unsafe` Pure Blood FFI runtime (`WireWriter`, `WireCursor`, codecs, `finish_out`/`drain_spill`, `std.hot` object handles, async, streams, `NotifyHub`, `AbiHasher`, `@deriver` traits) |
| [pkg/plasma/](pkg/plasma/) | `plasma` | Self-hosted CLI (`plasma.cli.main`), lexer/parser, IR, lowering, docgen, WIT emitter, Blood scaffolding, 9+ target generators, `plasma.toml` parser, packagers |
| [examples/ledger/](examples/ledger/) | `ledger` | Core 8-language showcase (Tier 0/1/2, errors, services, observable objects, async, streams, traps) |
| [examples/rich_ffi/](examples/rich_ffi/) | `rich_ffi` | Advanced types (refinements, `@repr(u32)` enums, std types, `Box`, multi-errors, `OwnedSlice`, `std.SoA`) |
| [apps/pulse/](apps/pulse/) | `pulse_core` | 5-runtime Proof of Fire (Node WASM, Browser WASM, SwiftUI, Kotlin/Compose, Rust) |
| [fixtures/conformance/](fixtures/conformance/) | `conformance` | Canonical conformance contract + 10M-iteration release fuzzer (`conformance.fuzz10m.main`) |
| [benches/core/](benches/core/) | `plasma_bench` | Cross-language & native `blood bench` benchmark core |
| [tests/conformance/](tests/conformance/) | — | Universal 9-language conformance matrix, `check-abi` tests, Playwright browser runner |
| [scripts/](scripts/) | — | Build, drift-check, doc-check, verification, and CI installer scripts |
| [docs/](docs/index.md) | — | User guides, target guides, reference specs, internals, and RFCs |

## Verification Suites

Mirrors [.github/workflows/ci.yml](.github/workflows/ci.yml) (`macos-15` and `ubuntu-24.04`):

| Suite | Command | What It Proves |
|---|---|---|
| Core, lint & unit tests | `blood check && blood lint && blood test` | Typechecks, lints, and runs all Blood unit & `pkg/verify` tests |
| Wire & `@export` fuzzing | `blood test pkg/plasma_rt/fuzz_tests.blood -k "fuzz:" --fuzz 5000`<br>`blood test fixtures/conformance/conformance_tests.blood -k "fuzz:" --seeds 1:1000`<br>`blood run --release conformance.fuzz10m.main` | Adversarial PWF v1 decoder fuzzing + 10M-iteration release fuzz gate |
| Binding drift check | `bash scripts/check_bindings_drift.sh` | Zero diff across all 5 checked-in binding trees & `*_plasma_ffi.blood` files |
| Documentation & CLI drift | `python3 scripts/check_docs.py` | CLI flags, `plasma.toml` keys, status constants, `mkdocs.yml` nav, links, and chart XML match source |
| Ledger (8 languages) | `sh scripts/verify_all.sh` | Live end-to-end tests in C11, C++23, Rust, Swift 6, Python 3, Go (`-race`), JVM/Kotlin JNI (`-Xcheck:jni`), Node TS/WASM |
| Pulse (5 runtimes) | `sh apps/pulse/run_proof_of_fire.sh` | Node WASM server + Browser WASM + Swift 6 + Kotlin/JNI + Rust worker on one Blood core |
| Rich types & WIT validation | `sh scripts/verify_issue6.sh` | Refinements, std types, `Box`, multi-errors, `OwnedSlice`, `std.SoA`, rustdoc doctests, `wasm-tools component wit` |
| Concurrency, sanitizers & dual staticlib | `sh scripts/verify_issue4.sh` | 16-thread `PulseBoard` stress under C++ ASan/TSan, Rust, Swift 6, Go `-race`, JNI `-Xcheck:jni`, plus dual-staticlib `--rt-prefix` linking |
| Universal 9-language conformance | `bash tests/conformance/run_conformance.sh --strict` | `test_check_abi.sh`, all 9 languages, `tsc --strict`, `wasmtime` ABI checks, Playwright Chromium |
| Ecosystem packaging | `sh scripts/verify_pack.sh` | End-to-end `plasma pack` across Apple, Web, Android/Panama, KMP, Python `abi3` (plus `auditwheel` on Linux & `mypy`), Rust, Go (`cgo` + `purego`), C# NuGet, C++ CMake |
| Benchmarks & gates | `bash benches/run_benchmarks.sh --check-regression --check-invariants --baseline benches/baselines/ci-macos-15.json --max-ratio 2.5 --strict` | Latency caps, architectural invariants, WASM size gates (`ci-ubuntu-24.04.json` on Linux) |

## Pull Request Checklist

1. **Never edit generated bindings directly.** Regenerate via `target/plasma` and verify zero drift with `bash scripts/check_bindings_drift.sh`.
2. **Keep `pkg/plasma_rt` free of `std.Unsafe`.** Only generated `extern service` foreign dispatch blocks may use `provide { std.Unsafe }`.
3. **Update docs alongside code.** When adding a CLI flag, `plasma.toml` option, annotation, or status code, update the corresponding doc in `docs/reference/` and run `python3 scripts/check_docs.py`.
4. **Update benchmarks cleanly.** If changing hot paths, run `bash benches/run_benchmarks.sh --update-readme` to refresh `benches/results.json`, `benches/RESULTS.md`, `benches/chart.svg`, and the `README.md` marker block.
5. **Run the narrowest matching verification suite** and note any skipped cross-toolchain checks in your PR description.

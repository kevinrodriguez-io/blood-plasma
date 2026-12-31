# Changelog

All notable changes to Blood Plasma are documented here. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Changed
- Updated pinned Blood toolchain from `0.0.26` to `0.0.28` (`package.lock` `verify` dependency, CI SHA-256 pins, and documentation).
- Guarded generated TypeScript/Browser ESM WASM32 bindings against Blood `0.0.27+` instance retirement on trap so `finally` cleanup does not mask `PlasmaTrapError` and subsequent calls fail closed until reloaded.
- Moved test-only `parse_blood_source` and `parse_blood_sources` helpers from `pkg/plasma/parse.blood` to `pkg/plasma/parser_tests.blood` for Blood `0.0.27+` `unwired_export` lint compliance.

### Fixed
- Fixed directory-symlink replacement in `scripts/ci_install_blood.sh` (`ln -sf` -> `ln -sfn`) when upgrading an existing `~/.blood/default` toolchain.

## [0.1.0] — 2026-12-31

### Added
- Self-hosted Pure Blood `plasma` CLI (`inspect`, `generate`, `pack`, `check-abi`) and zero-`std.Unsafe` `plasma_rt` runtime targeting Blood `0.0.26`.
- BoltFFI-inspired 3-tier ABI (Tier 0 register scalars, Tier 1 `@repr(C)` POD / `[T]` / `std.SoA`, Tier 2 `PWF v1` wire format with 4 KiB inline scratch / `std.hot` spill dual path).
- `@derive(plasma_rt.*)` traits (`Data`, `Error`, `Object`, `Observable`, `Service`, `Export`, `Async`, `Stream`) with compile-time layout and codec generation.
- Code generators for Swift 6 / SwiftUI, Kotlin / Android / Compose / KMP (JNI + Panama FFM), TypeScript / JS / WASM32 + WIT, Python (`ctypes` + `abi3`), Rust, C11/C23, C++20/23, C# (.NET 9+), and Go (`cgo` + `purego`).
- Shared doc-comment emitter and refinement-predicate translator across all targets + WIT (`pkg/plasma/docgen.blood`).
- Native packagers (`plasma pack`) with `package.blood` + `plasma.toml` + CLI config merging and `--rt-prefix` dual-staticlib isolation.
- Showcases (`examples/ledger`, `examples/rich_ffi`, `apps/pulse`), 9-language conformance matrix, 10M-iteration release fuzzer, headless Chromium `plasma pack web` smoke test (`scripts/verify_pack_web_browser.mjs`), and CI benchmark gates.
- Apache-2.0 `LICENSE`, `SECURITY.md`, `CODE_OF_CONDUCT.md`, and GitHub issue templates.

### Changed
- Reduced `blood lint` advice diagnostics from 61 to 31 (0 warnings) and propagated `IoKind` errors on CLI stdout writes and pre-output stale archive cleanup.
- Replaced `ReaderTracker.done` channel with inline `std.sync.Semaphore` + `SeqCst` fencing (shrinking `plasma_bench_plasma.wasm` to `122.2 KiB` raw / `45.1 KiB` gzip-9 on macOS CI and `124.0 KiB` raw / `45.9 KiB` gzip-9 on Linux CI).
- Upgraded `benches/report.py` with `--from-json`, `--extra-baseline`, `--chart-out`, `p95` tables, cross-CPU ratio flags, and a light/dark SVG chart (`benches/chart.svg`).

### Fixed
- Kept loaded Blood shared libraries mapped for process lifetime in Go `purego` (`open_unix.go` / `open_windows.go`) and JDK 22+ Panama FFM (`Arena.global()`) to prevent `dlclose` use-after-unmap crashes during runtime TLS/`atexit` and detached `std.tasks` teardown.
- Aligned Playwright skip probes in `scripts/verify_pack.sh` and `tests/conformance/run_conformance.sh` to verify `chromium.executablePath()` exists.

### Documentation
- Reorganized documentation into a Diátaxis-aligned `docs/` tree (Getting Started, Guides, Reference, Targets, Internals, RFCs) with `mkdocs.yml` navigation.
- Added root `AGENTS.md` (with `CLAUDE.md` symlink), `CONTRIBUTING.md`, per-example README cards, and `scripts/check_docs.py` drift checker.
- Rewrote `README.md` around a cross-language caller showcase, separated consumer/contributor quickstarts, and exact `std.Unsafe` scoping.
- Synced `usage_text()` in `pkg/plasma/main.blood` with all implemented `generate` and `pack` CLI flags.
- Refreshed `benches/results.json`, `benches/RESULTS.md`, `benches/chart.svg`, `README.md`, `docs/targets/web-wasm.md`, `docs/assets/banner.svg`, and `docs/assets/architecture.svg` from green CI run `53033686923`.

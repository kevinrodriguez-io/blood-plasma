# Changelog

All notable changes to Blood Plasma are documented here. Format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Documentation
- Reorganized documentation into a Diátaxis-aligned `docs/` tree (Getting Started, Guides, Reference, Targets, Internals, RFCs) with `mkdocs.yml` navigation.
- Added root `AGENTS.md` (with `CLAUDE.md` symlink), `CONTRIBUTING.md`, per-example README cards, and `scripts/check_docs.py` drift checker.
- Rewrote `README.md` around a cross-language caller showcase, separated consumer/contributor quickstarts, and exact `std.Unsafe` scoping.
- Upgraded `benches/report.py` with `--from-json`, `--extra-baseline`, `--chart-out`, `p95` tables, and a light/dark SVG chart (`benches/chart.svg`).
- Synced `usage_text()` in `pkg/plasma/main.blood` with all implemented `generate` and `pack` CLI flags.

## [0.1.0] — Initial Self-Hosted Release

### Added
- Self-hosted Pure Blood `plasma` CLI (`inspect`, `generate`, `pack`, `check-abi`) and zero-`std.Unsafe` `plasma_rt` runtime targeting Blood `0.0.26`.
- BoltFFI-inspired 3-tier ABI (Tier 0 register scalars, Tier 1 `@repr(C)` POD / `[T]` / `std.SoA`, Tier 2 `PWF v1` wire format with 4 KiB inline scratch / `std.hot` spill dual path).
- `@derive(plasma_rt.*)` traits (`Data`, `Error`, `Object`, `Observable`, `Service`, `Export`, `Async`, `Stream`) with compile-time layout and codec generation.
- Code generators for Swift 6 / SwiftUI, Kotlin / Android / Compose / KMP (JNI + Panama FFM), TypeScript / JS / WASM32 + WIT, Python (`ctypes` + `abi3`), Rust, C11/C23, C++20/23, C# (.NET 9+), and Go (`cgo` + `purego`).
- Shared doc-comment emitter and refinement-predicate translator across all targets + WIT (`pkg/plasma/docgen.blood`).
- Native packagers (`plasma pack`) with `package.blood` + `plasma.toml` + CLI config merging and `--rt-prefix` dual-staticlib isolation.
- Showcases (`examples/ledger`, `examples/rich_ffi`, `apps/pulse`), 9-language conformance matrix, 10M-iteration release fuzzer, and CI benchmark gates.

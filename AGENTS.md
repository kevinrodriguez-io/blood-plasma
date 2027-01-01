# AGENTS.md

Instructions for AI coding agents working in `blood-plasma`. Keep changes minimal, regenerate derived artifacts, and verify with the exact commands below.

## Commands

```sh
# Fast inner loop
blood pkg fetch && blood check && blood lint && blood test
blood build plasma.cli.main -o target/plasma
./target/plasma generate <file.blood> --out target/gen_check --targets all --wit

# Zero-drift & docs checks
bash scripts/check_bindings_drift.sh
python3 scripts/check_docs.py

# WASM32 builds (NEVER invoke raw `blood build --target wasm32-unknown-unknown`)
bash scripts/build_wasm.sh <pkg> <out.wasm> [--release]

# Fuzzing
blood test pkg/plasma_rt/fuzz_tests.blood -k "fuzz:" --fuzz 5000
blood test fixtures/conformance/conformance_tests.blood -k "fuzz:" --seeds 1:1000
blood run --release conformance.fuzz10m.main

# End-to-end suites
sh scripts/verify_all.sh                 # requires ledger cdylib + ledger_plasma.wasm
sh apps/pulse/run_proof_of_fire.sh       # requires pulse_core cdylib + pulse_plasma.wasm
sh scripts/verify_issue4.sh              # 16-thread stress, ASan/TSan, dual-staticlib
sh scripts/verify_issue6.sh              # rich_ffi types, rustdoc, wasm-tools WIT
bash tests/conformance/run_conformance.sh --strict
sh scripts/verify_pack.sh                # use --dry-run / --skip-build if cross-SDKs absent
```

## Source of Truth vs. Generated Files

**Never hand-edit generated files.** Edit `pkg/plasma/*.blood` or the contract source below, rebuild `target/plasma`, regenerate, and run `bash scripts/check_bindings_drift.sh`.

| Contract Source (edit) | Generated Blood Glue (regenerate) | Generated Bindings Dir (regenerate) |
|---|---|---|
| `fixtures/conformance/conformance.blood` | `fixtures/conformance/conformance_plasma_ffi.blood` | `tests/conformance/bindings/` |
| `benches/core/bench_core.blood` | `benches/core/plasma_bench_plasma_ffi.blood` | `benches/bindings/` |
| `examples/ledger/ledger.blood` | `examples/ledger/ledger_plasma_ffi.blood` | `examples/ledger/bindings/` |
| `apps/pulse/core/pulse.blood` | `apps/pulse/core/pulse_plasma_ffi.blood` | `apps/pulse/bindings/` |
| `examples/rich_ffi/rich.blood` | `examples/rich_ffi/rich_plasma_ffi.blood` | `examples/rich_ffi/bindings/` |

## Change Playbook

| Change | Edit | Regenerate | Verify |
|---|---|---|---|
| Target backend | `pkg/plasma/gen_<lang>.blood` | Rebuild `target/plasma`; regenerate via `scripts/check_bindings_drift.sh` commands | `blood test`, target runner(s), `mypy` (Python) or `tsc --strict` (TS) |
| IR, lowering, wire format | `pkg/plasma/{ir,lower,gen_blood}.blood`, `pkg/plasma_rt/{wire,codec,buf}.blood` | All 5 generated trees | `blood check && blood lint && blood test`, `run_conformance.sh`, `verify_all.sh` |
| Handles, async, streams | `pkg/plasma_rt/{lib,handles,async_rt,stream}.blood` | If generated call shape changed | `blood test`, `verify_issue4.sh` |
| CLI flags / `plasma.toml` / packagers | `pkg/plasma/{main,pack,pack_config,gen_pack_manifests}.blood` | Sync `usage_text()`, `docs/reference/cli.md`, `docs/reference/plasma-toml.md` | `blood test pkg/plasma/pack_tests.blood`, `verify_pack.sh`, `python3 scripts/check_docs.py` |
| Benchmarks | `benches/run_benchmarks.sh`, `benches/report.py` | `benches/results.json`, `benches/RESULTS.md`, `benches/chart.svg`, `README.md` marker block | Keep `<!-- PLASMA_BENCHMARKS_START/END -->` intact |

## Hard Boundaries (Never Violate)

- **Never** bypass `scripts/build_wasm.sh` for `wasm32` builds; it pairs matched LLVM `clang` + `scripts/blood_wasm_ld.sh` (`--allow-undefined` for `env.plasma_cb_*` imports) without polluting native `BLOOD_CC`.
- **Never** introduce `std.Unsafe` into `pkg/plasma_rt/` or generated data/object/async/stream glue. Only generated `layer S.Foreign` blocks use `provide { std.Unsafe }` for `extern service` dispatch.
- **Never** leave binding drift or doc drift (`scripts/check_bindings_drift.sh` and `scripts/check_docs.py` must both pass).
- **Never** delete `<!-- PLASMA_BENCHMARKS_START -->` / `<!-- PLASMA_BENCHMARKS_END -->` in `README.md`.
- **Never** drop `--rt-prefix <ident>` isolation when linking multiple Blood staticlibs (must match `[A-Za-z_][A-Za-z0-9_]*` on both `plasma generate` and `blood build --emit staticlib`).
- **Never** delete `plasma`'s Pure Blood parser or `*_plasma_ffi.blood` emission while targeting Blood `0.0.28`—see [RFC 0001](docs/rfcs/0001-upstream-blood-meta-export.md).
- **Always** keep runtime hooks target-scoped: native uses `<rt_prefix>_thread_enter`, `<rt_prefix>_thread_leave`, `<rt_prefix>_last_trap_code`, `<rt_prefix>_last_trap_msg`, `<rt_prefix>_cdylib_last_trap`; WASM32 uses `blood_alloc`, `blood_free`, `__blood_last_trap_ptr`, `blood_last_trap_code`.
- **Always** update pinned `abi_hash` constants in `tests/conformance/run_conformance.sh` (`wasmtime` checks) when making intentional ABI changes.
- **Always** keep `STATUS_*` (`0`..`8`), `STREAM_POLL_*` (`0`..`3`), and `MAX_WIRE_DEPTH = 64` synced with [docs/reference/status-codes.md](docs/reference/status-codes.md) and [docs/internals/pwf-v1.md](docs/internals/pwf-v1.md).

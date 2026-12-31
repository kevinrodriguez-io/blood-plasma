# CI ABI Checks & Zero-Drift Gates

Every run of `plasma generate` emits `<pfx>.plasma.ir.json`—a canonical JSON snapshot of your contract (`IR_SCHEMA_VERSION = 1`), including `abi_hash`, record layouts, enum tags, errors, services, functions, and objects.

## 1. Detect Breaking ABI Changes (`check-abi`)

Compare the baseline IR JSON from your default branch against the newly generated IR JSON:

```sh
./target/plasma check-abi baseline/ledger.plasma.ir.json bindings/ledger.plasma.ir.json
```

Each change prints `[<kind>] <symbol>: <detail>`. Exit codes:
- `0` — identical or backward-compatible/additive change
- `1` — breaking ABI change detected (or file/JSON error)
- `2` — invalid or missing CLI arguments

See [`tests/conformance/test_check_abi.sh`](../../tests/conformance/test_check_abi.sh) for covered breaking vs. compatible scenarios.

## 2. Enforce Zero Binding Drift

Commit generated bindings alongside contract sources and run a regeneration diff in CI (matching [`scripts/check_bindings_drift.sh`](../../scripts/check_bindings_drift.sh)):

```sh
plasma generate src/lib.blood --out bindings --targets all --wit --blood-out src/lib_plasma_ffi.blood
git diff --exit-code -- bindings src/lib_plasma_ffi.blood
test -z "$(git status --porcelain -- bindings src/lib_plasma_ffi.blood)"
```

## 3. Runtime `abi_hash` Fingerprinting

At load time, generated bindings expose `verifyABI()` / `verify_abi()` / `VerifyAbi()`, comparing the compiled library's `<pfx>_abi_hash()` (64-bit FNV-1a) against the constant baked into the bindings, plus static size/alignment assertions for every `@repr(C)` struct and service vtable. If LLVM's compiled layout disagrees with the contract, `<pfx>_abi_hash()` returns `0`.

## 4. Recommended GitHub Actions Steps

```yaml
- run: blood check && blood lint && blood test
- run: blood build plasma.cli.main -o target/plasma
- run: bash scripts/check_bindings_drift.sh
- run: python3 scripts/check_docs.py
```

In this repo, remember that [`tests/conformance/run_conformance.sh`](../../tests/conformance/run_conformance.sh) pins exact expected `abi_hash` constants for `wasmtime` checks—update those constants when making intentional ABI changes.

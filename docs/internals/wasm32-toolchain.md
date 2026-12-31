# WASM32 Toolchain Quirks

Always build WebAssembly targets with [`scripts/build_wasm.sh`](../../scripts/build_wasm.sh):

```sh
bash scripts/build_wasm.sh <package> <output.wasm> [--release]
```

**Do not** run raw `blood build --target wasm32-unknown-unknown`.

## Why Two Wrapper Scripts Exist

1. **LLVM bitcode version skew ([`scripts/build_wasm.sh`](../../scripts/build_wasm.sh) + [`scripts/blood_wasm_ld.sh`](../../scripts/blood_wasm_ld.sh)):**
   LLVM bitcode requires `LLD major >= Clang major`. On macOS, Apple Clang differs from Homebrew `wasm-ld`; on Linux, default `clang` and `wasm-ld` versions can drift. `build_wasm.sh` sets `BLOOD_CC` **only for the WASM invocation**:
   - macOS: `/opt/homebrew/opt/llvm/bin/clang` + `/opt/homebrew/opt/lld/bin/wasm-ld`
   - Linux: `/usr/bin/clang-18` + `/usr/bin/wasm-ld-18`
   - Fallback: `rustup`'s bundled `rust-lld -flavor wasm`
   `blood_wasm_ld.sh` parses both `--version` headers and fails immediately if `LLD major < Clang major`.
2. **`--allow-undefined` for `env.plasma_cb_*` imports:**
   A single Blood package targets both native cdylibs (C-ABI `@indirect` vtables) and `wasm32` cdylibs (`env.plasma_cb_*` host imports). `blood_wasm_ld.sh` passes `--allow-undefined` to `wasm-ld` without polluting native link flags. Pure contracts without `needs { Service }` still emit zero external imports.
3. **Environment overrides:**
   Set `BLOOD_WASM_CC` or `BLOOD_REAL_WASM_LD` if your LLVM toolchain lives in a non-standard prefix.

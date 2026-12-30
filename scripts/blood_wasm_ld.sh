#!/usr/bin/env bash
# Wrapper around wasm-ld that enables `--allow-undefined` so a single Blood package
# can target both native cdylibs (C-ABI @indirect vtables) and wasm32 cdylibs
# (env.plasma_cb_* WASM host imports) without polluting native link flags.
# Also checks LLVM major version compatibility against BLOOD_CC to catch
# LLVM producer/reader bitcode skew (e.g., Clang 18 vs LLD 17) immediately.
set -euo pipefail

WASM_LD=""
IS_RUST_LLD=0

if [ -n "${BLOOD_REAL_WASM_LD:-}" ]; then
    WASM_LD="$BLOOD_REAL_WASM_LD"
elif [ -x "/opt/homebrew/opt/lld/bin/wasm-ld" ]; then
    WASM_LD="/opt/homebrew/opt/lld/bin/wasm-ld"
elif [ -x "/usr/bin/wasm-ld-18" ]; then
    WASM_LD="/usr/bin/wasm-ld-18"
elif command -v wasm-ld-18 >/dev/null 2>&1; then
    WASM_LD="$(command -v wasm-ld-18)"
elif command -v wasm-ld >/dev/null 2>&1; then
    WASM_LD="$(command -v wasm-ld)"
else
    # Fall back to rustup's bundled rust-lld in wasm-ld flavor if installed
    RUST_LLD="$(find "${HOME}/.rustup/toolchains" -name 'rust-lld' -type f 2>/dev/null | head -n 1 || true)"
    if [ -n "$RUST_LLD" ]; then
        WASM_LD="$RUST_LLD"
        IS_RUST_LLD=1
    else
        echo "blood_wasm_ld.sh: could not find wasm-ld or rust-lld" >&2
        exit 1
    fi
fi

# Verify LLD major version >= C compiler major version (LLVM bitcode requires reader >= producer).
CC_BIN=""
if [ -n "${BLOOD_CC:-}" ] && [ -x "${BLOOD_CC}" ]; then
    CC_BIN="${BLOOD_CC}"
else
    CC_BIN="$(command -v clang 2>/dev/null || command -v cc 2>/dev/null || true)"
fi

if [ -n "${CC_BIN}" ]; then
    cc_ver="$("$CC_BIN" --version 2>/dev/null | head -n 1 || true)"
    if [ "$IS_RUST_LLD" -eq 1 ]; then
        ld_ver="$("$WASM_LD" -flavor wasm --version 2>/dev/null | head -n 1 || true)"
    else
        ld_ver="$("$WASM_LD" --version 2>/dev/null | head -n 1 || true)"
    fi
    cc_maj="$(printf '%s\n' "$cc_ver" | sed -nE 's/.*clang version ([0-9]+)\..*/\1/p')"
    ld_maj="$(printf '%s\n' "$ld_ver" | sed -nE 's/.*LLD ([0-9]+)\..*/\1/p')"
    if [ -n "$cc_maj" ] && [ -n "$ld_maj" ] && [ "$ld_maj" -lt "$cc_maj" ]; then
        echo "blood_wasm_ld.sh: LLVM version skew: C compiler ($CC_BIN) is LLVM $cc_maj, but linker ($WASM_LD) is LLD $ld_maj" >&2
        exit 1
    fi
fi

if [ "$IS_RUST_LLD" -eq 1 ]; then
    exec "$WASM_LD" -flavor wasm --allow-undefined "$@"
fi
exec "$WASM_LD" --allow-undefined "$@"

#!/bin/sh
# Wrapper around wasm-ld that enables `--allow-undefined` so a single Blood package
# can target both native cdylibs (C-ABI @indirect vtables) and wasm32 cdylibs
# (env.plasma_cb_* WASM host imports) without polluting native link flags.
set -eu

if [ -n "${BLOOD_REAL_WASM_LD:-}" ]; then
    WASM_LD="$BLOOD_REAL_WASM_LD"
elif command -v wasm-ld >/dev/null 2>&1; then
    WASM_LD="$(command -v wasm-ld)"
else
    # Fall back to rustup's bundled rust-lld in wasm-ld flavor if installed
    RUST_LLD="$(find "${HOME}/.rustup/toolchains" -name 'rust-lld' -type f 2>/dev/null | head -n 1 || true)"
    if [ -n "$RUST_LLD" ]; then
        exec "$RUST_LLD" -flavor wasm --allow-undefined "$@"
    fi
    echo "blood_wasm_ld.sh: could not find wasm-ld or rust-lld" >&2
    exit 1
fi

exec "$WASM_LD" --allow-undefined "$@"

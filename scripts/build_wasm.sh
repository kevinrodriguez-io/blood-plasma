#!/usr/bin/env bash
# Builds a Blood package to wasm32-unknown-unknown cdylib using matched LLVM Clang + wasm-ld
# without disturbing Apple Clang / system CC for native builds.
# Usage: scripts/build_wasm.sh <package> <output.wasm> [--release]
set -euo pipefail

ROOT="$(CDPATH='' cd -- "$(dirname -- "$0")/.." && pwd)"
PKG="${1:?usage: build_wasm.sh <package> <output.wasm> [--release]}"
OUT="${2:?usage: build_wasm.sh <package> <output.wasm> [--release]}"
shift 2

OS_NAME="$(uname -s)"
if [ -z "${BLOOD_CC:-}" ]; then
    if [ -n "${BLOOD_WASM_CC:-}" ]; then
        export BLOOD_CC="$BLOOD_WASM_CC"
    elif [ "$OS_NAME" = "Darwin" ] && [ -x "/opt/homebrew/opt/llvm/bin/clang" ]; then
        export BLOOD_CC="/opt/homebrew/opt/llvm/bin/clang"
    elif [ "$OS_NAME" = "Linux" ] && [ -x "/usr/bin/clang-18" ]; then
        export BLOOD_CC="/usr/bin/clang-18"
    fi
fi

if [ -z "${BLOOD_REAL_WASM_LD:-}" ]; then
    if [ "$OS_NAME" = "Darwin" ] && [ -x "/opt/homebrew/opt/lld/bin/wasm-ld" ]; then
        export BLOOD_REAL_WASM_LD="/opt/homebrew/opt/lld/bin/wasm-ld"
    elif [ "$OS_NAME" = "Linux" ] && [ -x "/usr/bin/wasm-ld-18" ]; then
        export BLOOD_REAL_WASM_LD="/usr/bin/wasm-ld-18"
    fi
fi

export BLOOD_WASM_LD="$ROOT/scripts/blood_wasm_ld.sh"
exec blood build "$PKG" "$@" --target wasm32-unknown-unknown --emit cdylib -o "$OUT"

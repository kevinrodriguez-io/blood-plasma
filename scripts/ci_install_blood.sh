#!/usr/bin/env bash
# Installs the pinned Blood toolchain with mandatory SHA-256 verification and temp cleanup.
set -euo pipefail

BLOOD_VERSION="${BLOOD_VERSION:?BLOOD_VERSION must be set}"
BLOOD_SHA256_DARWIN_ARM64="${BLOOD_SHA256_DARWIN_ARM64:?BLOOD_SHA256_DARWIN_ARM64 must be set}"
BLOOD_SHA256_LINUX_X86_64="${BLOOD_SHA256_LINUX_X86_64:?BLOOD_SHA256_LINUX_X86_64 must be set}"

OS_NAME="$(uname -s)"
if [ "$OS_NAME" = "Darwin" ]; then
    ASSET="blood-${BLOOD_VERSION}-macos-arm64.tar.gz"
    EXPECTED="${BLOOD_SHA256_DARWIN_ARM64}"
else
    ASSET="blood-${BLOOD_VERSION}-linux-x86_64.tar.gz"
    EXPECTED="${BLOOD_SHA256_LINUX_X86_64}"
fi

TMP_WORK="$(mktemp -d "${TMPDIR:-/tmp}/blood-install-XXXXXX")"
trap 'rm -rf "$TMP_WORK"' EXIT

mkdir -p "$HOME/.blood/toolchains/v${BLOOD_VERSION}" "$HOME/.blood/bin"
curl -fsSL "https://github.com/anomalyco/blood/releases/download/v${BLOOD_VERSION}/${ASSET}" -o "${TMP_WORK}/${ASSET}"

if command -v shasum >/dev/null 2>&1; then
    ACTUAL="$(shasum -a 256 "${TMP_WORK}/${ASSET}" | awk '{print $1}')"
else
    ACTUAL="$(sha256sum "${TMP_WORK}/${ASSET}" | awk '{print $1}')"
fi
if [ "${ACTUAL}" != "${EXPECTED}" ]; then
    echo "FAIL: SHA-256 mismatch for ${ASSET}: got ${ACTUAL}, expected ${EXPECTED}" >&2
    exit 1
fi

mkdir -p "${TMP_WORK}/extract"
tar -xzf "${TMP_WORK}/${ASSET}" -C "${TMP_WORK}/extract"
BLOOD_BIN="$(find "${TMP_WORK}/extract" -name blood -type f | head -n 1)"
test -n "${BLOOD_BIN}"
BLOOD_DIR="$(dirname "${BLOOD_BIN}")"
cp -R "${BLOOD_DIR}/." "$HOME/.blood/toolchains/v${BLOOD_VERSION}/"
ln -sf "$HOME/.blood/toolchains/v${BLOOD_VERSION}" "$HOME/.blood/default"
ln -sf "../default/blood" "$HOME/.blood/bin/blood"

if [ -n "${GITHUB_PATH:-}" ]; then
    echo "$HOME/.blood/bin" >> "$GITHUB_PATH"
fi
"$HOME/.blood/bin/blood" --version

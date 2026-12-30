#!/usr/bin/env bash
# Installs the pinned Kotlin compiler release with SHA-256 verification.
set -euo pipefail

KOTLIN_VERSION="${KOTLIN_VERSION:-2.1.0}"
KOTLIN_SHA256="${KOTLIN_SHA256:-b6698d5728ad8f9edcdd01617d638073191d8a03139cc538a391b4e3759ad297}"
INSTALL_ROOT="${KOTLIN_INSTALL_ROOT:-$HOME/.kotlin}"

TMP_KT="$(mktemp -d "${TMPDIR:-/tmp}/kotlin-install-XXXXXX")"
trap 'rm -rf "$TMP_KT"' EXIT

URL="https://github.com/JetBrains/kotlin/releases/download/v${KOTLIN_VERSION}/kotlin-compiler-${KOTLIN_VERSION}.zip"
echo "Downloading ${URL}..."
curl -fsSL "${URL}" -o "${TMP_KT}/kotlinc.zip"

if command -v shasum >/dev/null 2>&1; then
    ACTUAL="$(shasum -a 256 "${TMP_KT}/kotlinc.zip" | awk '{print $1}')"
else
    ACTUAL="$(sha256sum "${TMP_KT}/kotlinc.zip" | awk '{print $1}')"
fi

if [ "${ACTUAL}" != "${KOTLIN_SHA256}" ]; then
    echo "SHA-256 mismatch for kotlin-compiler-${KOTLIN_VERSION}.zip" >&2
    echo "  expected: ${KOTLIN_SHA256}" >&2
    echo "  actual:   ${ACTUAL}" >&2
    exit 1
fi

rm -rf "${INSTALL_ROOT}/kotlinc"
mkdir -p "${INSTALL_ROOT}"
unzip -q "${TMP_KT}/kotlinc.zip" -d "${INSTALL_ROOT}"
if [ -n "${GITHUB_PATH:-}" ]; then
    echo "${INSTALL_ROOT}/kotlinc/bin" >> "${GITHUB_PATH}"
fi
"${INSTALL_ROOT}/kotlinc/bin/kotlinc" -version

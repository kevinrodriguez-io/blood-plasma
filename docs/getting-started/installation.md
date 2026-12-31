# Installation

Blood Plasma targets **Blood `0.0.26`** (pinned in [`.github/workflows/ci.yml`](../../.github/workflows/ci.yml)).

## 1. Install the Blood Compiler

Use the repository helper script to install the pinned SHA-256-verified Blood toolchain into `~/.blood/bin`:

```sh
bash scripts/ci_install_blood.sh
export PATH="$HOME/.blood/bin:$PATH"
blood --version
```

## 2. Install Matched LLVM `clang` + `wasm-ld` (for `wasm32`)

Blood Plasma's `wasm32-unknown-unknown` builds require an LLVM `lld` (`wasm-ld`) major version **greater than or equal to** the `clang` major version compiling C/bitcode inputs.

- **macOS (Homebrew):**
  ```sh
  brew install llvm lld
  ```
- **Linux (Ubuntu 24.04):**
  ```sh
  sudo apt-get update && sudo apt-get install -y clang-18 lld-18 clang
  ```

[`scripts/build_wasm.sh`](../../scripts/build_wasm.sh) auto-discovers `/opt/homebrew/opt/llvm/bin/clang` + `/opt/homebrew/opt/lld/bin/wasm-ld` on macOS and `/usr/bin/clang-18` + `/usr/bin/wasm-ld-18` on Linux without touching your system compiler (`BLOOD_CC` for native builds). See [WASM32 Toolchain](../internals/wasm32-toolchain.md) if you need custom paths.

## 3. Build the `plasma` CLI

From a checkout of `blood-plasma`:

```sh
blood pkg fetch
blood build plasma.cli.main --release -o target/plasma
./target/plasma --help
```

## 4. Optional Target SDKs

Install only the toolchains for the targets you generate, test, or package:

| Target | Toolchain / Pinned CI Version |
|---|---|
| Swift / Apple | Xcode / Swift `6.0.3` (macOS required for iOS/visionOS XCFrameworks) |
| Kotlin / Android / Panama | OpenJDK `22.0.2`, Kotlin `2.1.0` (`scripts/ci_install_kotlin.sh`), Android NDK (for Android ABIs) |
| Web / WASM | Node.js `24`, `binaryen` (`wasm-opt`), `wasmtime` `52.0.1`, optional `wasm-tools` (Component Model) |
| Python | Python `3.11+` (`3.12` in CI), `mypy`, `auditwheel` (Linux wheel verification) |
| Rust | Rust `1.97.1` + `wasm32-unknown-unknown` target |
| C / C++ | C11/C23 `clang` + C++20/23 `clang++`/`g++` + `cmake` |
| C# | .NET `9+` (`10.0.405` in CI) |
| Go | Go `1.23.12` |

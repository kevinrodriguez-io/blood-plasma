# Packaging & Distribution

`plasma pack` compiles your Blood library, generates target bindings, and assembles ready-to-publish ecosystem artifacts.

```sh
plasma pack <apple|web|android|kmp|python|rust|go|csharp|cpp|all> [<source.blood | pkg-dir>] [options]
```

Configuration merges in order (later wins):
1. Built-in defaults (`PackConfig.defaults_for` in [`pkg/plasma/pack_config.blood`](../../pkg/plasma/pack_config.blood))
2. `package.blood` (`name` and `version`)
3. `plasma.toml` (explicit `--config`, `<pkg_dir>/plasma.toml`, or `./plasma.toml`)
4. CLI flags

See [`plasma.toml` Reference](../reference/plasma-toml.md) and [CLI Reference](../reference/cli.md) for every field and flag.

## Platform Commands

```sh
plasma pack apple examples/ledger --out dist/apple --zip
plasma pack web examples/ledger --out dist/web
plasma pack android examples/ledger --out dist/android
plasma pack kmp examples/ledger --out dist/kmp
plasma pack python examples/ledger --out dist/python          # abi3 wheel (default)
plasma pack python examples/ledger --out dist/python --ctypes # zero-dep ctypes
plasma pack rust examples/ledger --out dist/rust
plasma pack go examples/ledger --out dist/go                  # cgo
plasma pack go examples/ledger --out dist/go --purego         # CGO_ENABLED=0
plasma pack csharp examples/ledger --out dist/csharp
plasma pack cpp examples/ledger --out dist/cpp
```

## Outputs by Platform

| Platform | Default Output & Features |
|---|---|
| `apple` | `.xcframework` (`macos-arm64`, `ios-arm64`, `ios-sim-arm64`, `visionos-arm64`, `visionos-sim-arm64`), SwiftPM `Package.swift`, optional `--sign`, `--zip` + `.sha256`, `--remote-url` |
| `web` | Browser-safe `.mjs`, erasable `.ts`, `.d.ts`, `package.json`, `wasm-opt -Oz` (if `binaryen` installed), optional WASI Preview 2 component (`--component`) |
| `android` | `jniLibs/<abi>`, AAR / Gradle metadata, Maven coordinates, JNI C bridge, optional JDK 22+ Panama FFM backend (`--panama`, default on) and `--jvm-host` |
| `kmp` | Kotlin Multiplatform `commonMain` / `androidMain` / `jvmMain` / `iosMain` (`cinterop`) scaffolding (set `ios_slices = []` in `plasma.toml` on non-macOS hosts) |
| `python` | CPython Limited API **`abi3`** C extension + `.pyi` stubs + PEP 427 `.whl` (validated by `auditwheel` in Linux CI and `mypy` on both OSes) |
| `rust` | Cargo crate (`Cargo.toml`, `build.rs`, `src/lib.rs`) supporting `--link dylib|static` |
| `go` | `go.mod`, `cgo` wrapper or `--purego` (`CGO_ENABLED=0`) |
| `csharp` | `.csproj`, `runtimes/<rid>/native/`, NuGet `.nupkg` (skip via `--no-nupkg`) |
| `cpp` | `CMakeLists.txt` + `find_package` config + C/C++ headers (`--link shared|static`) |

## Dry Runs & Missing Cross-Toolchains

When cross-SDKs (Xcode, Android NDK, `wasm-opt`, `kotlinc`) are unavailable locally:
- `--dry-run` emits manifests and prints planned commands without invoking compilers.
- `--skip-build` (alias `--skip-native`) emits manifests and bindings while skipping `blood build` / native compilation steps.

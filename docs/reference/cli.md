# CLI Reference

Built from [`pkg/plasma/main.blood`](../../pkg/plasma/main.blood) (`blood build plasma.cli.main -o target/plasma`).

## Exit Codes

| Code | Meaning |
|---|---|
| `0` | Success (or compatible/additive `check-abi` diff, or `--help` / `-h`) |
| `1` | Parse, config, pack, or I/O error, or breaking `check-abi` diff |
| `2` | Invalid or missing CLI arguments |

## Subcommands

### `plasma inspect <source.blood | pkg-dir>`

Parses a single `.blood` file or all top-level package `.blood` files (skipping `package.blood`, `workspace.blood`, `*_tests.blood`, `*_test.blood`, `*_spec.blood`, and `*_plasma_ffi.blood`) and prints module/namespace, `rt_prefix` (if non-default), `abi_hash`, aliases, refined types, struct layout tiers, enums, errors, services, functions, and objects.

### `plasma generate <source.blood | pkg-dir> [options]`

Emits `<pfx>.plasma.ir.json`, optional WIT schema, optional Blood FFI glue, and selected target bindings.

| Flag | Default | Description |
|---|---|---|
| `--out <dir>` | `generated` | Output directory for generated artifacts |
| `--targets <csv>` | all 9 (+ `blood` if no `--blood-out`) | Comma-separated subset of `all,blood,c,cpp,rust,swift,kotlin,ts,python,csharp,go` |
| `--wit` | enabled | Emit `wit/<kebab>.wit` alongside bindings |
| `--no-wit` | off | Skip emitting `.wit` |
| `--blood-out <file.blood>` | none | Write generated `*_plasma_ffi.blood` glue to an explicit path (skips duplicate `<out>/blood/` when `--targets` is omitted) |
| `--rt-prefix <name>` | `blood` | ASCII C identifier (`[A-Za-z_][A-Za-z0-9_]*`) prefixing embedding runtime hooks; also accepts `--rt-prefix=<name>` |

### `plasma pack <platform> [<source.blood | pkg-dir>] [options]`

Valid `<platform>` values: `apple`, `web`, `android`, `kmp`, `python`, `rust`, `go`, `csharp`, `cpp`, `all`. Default `<source>` is `.`.

Configuration merges in order: defaults → `package.blood` → `plasma.toml` → CLI flags.

#### Common Options

| Flag | Description |
|---|---|
| `--out <dir>` | Output directory (default: `dist/<platform>`) |
| `--config <plasma.toml>` | Explicit config file path (otherwise auto-discovers `<pkg_dir>/plasma.toml` or `./plasma.toml`) |
| `--package <name>` | Override Blood package name passed to `blood build` |
| `--release` | Release build profile (default) |
| `--dev` | Dev/debug build profile |
| `--opt <0\|1\|2\|3\|s\|z>` | LLVM optimization level |
| `--strip` | Strip debug symbols where supported |
| `--no-strip` | Disable debug symbol stripping |
| `--dry-run` | Emit manifests and print planned commands without invoking toolchains |
| `--skip-build` | Skip `blood build` and native compiler steps (emit manifests only) |
| `--skip-native` | Alias for `--skip-build` |
| `--blood <path>` | Path to `blood` compiler binary |

#### Target-Specific Options

| Flag | Target(s) | Description |
|---|---|---|
| `--slices <csv>` | Apple | Override slices (default: `macos-arm64,ios-arm64,ios-sim-arm64,visionos-arm64,visionos-sim-arm64`) |
| `--rt-prefix <name>` | Apple | Runtime symbol prefix C identifier for dual-staticlib isolation |
| `--sign <identity>` | Apple | Codesign identity for `.xcframework` |
| `--zip` | Apple | Zip `.xcframework` and emit `.sha256` checksum |
| `--remote-url <url>` | Apple | Remote URL for SwiftPM `binaryTarget` |
| `--wasm-opt` | Web | Enable `wasm-opt` size optimization (default on if found) |
| `--no-wasm-opt` | Web | Disable `wasm-opt` |
| `--wasm-ld <path>` | Web | Explicit path to `wasm-ld` binary |
| `--component` | Web | Assemble a WASI Preview 2 component via `wasm-tools` |
| `--npm-name <name>` | Web | Override `name` in generated `package.json` |
| `--abis <csv>` | Android / KMP | Override Android ABIs (default: `arm64-v8a`) |
| `--ndk <path>` | Android | Explicit Android NDK path |
| `--java-home <path>` | Android | Explicit `JAVA_HOME` for JNI / `javac` |
| `--coroutines-jar <path>` | Android | Path to `kotlinx-coroutines-core` jar |
| `--panama` | Android / KMP | Include JDK 22+ Panama FFM zero-C-glue JVM backend (default on) |
| `--no-panama` | Android / KMP | Disable Panama FFM backend |
| `--jvm-host` | Android | Include host desktop JVM native library |
| `--backend <abi3\|ctypes>` | Python | Select Python native backend (default: `abi3`) |
| `--abi3` | Python | Shorthand for `--backend abi3` |
| `--ctypes` | Python | Shorthand for `--backend ctypes` |
| `--no-wheel` | Python | Skip PEP 427 `.whl` assembly |
| `--purego` | Go | Use cgo-free `purego` backend (`CGO_ENABLED=0`) |
| `--go-module <path>` | Go | Override Go module path in generated `go.mod` |
| `--link <dylib\|shared\|static>` | Rust / C++ | Native link mode (sets Rust `dylib`/`static` and C++ `shared`/`static`) |
| `--rid <rid>` | C# | `.NET` Runtime Identifier for `runtimes/<rid>/native/` |
| `--no-nupkg` | C# | Skip NuGet `.nupkg` archive assembly |

### `plasma check-abi <old.plasma.ir.json> <new.plasma.ir.json>`

Diffs two canonical IR snapshots, emits `[<kind>] <symbol>: <detail>` lines, and exits `0` when compatible/additive or `1` on breaking changes.

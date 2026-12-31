# `plasma.toml` Configuration Reference

Parser and validator: [`pkg/plasma/pack_config.blood`](../../pkg/plasma/pack_config.blood).

Configuration merges in order: **defaults → `package.blood` (`name`, `version`) → `plasma.toml` → CLI flags**. Unknown sections, unknown keys, malformed headers (`[]`, `[[foo]]`), invalid escapes, out-of-range `u32` integers, and unsafe path segments (leading `-`, `/`, `\`, `..`, `.`, control bytes) are rejected with `PackConfigError`.

## Complete Commented Example

```toml
[package] # or [pack] or root keys
package = "ledger"         # aliases: blood_package, name
version = "0.1.0"
source = "."               # alias: source_path
out_dir = "dist"           # alias: out
release = true             # or profile = "release" | "dev" | "debug"
opt_level = "3"            # alias: opt ("0"|"1"|"2"|"3"|"s"|"z")
strip = false
blood_bin = ""

[pack.apple] # alias: [apple]
slices = ["macos-arm64", "ios-arm64", "ios-sim-arm64", "visionos-arm64", "visionos-sim-arm64"] # alias: targets
rt_prefix = "ledger"       # valid C identifier ([A-Za-z_][A-Za-z0-9_]*)
xcframework_name = "LedgerPlasma" # alias: name
sign_identity = ""         # alias: sign
zip = false                # alias: zip_xcframework
remote_url = ""
min_macos = ".v15"
min_ios = ".v17"
min_visionos = ".v1"

[pack.web] # alias: [web]
npm_name = "@blood/ledger-plasma" # alias: name
wasm_opt = true
wasm_opt_level = "-Oz"
component = false
wasm_ld = ""

[pack.android] # alias: [android]
abis = ["arm64-v8a"]
min_sdk = 24
compile_sdk = 35
maven_group = "blood.ledger"     # alias: group
maven_artifact = "ledger-plasma" # alias: artifact
namespace = "blood.ledger"       # alias: android_namespace
ndk_path = ""
java_home = ""
coroutines_jar = ""
include_panama = true            # alias: panama
include_jvm_host = false

[pack.kmp] # alias: [kmp]
maven_group = "blood.ledger"         # alias: group
maven_artifact = "ledger-plasma-kmp" # alias: artifact
android_abis = ["arm64-v8a"]         # alias: abis
ios_slices = ["ios-arm64", "ios-sim-arm64"]
include_panama = true                # alias: panama

[pack.python] # alias: [python]
dist_name = "ledger-plasma" # alias: name
backend = "abi3"            # "abi3" | "ctypes"
python_min = ">=3.11"       # alias: requires_python
build_wheel = true          # alias: wheel

[pack.rust] # alias: [rust]
crate_name = "ledger-plasma" # alias: name
edition = "2021"
link_kind = "dylib"          # alias: link ("dylib" | "static")

[pack.go] # alias: [go]
module_path = "blood.local/ledger" # alias: module
purego = false
purego_version = "v0.8.4"

[pack.csharp] # alias: [csharp]
package_id = "Blood.LedgerPlasma" # alias: name
target_framework = "net9.0"       # alias: tfm
rid = ""
pack_nupkg = true                 # alias: nupkg

[pack.cpp] # alias: [cpp]
cmake_package = "LedgerPlasma" # alias: name
cxx_standard = "20"            # alias: standard
link_kind = "shared"           # alias: link ("shared" | "static")
```

## Accepted Sections & Key Summary

| Section (Alias) | Keys (Aliases) |
|---|---|
| root / `[package]` / `[pack]` | `package` (`blood_package`, `name`), `version`, `source` (`source_path`), `out_dir` (`out`), `release`, `profile`, `opt_level` (`opt`), `strip`, `blood_bin` |
| `[pack.apple]` (`[apple]`) | `slices` (`targets`), `rt_prefix`, `xcframework_name` (`name`), `sign_identity` (`sign`), `zip` (`zip_xcframework`), `remote_url`, `min_macos`, `min_ios`, `min_visionos` |
| `[pack.web]` (`[web]`) | `npm_name` (`name`), `wasm_opt`, `wasm_opt_level`, `component`, `wasm_ld` |
| `[pack.android]` (`[android]`) | `abis`, `min_sdk`, `compile_sdk`, `maven_group` (`group`), `maven_artifact` (`artifact`), `namespace` (`android_namespace`), `ndk_path`, `java_home`, `coroutines_jar`, `include_panama` (`panama`), `include_jvm_host` |
| `[pack.kmp]` (`[kmp]`) | `maven_group` (`group`), `maven_artifact` (`artifact`), `android_abis` (`abis`), `ios_slices`, `include_panama` (`panama`) |
| `[pack.python]` (`[python]`) | `dist_name` (`name`), `backend`, `python_min` (`requires_python`), `build_wheel` (`wheel`) |
| `[pack.rust]` (`[rust]`) | `crate_name` (`name`), `edition`, `link_kind` (`link`) |
| `[pack.go]` (`[go]`) | `module_path` (`module`), `purego`, `purego_version` |
| `[pack.csharp]` (`[csharp]`) | `package_id` (`name`), `target_framework` (`tfm`), `rid`, `pack_nupkg` (`nupkg`) |
| `[pack.cpp]` (`[cpp]`) | `cmake_package` (`name`), `cxx_standard` (`standard`), `link_kind` (`link`) |

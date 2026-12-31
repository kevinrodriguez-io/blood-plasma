# Blood Plasma Documentation

Blood Plasma is a self-hosted Pure Blood FFI bindings generator and native ecosystem packager. Annotate Blood source once with `@derive(plasma_rt.*)` traits and ship native SDKs to **Swift 6 / SwiftUI**, **Kotlin / Android / Compose / KMP**, **TypeScript / WebAssembly (+ WIT)**, **Python (`abi3` + `ctypes`)**, **Rust**, **C11/C23**, **C++20/23**, **C# (.NET 9+)**, and **Go (`cgo` + `purego`)**.

## Where to Start

| Goal | Read This |
|---|---|
| Install Blood `0.0.26` and matched `wasm32` LLVM tools | [Installation](getting-started/installation.md) |
| Build your first Blood library for Swift 6 and Web WASM | [First Library Tutorial](getting-started/first-library.md) |
| Expose stateful objects and reactive SwiftUI/Compose stores | [Objects & UI Stores](guides/objects-and-ui-stores.md) |
| Handle typed `fails { E }` errors, traps, and `needs { Service }` callbacks | [Errors & Callbacks](guides/errors-and-callbacks.md) |
| Export async tasks and bounded push streams | [Async & Streams](guides/async-and-streams.md) |
| Package XCFrameworks, npm/WASM, AAR, KMP, wheels, NuGet, Cargo, Go, CMake | [Packaging & Distribution](guides/packaging-and-distribution.md) |
| Link multiple Blood staticlibs into one binary without symbol collisions | [Dual Staticlib Isolation](guides/dual-staticlib.md) |
| Gate pull requests on ABI compatibility and zero binding drift | [CI ABI Checks](guides/ci-abi-checks.md) |

## Reference

- [CLI Reference](reference/cli.md) — `inspect`, `generate`, `pack`, `check-abi`, and exit codes
- [`plasma.toml` Configuration](reference/plasma-toml.md) — full schema, defaults, precedence, and validation rules
- [Annotations & Derives](reference/annotations.md) — `@derive(plasma_rt.*)` and attribute options
- [Cross-Language Type Mapping](reference/type-mapping.md) — Blood → all 9 targets + WIT
- [Status Codes & Runtime Hooks](reference/status-codes.md) — `STATUS_*`, `STREAM_POLL_*`, `OBJ_FLAG_*`, trap hooks
- [Glossary](reference/glossary.md) — terms and acronyms

## Targets

[Swift / SwiftUI](targets/swift.md) · [Kotlin / Android / KMP](targets/kotlin.md) · [TypeScript / WebAssembly](targets/web-wasm.md) · [Python](targets/python.md) · [Rust](targets/rust.md) · [C & C++](targets/c-cpp.md) · [C# (.NET)](targets/csharp.md) · [Go](targets/go.md)

## Internals & RFCs

- [Architecture](internals/architecture.md) — Pure Blood parser, IR, lowering, docgen, and target emitters
- [PWF v1 Wire Format](internals/pwf-v1.md) — byte layout, tags, 4 KiB scratch/spill dual path, `MAX_WIRE_DEPTH`
- [Handles & Concurrency](internals/handles-and-concurrency.md) — `std.hot`, 8-stripe reads, poison flags, re-entrancy
- [WASM32 Toolchain](internals/wasm32-toolchain.md) — why `scripts/build_wasm.sh` pairs LLVM `clang` + `wasm-ld`
- [RFC 0001: Upstream `blood meta --json` & `@export`](rfcs/0001-upstream-blood-meta-export.md)

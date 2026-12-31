# Glossary

| Term | Definition |
|---|---|
| **PWF v1 (Plasma Wire Format)** | Compact little-endian binary serialization format used for Tier 2 FFI calls (`WIRE_VERSION = 1`). See [PWF v1 Spec](../internals/pwf-v1.md). |
| **3-Tier ABI** | Blood Plasma's `PassMode` classification picking the cheapest safe transport per function: **Tier 0 (`Direct`)** register scalars/handles, **Tier 1 (`Blittable`)** zero-copy `@repr(C)` structs & `[T]` / `T.SoA.View` slices, **Tier 2 (`Wire`)** PWF v1. Each function takes the highest tier among its parameters, return type, and error row. |
| **4 KiB inline scratch / spill dual path** | Tier 2 return buffer strategy: payloads `<= 4,096` bytes copy into the caller's scratch buffer in one call (`out_handle == 0`); larger payloads park in a `std.hot` handle (`out_handle != 0`) and drain via `<pfx>_buf_drain` or free via `<pfx>_buf_free`. |
| **`@repr(C)` / POD** | C-compatible struct layout with no hidden tags or heap pointers (**Plain Old Data**), eligible for zero-copy Tier 1 transfer and verified against host static assertions. |
| **`std.SoA` (Structure of Arrays)** | Columnar storage layout (`@derive(std.SoA)`) storing each field in its own contiguous array rather than interleaving whole structs (**AoS**). |
| **`std.hot`** | Blood's built-in handle-box table holding linear and cross-thread values behind opaque `u64` handles without `std.Unsafe`. |
| **`@deriver` / `@derive(plasma_rt.*)`** | Blood's compile-time `std.meta` derive hooks (`Data`, `Error`, `Object`, `Observable`, `Service`, `Export`, `Async`, `Stream`). |
| **`fails { E }` / `needs { Service }`** | Blood effect rows: `fails { E }` declares typed errors; `needs { Service }` declares host callbacks/capabilities. |
| **`abi_hash` (`AbiHasher`)** | 64-bit FNV-1a contract fingerprint verified via `<pfx>_abi_hash`. Returns `0` if any `@repr(C)` struct, `@repr(u32)` enum, or vtable layout disagrees with LLVM. |
| **`--rt-prefix` / dual-staticlib** | Symbol-prefixing flag (`blood_*` → `<pfx>_*`) enabling multiple Blood static libraries to link into one native binary without collisions. |
| **`.plasma.ir.json`** | Canonical, CI-diffable JSON intermediate representation (`IR_SCHEMA_VERSION = 1`). |
| **WIT (`.wit`) / Component Model** | WebAssembly Interface Types format emitted alongside TS/JS bindings (optional `.component.wasm` via `plasma pack web --component`). |
| **`.udl`** | Separate interface-definition file format used by UniFFI, which can drift from source. Blood Plasma uses Blood source annotations instead. |
| **KMP** | Kotlin Multiplatform (`commonMain` / `androidMain` / `jvmMain` / `iosMain`). |
| **JNI / Panama FFM** | JVM native call backends: generated zero-JNA C bridge (`*_jni.c`) and JDK 22+ Foreign Function & Memory API. |
| **`abi3` / `purego`** | Optional alternate backends: CPython's version-stable Limited API (`abi3`) and cgo-free Go (`CGO_ENABLED=0`). |
| **Timing units (`ns` / `µs` / `ms`)** | Nanoseconds (`ns`), microseconds (`1 µs = 1,000 ns`), milliseconds (`1 ms = 1,000 µs`). |

# RFC 0001: Upstream Blood Compiler Metadata & `@export` Support for `std.meta`

- **Status**: Draft (tracking upstream `anomalyco/blood`)
- **Author**: Blood Plasma
- **Target Blood Version**: `v0.0.27+`
- **Related Issue**: `kevinrodriguez-io/blood-plasma#1`

## Summary

Blood `v0.0.26` already provides a remarkably capable compile-time reflection and code generation API (`std.meta.Schema`, `std.meta.DerivePlan`, `std.meta.layout`, `std.meta.Field.may_borrow`, and `std.mem.size_of` / `std.mem.align_of`). Blood Plasma uses these today inside `@derive(plasma_rt.Data)` and `@derive(plasma_rt.Error)` to generate compiler-checked PWF v1 wire codecs and LLVM layout proofs directly during `blood check`.

Two small upstream compiler additions in `anomalyco/blood` would allow FFI generators like Blood Plasma (as well as RPC, serialization, and WASM Component Model tools) to eliminate all external `.blood` source parsing and all separate `<module>_plasma_ffi.blood` scaffolding files completely:

1. **Allow `std.meta.Item.Fn` to carry `@export("symbol")` attributes** in `DerivePlan.Items`.
2. **Expose a machine-readable `blood meta --json <pkg>` CLI subcommand** exporting fully resolved types, layouts, effects, and derive metadata after type checking.

---

## Proposal 1: `@export` Attributes on `std.meta.Item.Fn`

### Current Limitation (`v0.0.26`)

In Blood `v0.0.26`, `std.meta.Item.Fn` can emit new top-level functions from a `@deriver(..., outputs: [...])` macro, and `@derive(plasma_rt.Export)` can run directly on `fn` and `Type.method` items. However, `std.meta.Item.Fn` does not expose an attribute list (such as `@export("c_symbol")`), so a `@deriver` cannot emit the C-ABI `extern "C"` entrypoint function directly inside the compiler.

As a result, Blood Plasma currently generates a sibling `<module>_plasma_ffi.blood` file containing `@export("<pfx>_<fn>")` wrappers that call into the compiler-derived `plasma_rt.Data.encode_wire` / `decode_wire` codecs.

### Proposed Change

Extend `std.meta.Item.Fn` with an optional `export_symbol: Option<str> = .None` (or general `attrs: Vec<std.meta.ItemAttr> = []` supporting `.Export { symbol: str }`):

```blood
pub enum std.meta.Item {
    Fn {
        name: str
        params: Vec<std.meta.ParamSig>
        ret: std.meta.Ty
        body: std.meta.Expr
        export_symbol: Option<str> = .None
    }
    // ... existing variants
}
```

### Impact

With `export_symbol` on `std.meta.Item.Fn`:
- `@derive(plasma_rt.Export)` on `pub fn add_cents(a: i64, b: i64) -> i64` emits the `@export("ledger_add_cents")` C-ABI wrapper **in-memory during `blood check` / `blood build`**.
- Zero generated `.blood` glue files are needed on disk.
- All ABI signature checking, ownership checking, and `@repr(C)` layout checking happens in a single compiler pass.

---

## Proposal 2: `blood meta --json <package>` Compiler Metadata Dump

### Current Limitation (`v0.0.26`)

Foreign-language binding generators (Swift, Kotlin, TypeScript, Rust, C, C++, Python, C#, Go, WIT) need the resolved FFI contract — including cross-package type aliases, resolved generic instantiations, exact target-triple LLVM `size_of` / `align_of` / per-field byte offsets, and `needs { Service }` / `fails { Error }` effect rows.

Today, Blood Plasma uses its own recursive-descent Blood lexer/parser + C11 layout engine to extract this metadata, verified at runtime/compile-time against LLVM via `plasma_layout_info()` and foreign `_Static_assert` / `const assert!`.

### Proposed Change

Add a `blood meta --json [--target <triple>] <package>` CLI subcommand that runs Blood's frontend + type-checker + `@deriver` expansion + LLVM target DataLayout computation and emits canonical JSON:

```json
{
  "schema_version": 1,
  "blood_version": "0.0.27",
  "target": "aarch64-apple-darwin",
  "package": "ledger",
  "namespace": "ledger",
  "types": [
    {
      "kind": "struct",
      "name": "ledger.Candle",
      "repr": { "kind": "C", "nopad": false, "align": 0 },
      "layout": { "size": 24, "align": 8 },
      "derives": ["std.Copy", "std.Eq", "std.Show", "plasma_rt.Data"],
      "attrs": {},
      "fields": [
        { "name": "ts", "ty": "i64", "offset": 0, "may_borrow": false, "pub": true },
        { "name": "open", "ty": "f64", "offset": 8, "may_borrow": false, "pub": true },
        { "name": "close", "ty": "f64", "offset": 16, "may_borrow": false, "pub": true }
      ]
    }
  ],
  "functions": [
    {
      "name": "ledger.Ledger.deposit",
      "derives": ["plasma_rt.Export"],
      "params": [
        { "name": "l", "ty": "ledger.Ledger", "convention": "inout" },
        { "name": "amount", "ty": "i64", "convention": "read" },
        { "name": "memo", "ty": "str", "convention": "read" }
      ],
      "ret": "i64",
      "needs": [],
      "fails": ["ledger.LedgerError"]
    }
  ]
}
```

### Impact

- Cross-package imports, monomorphized generics, conditional `@target` items, and platform-specific layouts (e.g., `wasm32` vs `aarch64-apple-darwin` vs `x86_64-pc-windows-msvc`) become 100% compiler-authoritative.
- Blood Plasma's `plasma generate` CLI can ingest `blood meta --json` directly as its primary frontend while keeping its Pure Blood AST frontend as an offline fallback.

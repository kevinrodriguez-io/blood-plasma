# RFC 0001: Upstream Blood Compiler Metadata & `@export` Support for `std.meta`

- **Status**: Draft (tracking upstream `anomalyco/blood`)
- **Author**: Blood Plasma
- **Target Blood Version**: `v0.0.27+`
- **Related Issue**: `kevinrodriguez-io/blood-plasma#1`

## Summary

Blood `v0.0.26` already provides a strong compile-time reflection and code generation API (`std.meta.Schema`, `std.meta.DerivePlan`, `std.meta.layout`, `std.meta.Field.may_borrow`, `std.meta.Field.private`, and `std.mem.size_of` / `std.mem.align_of`). Blood Plasma uses these today inside `@derive(plasma_rt.Data)` and `@derive(plasma_rt.Error)` to generate compiler-checked PWF v1 wire codecs and LLVM layout proofs directly during `blood check`.

Two focused upstream compiler additions in `anomalyco/blood` would allow FFI generators like Blood Plasma (as well as RPC, serialization, and WASM Component Model tools) to remove external `.blood` source parsing and move FFI symbol generation completely inside the compiler:

1. **Allow `std.meta.Item.Fn` to carry visibility, effect rows, and `@export("symbol")` attributes**, paired with a package-level macro/deriver hook for once-per-package exports (`<pfx>_abi_hash`, `<pfx>_wire_version`, `<pfx>_buf_drain`, `<pfx>_buf_free`).
2. **Expose a machine-readable `blood meta --json [--target <triple>] <pkg>` CLI subcommand** exporting structured type ASTs, target-triple layouts, enums, errors, services, aliases, and derive metadata after type checking.

---

## Proposal 1: `@export` Attributes on `std.meta.Item.Fn` + Package Export Hook

### Current Limitation (`v0.0.26`)

In Blood `v0.0.26`:
- `std.meta.Item.Fn` can emit new top-level functions from a `@deriver(..., outputs: [...])` macro, and `@derive(plasma_rt.Export)` can run on `fn` and `Type.method` items.
- However, `std.meta.Item.Fn` does not expose visibility (`pub`), effect rows (`needs` / `fails`), or an `@export("c_symbol")` attribute, and `outputs: [...]` interpolates only `{T}` (which can collide between `A.new` and `B.new` without `{Owner}` or `{Pkg}`).
- Additionally, per-item `@derive(plasma_rt.Export)` macros cannot synthesize package-wide singletons (`<pfx>_abi_hash` aggregating every exported item, `<pfx>_wire_version`, `<pfx>_buf_drain`, `<pfx>_buf_free`).

As a result, Blood Plasma currently generates a sibling `<module>_plasma_ffi.blood` file containing `@export("<pfx>_<fn>")` wrappers that delegate wire serialization directly to compiler-derived `plasma_rt.Data.encode_wire` / `decode_wire` and `plasma_rt.Error.encode_error_wire` codecs.

### Proposed Change

1. Extend `std.meta.Item.Fn` with visibility, effect rows, and export symbol metadata, and add `{Owner}` / `{Pkg}` placeholders for `outputs`:

```blood
pub enum std.meta.Item {
    Fn {
        name: str
        is_pub: bool = false
        params: Vec<std.meta.ParamSig>
        ret: std.meta.Ty
        needs: Vec<std.meta.Def> = []
        fails: Vec<std.meta.Def> = []
        body: std.meta.Expr
        export_symbol: Option<str> = .None
    }
    // ... existing variants
}
```

2. Add a package-level `@package_deriver(fn_path)` hook (declared in `package.blood` or via a namespace attribute) receiving `std.meta.PackageSchema` so a plugin can emit the once-per-package ABI fingerprint (`<pfx>_abi_hash`) and runtime support symbols (`<pfx>_buf_drain`, `<pfx>_buf_free`) in-memory during compilation.

### Impact

- Per-item `@derive(plasma_rt.Export)` emits `@export("<pkg>_<owner>_<method>")` wrappers directly in-memory during `blood check` / `blood build`.
- The package-level hook emits `<pfx>_abi_hash` and spill-buffer entrypoints once per package.
- Zero generated `.blood` glue files are required on disk, and all ABI signatures, ownership checks, and `@repr(C)` layouts are verified in a single compiler pass.

---

## Proposal 2: `blood meta --json [--target <triple>] <package>` Compiler Metadata Dump

### Current Limitation (`v0.0.26`)

Foreign-language binding generators (Swift, Kotlin, TypeScript, Rust, C, C++, Python, C#, Go, WIT) need the complete, type-checked FFI contract — including cross-package type aliases, resolved generic types, exact target-triple LLVM `size_of` / `align_of` / per-field byte offsets, enums (tags, positional vs named fields, `@repr(u32)`), errors, services, and method kinds (`Constructor` / `Method` / `MutMethod` / `Stream`).

Today, Blood Plasma uses its own Pure Blood tokenizer, recursive-descent AST frontend, and C11 layout engine, cross-checked against LLVM via `plasma_layout_info()` / `plasma_is_repr_c()` and foreign static assertions (`_Static_assert`, `std::mem::offset_of!`, `MemoryLayout`, `unsafe.Offsetof`).

### Proposed Change

Add a `blood meta --json [--target <triple>] <package>` CLI subcommand that runs Blood's frontend, type-checker, `@deriver` expansion, and LLVM target `DataLayout` computation and emits canonical JSON with a **structured type AST**:

```json
{
  "schema_version": 1,
  "blood_version": "0.0.27",
  "target": "aarch64-apple-darwin",
  "package": "ledger",
  "namespace": "ledger",
  "aliases": [
    {
      "name": "ledger.Cents",
      "target": { "kind": "prim", "name": "i64" }
    }
  ],
  "structs": [
    {
      "name": "ledger.Candle",
      "repr": { "kind": "C", "nopad": false, "align": 0 },
      "layout": { "size": 24, "align": 8 },
      "derives": ["std.Copy", "std.Eq", "std.Show", "plasma_rt.Data"],
      "attrs": {},
      "fields": [
        { "name": "ts", "ty": { "kind": "prim", "name": "i64" }, "offset": 0, "may_borrow": false, "private": false },
        { "name": "open", "ty": { "kind": "prim", "name": "f64" }, "offset": 8, "may_borrow": false, "private": false },
        { "name": "close", "ty": { "kind": "prim", "name": "f64" }, "offset": 16, "may_borrow": false, "private": false }
      ]
    }
  ],
  "enums": [
    {
      "name": "ledger.LedgerError",
      "repr": { "kind": "Default" },
      "layout": { "size": 24, "align": 8 },
      "derives": ["std.Copy", "std.Eq", "std.Show", "plasma_rt.Error"],
      "variants": [
        {
          "name": "InsufficientFunds",
          "tag": 0,
          "positional": false,
          "fields": [
            { "name": "available", "ty": { "kind": "prim", "name": "i64" }, "may_borrow": false, "private": false },
            { "name": "requested", "ty": { "kind": "prim", "name": "i64" }, "may_borrow": false, "private": false }
          ]
        },
        { "name": "InvalidAmount", "tag": 1, "positional": false, "fields": [] }
      ]
    }
  ],
  "services": [
    {
      "name": "ledger.AuditSink",
      "derives": ["plasma_rt.Service"],
      "ops": [
        {
          "name": "on_tx",
          "params": [
            { "name": "owner", "ty": { "kind": "prim", "name": "str" }, "convention": "read" },
            { "name": "delta_cents", "ty": { "kind": "prim", "name": "i64" }, "convention": "read" }
          ],
          "ret": { "kind": "unit" },
          "fails": []
        }
      ]
    }
  ],
  "functions": [
    {
      "name": "ledger.Ledger.deposit",
      "owner": "ledger.Ledger",
      "method_kind": "mut_method",
      "derives": ["plasma_rt.Export"],
      "params": [
        { "name": "l", "ty": { "kind": "named", "name": "ledger.Ledger", "args": [] }, "convention": "inout" },
        { "name": "amount", "ty": { "kind": "prim", "name": "i64" }, "convention": "read" },
        { "name": "memo", "ty": { "kind": "prim", "name": "str" }, "convention": "read" }
      ],
      "ret": { "kind": "prim", "name": "i64" },
      "needs": [],
      "fails": ["ledger.LedgerError"]
    }
  ]
}
```

### Impact

- Cross-package imports, monomorphized types, conditional `@target` items, and target-specific LLVM DataLayout offsets (`aarch64-apple-darwin`, `x86_64-unknown-linux-gnu`, `x86_64-pc-windows-msvc`, `wasm32-unknown-unknown`) become 100% compiler-authoritative.
- Blood Plasma's `plasma generate` CLI can ingest `blood meta --json` directly as its primary frontend while keeping its Pure Blood AST frontend as an offline fallback.

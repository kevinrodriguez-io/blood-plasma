# Architecture

Blood Plasma is a self-hosted Pure Blood pipeline:

```text
.blood source / pkg-dir
  -> pkg/plasma/lexer.blood & parse.blood   (Pure Blood frontend)
  -> pkg/plasma/ir.blood                    (Contract IR, @derive(std.Json))
  -> pkg/plasma/lower.blood                 (PassMode tiers, layout proofs, abi_hash)
  -> pkg/plasma/docgen.blood                (doc-comment & refinement predicate translator)
  -> emitters:
       gen_blood.blood     (*_plasma_ffi.blood glue)
       wit.blood           (*.wit)
       gen_{c,cpp,rust,swift,kotlin,panama,ts,python,python_abi3,csharp,go,go_purego}.blood
  -> pack_config.blood & pack.blood         (defaults -> package.blood -> plasma.toml -> CLI)
```

## Key Design Decisions

1. **Zero-`std.Unsafe` runtime (`pkg/plasma_rt/`).** All wire codecs, spill buffers, cross-thread object handles, async channels, push streams, and `NotifyHub` coalescing are implemented strictly on Blood's `std.hot`, `std.sync`, `std.tasks`, and `std.bytes`. Generated `layer S.Foreign` blocks wrap `extern service` dispatch in `provide { std.Unsafe }` where required by the Blood ABI.
2. **Compile-time validated contracts.** `@derive(plasma_rt.Data)` and `@derive(plasma_rt.Error)` run Blood's `std.meta` `@deriver` hooks during `blood check`, catching `priv`/borrowing fields and emitting LLVM layout proofs (`plasma_layout_info`, `plasma_is_repr_c`) and wire codecs directly.
3. **3-Tier `PassMode` lowering.** Each function/method picks the highest tier across its parameters, return type, and `fails` row (`Direct` < `Blittable` < `Wire`).
4. **Canonical JSON IR.** `<pfx>.plasma.ir.json` uses `IR_SCHEMA_VERSION = 1` so `plasma check-abi` can diff any two builds without parsing target-language output.
5. **Cross-language doc & refinement translation.** [`pkg/plasma/docgen.blood`](../../pkg/plasma/docgen.blood) emits native doc comments (DocC, KDoc, TSDoc, Python docstrings, Rustdoc, Doxygen, C# XML, Go godoc, WIT) and translates simple refinement predicates (`where self > 0 && self <= 65535`) into host-side validators while Blood re-checks on entry.

## Current Compiler Boundary

Because Blood `0.0.28` does not yet support `@export` on `std.meta.Item.Fn` or a `blood meta --json` subcommand, `plasma` parses `.blood` source itself and emits a sibling `*_plasma_ffi.blood` file. See [RFC 0001](../rfcs/0001-upstream-blood-meta-export.md) for the upstream proposal that removes both.

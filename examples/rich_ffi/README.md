# Rich FFI Example (`rich_ffi`)

Exercises advanced FFI types and cross-language docs/refinements ([`rich.blood`](rich.blood)):

- Refined types (`Port = u16 where self > 0 && self <= 65535`, `Ratio = f64 where self >= 0.0 && self <= 1.0`)
- `@repr(u32)` enum (`Severity`) and nested `@repr(C)` structs (`Vec2`, `Entity`)
- Standard types: `std.Uuid`, `std.url.Url`, `std.time.{Duration,Timestamp,Instant}`, `(i64, str)`, `Map<str, Vec<Option<i64>>>`, `Set<str>`
- Recursive `Box<Expr>` (`eval_expr`, `negate_expr`)
- Multi-error rows (`fails { ParseErr, IoErr }`)
- `OwnedSlice<T>` and columnar `std.SoA` / `T.SoA.View` (`Particle`, `Entity`)
- Doc-comment propagation across all 9 targets + WIT

## Run Locally

```sh
blood build rich_ffi --emit cdylib -o target/librich_plasma.dylib   # .so on Linux
bash scripts/build_wasm.sh rich_ffi target/rich_plasma.wasm
sh scripts/verify_issue6.sh
```

Also checks `rustdoc --test` and `wasm-tools component wit` when installed.

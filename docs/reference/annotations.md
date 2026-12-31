# Annotations & `@derive(plasma_rt.*)` Reference

All Plasma annotations are native Blood `std.meta` `@deriver` traits defined in [`pkg/plasma_rt/derive.blood`](../../pkg/plasma_rt/derive.blood), checked directly during `blood check`.

## Derive Traits

| Trait | Applies To | Effect |
|---|---|---|
| `@derive(plasma_rt.Data)` | `struct`, `enum` | Marks a value type for FFI. Generates `plasma_type_name`, `plasma_layout_info`, `plasma_is_repr_c`, `encode_wire`, and `decode_wire`. Refuses `priv` or borrowing fields. Pair with `@repr(C)` for zero-copy Tier 1 transfer or `@repr(u32)` for C-style enums. |
| `@derive(plasma_rt.Error)` | `enum` | Marks a typed error row (`fails { E }`). Generates `plasma_error_name`, `encode_error_wire`, and `decode_error_wire`. Refuses `priv` or borrowing fields. |
| `@derive(plasma_rt.Object)` | `struct` | Marks an opaque stateful handle (`std.hot` cross-thread box). Allows `priv` and heap fields. Pair with `@plasma_rt.Object(observable: true)` for reactive UI stores. |
| `@derive(plasma_rt.Observable)` | `struct` | Shorthand for an observable object generating SwiftUI `@Observable @MainActor` and Jetpack Compose stores. |
| `@derive(plasma_rt.Service)` | `service` | Marks a foreign host capability (`needs { S }`). Emits `@repr(C)` vtables on native and `env.plasma_cb_*` imports on `wasm32`. |
| `@derive(plasma_rt.Export)` | `fn`, `Type.method` | Exports a top-level function or companion method (`Constructor`, `Method`, `MutMethod`, or `Stream`). |
| `@derive(plasma_rt.Async)` | `fn`, `Type.method` | Exports a non-blocking async entrypoint (`<sym>_start` + `async_await`/`async_poll`/`async_cancel`/`async_free`). |
| `@derive(plasma_rt.Stream)` | `fn`, `Type.method` | Exports a bounded push-driven stream taking `plasma_rt.StreamSink<T>`. |

## Companion Attributes

| Attribute | Fields | Default | Purpose |
|---|---|---|---|
| `@plasma_rt.Object(...)` | `observable: bool` | `false` | Enables `NotifyHub` push notifications, `<pfx>_<obj>_watch`/`unwatch`, and SwiftUI/Compose reactive stores. |

## Related Blood Attributes Recognized by `plasma`

- `@repr(C)` / `@repr(packed)` / `@align(N)` — controls Tier 1 `Blittable` classification and static layout assertions.
- `@repr(u32)` — marks C-style `u32` enums.
- `@derive(std.SoA)` — enables columnar `T.SoA` (owned) and `T.SoA.View` (zero-copy slice view) lowering.
- `where <predicate>` on refined type aliases (e.g., `pub type Port = u16 where self > 0 && self <= 65535`) — translated into target-language validation by [`pkg/plasma/docgen.blood`](../../pkg/plasma/docgen.blood) and re-checked on FFI entry in Blood.
- `/// ...` doc comments — translated to DocC, KDoc, TSDoc, Python docstrings, Rustdoc (with bare fences marked ```` ```text ````), Doxygen, C# XML docs, Go godoc, and WIT docs.

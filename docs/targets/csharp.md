# C# (.NET 9+) Target

- **Generator:** [`pkg/plasma/gen_csharp.blood`](../../pkg/plasma/gen_csharp.blood)
- **Output layout:** `<Module>.cs` (plus `.csproj`, `runtimes/<rid>/native/`, and `.nupkg` when packed)

## Key Features

- Source-generated `[LibraryImport]` P/Invoke (NativeAOT-compatible).
- `readonly record struct` for PODs, `sealed record` with `Create(...)` runtime-default factories for wire structs, `readonly ref struct` (`ReadOnlySpan<T>`) for zero-copy `std.SoA` input views, and `stackalloc` scratch paths.
- Automatic per-thread registration via `PlasmaThreadHook.EnsureRegistered()` and immediate trap checking via `PlasmaTransport.CheckTrap()`.
- `VerifyAbi()` validates `<pfx>_abi_hash()`, pointer width (`IntPtr.Size == 8` for services), struct sizes, and vtable sizes.
- `IDisposable` object handles.
- XML doc comments (`/// <summary>...</summary>`) with `&`, `<`, `>` escaping.
- Tested on .NET 10 in CI.

## Packaging (NuGet)

```sh
plasma pack csharp examples/ledger --out dist/csharp --rid osx-arm64
plasma pack csharp examples/ledger --out dist/csharp --no-nupkg
```

# C (C11/C23) & C++ (C++20/23) Targets

- **Generators:** [`pkg/plasma/gen_c.blood`](../../pkg/plasma/gen_c.blood), [`pkg/plasma/gen_cpp.blood`](../../pkg/plasma/gen_cpp.blood)
- **Output layout:**
  - `c/`: `<pfx>.h`, `module.modulemap`
  - `cpp/`: `<pfx>.h`, `<pfx>.hpp` (plus `CMakeLists.txt` and `find_package` config when packed)

## C ABI Header (`<pfx>.h`)

- Compiles cleanly under `-std=c11 -Wall -Wextra -Werror`.
- Emits `PLASMA_STATIC_ASSERT` checks for every `@repr(C)` struct's `sizeof`, `alignof`, and per-field `offsetof`, plus 64-bit host checks and vtable layout proofs for `needs { Service }`.
- Declares Blood embedding runtime hooks (`<rt_prefix>_thread_enter`, `<rt_prefix>_thread_leave`, `<rt_prefix>_last_trap_code`, `<rt_prefix>_last_trap_msg`, `<rt_prefix>_cdylib_last_trap`).
- Declares `STATUS_*` (`0`..`8`), `STREAM_POLL_*` (`0`..`3`), `<MOD>_PLASMA_ABI_HASH`, and `<MOD>_PLASMA_WIRE_VERSION`.

See [`examples/ledger/bindings/c/ledger.h`](../../examples/ledger/bindings/c/ledger.h) for a complete generated header.

## Header-Only C++20/23 Wrapper (`<pfx>.hpp`)

- Uses `std::span`, `std::string_view`, `std::optional`, `std::map`, `std::set`, `std::tuple`, `std::chrono::nanoseconds`, `std::chrono::system_clock::time_point`, and move-only RAII object handles.
- Compiles cleanly under `-std=c++23 -Wall -Wextra -Werror`.
- Validated under C++ ASan/TSan in [`scripts/verify_issue4.sh`](../../scripts/verify_issue4.sh).

## Packaging (CMake)

```sh
plasma pack cpp examples/ledger --out dist/cpp --link shared
plasma pack cpp examples/ledger --out dist/cpp --link static
```

# Cross-Language Type Mapping

Verified directly against generated bindings in [`examples/rich_ffi/bindings/`](../../examples/rich_ffi/README.md) and [`examples/ledger/bindings/`](../../examples/ledger/README.md).

## Standard & Composite Types

| Blood | Tier | Swift 6 | Kotlin | TypeScript | Python 3.11+ | Rust | C# (.NET 9+) | Go | C++20/23 | WIT |
|---|---|---|---|---|---|---|---|---|---|---|
| `bool` | 0 | `Bool` | `Boolean` | `boolean` | `bool` | `bool` | `bool` | `bool` | `bool` | `bool` |
| `i8`..`i64` | 0 | `Int8`..`Int64` | `Byte`..`Long` | `number` / `bigint` (`i64`) | `int` | `i8`..`i64` | `sbyte`..`long` | `int8`..`int64` | `int8_t`..`int64_t` | `s8`..`s64` |
| `u8`..`u64` | 0 | `UInt8`..`UInt64` | `UByte`..`ULong` | `number` / `bigint` (`u64`) | `int` | `u8`..`u64` | `byte`..`ulong` | `uint8`..`uint64` | `uint8_t`..`uint64_t` | `u8`..`u64` |
| `f32` / `f64` | 0 | `Float` / `Double` | `Float` / `Double` | `number` | `float` | `f32` / `f64` | `float` / `double` | `float32` / `float64` | `float` / `double` | `f32` / `f64` |
| `str` | 2 | `String` | `String` | `string` | `str` | `String` | `string` | `string` | `std::string` | `string` |
| `bytes` / `[u8]` | 1/2 | `Data` | `ByteArray` | `Uint8Array` | `bytes` | `Vec<u8>` / `&[u8]` | `byte[]` / `ReadOnlySpan<byte>` | `[]byte` | `std::vector<uint8_t>` | `list<u8>` |
| `std.Uuid` | 2 | `UUID` | `UUID` | `string` | `uuid.UUID` | `[u8; 16]` | `Guid` | `[16]byte` | `std::array<uint8_t, 16>` | `tuple<u64, u64>` |
| `std.url.Url` | 2 | `URL` | `URI` | `URL` | `str` | `String` | `Uri` | `*url.URL` | `std::string` | `string` |
| `std.time.Duration` | 2 | `Duration` | `Duration` | `number` | `timedelta` | `Duration` | `TimeSpan` | `time.Duration` | `std::chrono::nanoseconds` | `s64` |
| `std.time.Timestamp` | 2 | `Date` | `Instant` | `Date` | `datetime` | `SystemTime` | `DateTimeOffset` | `time.Time` | `std::chrono::system_clock::time_point` | `s64` |
| `std.time.Instant` | 2 | `UInt64` | `ULong` | `bigint` | `int` | `u64` | `ulong` | `uint64` | `uint64_t` | `u64` |
| `(A, B)` | 2 | `(A, B)` | `Pair<A, B>` | `[A, B]` | `tuple[A, B]` | `(A, B)` | `(A, B)` | `PlasmaTuple2[A, B]` | `std::tuple<A, B>` | `tuple<a, b>` |
| `Option<T>` | 2 | `T?` | `T?` | `T \| null` | `T \| None` | `Option<T>` | `T?` | `*T` | `std::optional<T>` | `option<t>` |
| `Vec<T>` | 2 | `[T]` | `List<T>` | `T[]` | `list[T]` | `Vec<T>` | `List<T>` | `[]T` | `std::vector<T>` | `list<t>` |
| `Map<K, V>` | 2 | `[K: V]` | `Map<K, V>` | `Map<K, V>` | `dict[K, V]` | `BTreeMap<K, V>` | `Dictionary<K, V>` | `map[K]V` | `std::map<K, V>` | `list<tuple<k, v>>` |
| `Set<T>` | 2 | `Set<T>` | `Set<T>` | `Set<T>` | `set[T]` | `BTreeSet<T>` | `HashSet<T>` | `map[T]struct{}` | `std::set<T>` | `list<t>` |
| `@repr(C)` struct | 1 | `struct` (`Sendable`) | `data class` | `interface` | frozen `dataclass` | `#[repr(C)] struct` | `readonly record struct` | `struct` | `struct` | `record` |
| Wire struct | 2 | `struct` | `data class` | `interface` | frozen `dataclass` | `struct` | `sealed record` | `struct` | `struct` | `record` |
| `T.SoA.View` | 1 | column view | column view | column views | column views | column view | `readonly ref struct` (`ReadOnlySpan<T>`) | column views | `std::span` view | record of lists |
| `@derive(plasma_rt.Object)` | 0 (handle) | `final class` | `AutoCloseable` class | `class` (`Symbol.dispose`) | context manager | `struct` (`Drop`) | `IDisposable` class | `io.Closer` | RAII class | `resource` |
| `fails { E }` | 2 | `throws(E)` | `sealed class` exception | `Error` class w/ `.detail` | exception subclasses | `Result<T, E>` | exception | `(T, error)` | exception / error | `result<t, e>` |

## Notes

- **Refined types** (e.g., `type Port = u16 where self > 0 && self <= 65535`) emit validated wrapper types (`Port`) in host languages and are re-verified inside Blood at FFI entry. Predicates that use unsupported syntax fall back to `true`/`True` on the host side while Blood still enforces the exact rule.
- **Recursive types** (`Box<T>`) encode safely up to `MAX_WIRE_DEPTH = 64` (see [PWF v1](../internals/pwf-v1.md)).
- **`OwnedSlice<T>` & `T.SoA` returns** transfer ownership behind a `std.hot` handle (Tier 2 descriptor / zero-copy drain).

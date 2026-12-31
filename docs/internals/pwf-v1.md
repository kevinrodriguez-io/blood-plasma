# PWF v1 Wire Format Specification

Authoritative implementation: [`pkg/plasma_rt/wire.blood`](../../pkg/plasma_rt/wire.blood), [`pkg/plasma_rt/codec.blood`](../../pkg/plasma_rt/codec.blood), and [`pkg/plasma_rt/buf.blood`](../../pkg/plasma_rt/buf.blood).

- **Protocol version:** `WIRE_VERSION = 1`
- **Byte order:** Little-endian (except RFC 4122 UUIDs, which are 16 big-endian bytes)
- **Max recursion depth:** `MAX_WIRE_DEPTH = 64` (protects recursive `Box<T>` decoding)
- **Inline scratch cap:** `4096` bytes (`4 KiB`)

## Primitive & Composite Encodings

| Type | Encoding |
|---|---|
| `bool` | `u8` (`0` = false, `1` = true; any other byte → `WireError.InvalidBool`) |
| `u8` / `i8` | 1 byte (two's complement for signed) |
| `u16` / `i16` | 2 bytes LE |
| `u32` / `i32` | 4 bytes LE |
| `u64` / `i64` | 8 bytes LE |
| `f32` / `f64` | IEEE 754 bits as `u32` / `u64` LE |
| `str` | `u32` LE UTF-8 byte length + raw UTF-8 bytes (validated; invalid → `WireError.InvalidUtf8`) |
| `bytes` | `u32` LE length + raw bytes |
| `Vec<T>` / `Set<T>` / `Map<K, V>` | `u32` LE element count + encoded items (or alternating key/value pairs) |
| `Option<T>` | `u8` tag (`0` = `None`, `1` = `Some` + encoded `T`; other → `WireError.InvalidTag`) |
| `Result<T, E>` (`fails { E }`) | `u8` tag (`0` = `Ok` + encoded `T`, `1` = `Err` + encoded `E`) |
| Enum / Error variant | `u32` LE discriminant tag + encoded payload fields in declaration order |
| Struct / Tuple | Encoded fields in declaration order (no field names or padding on wire) |
| `std.time.Duration` | `i64` LE nanoseconds |
| `std.time.Timestamp` | `i64` LE nanoseconds since Unix epoch |
| `std.time.Instant` | `u64` LE nanoseconds |
| `std.Uuid` | two `u64` **big-endian** halves (`hi`, `lo` = 16 bytes RFC 4122) |
| `std.url.Url` | encoded as `str` (`href()`); parsed via `std.url.parse` (failure → `WireError.InvalidValue`) |

## Decode Errors (`WireError`)

`Truncated`, `InvalidBool`, `InvalidUtf8`, `InvalidTag`, `TrailingBytes`, `InvalidValue`, `MaxDepth`.

Every Tier 2 entrypoint calls `expect_eof` after decoding inputs so trailing garbage fails cleanly with `STATUS_BAD_INPUT (1)`.

## 4 KiB Inline Scratch / Spill Dual Path

Implemented in `plasma_rt.finish_out`:
1. **Fast path (`bytes.len() <= out_buf.len()`, typically 4,096 B):** copies directly into caller scratch, sets `out_written = n`, `out_handle = 0`, returns `STATUS_OK (0)` in a single FFI crossing.
2. **Spill path (`bytes.len() > out_buf.len()`):** parks `Vec<u8>` in a `std.hot` handle, sets `out_written = n`, `out_handle = handle`, returns `STATUS_OK (0)`. The caller allocates exact capacity and calls `<pfx>_buf_drain(handle, dst)` (non-destructive if `dst` is too small) or `<pfx>_buf_free(handle)`.

Reverse callbacks (`Foreign -> Blood`) use the symmetric `create_spill` / `take_spill` / `finish_cb_in` path (`<pfx>_buf_create`).

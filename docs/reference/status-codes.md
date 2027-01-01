# Status Codes & Runtime Hooks

Authoritative definitions live in [`pkg/plasma_rt/lib.blood`](../../pkg/plasma_rt/lib.blood).

## Call Status Codes (`u32`)

Returned by Tier 2 wire entrypoints, async calls, and reverse foreign service callbacks:

| Constant | Value | Meaning |
|---|---:|---|
| `STATUS_OK` | `0` | Call succeeded (result in `out_buf` or `out_handle`) |
| `STATUS_BAD_INPUT` | `1` | Wire decode failed on input arguments |
| `STATUS_BAD_HANDLE` | `2` | Invalid or already-dropped object handle |
| `STATUS_ALLOC_FAILED` | `3` | Spill buffer or callback status allocation failed |
| `STATUS_REENTRANT` | `4` | Re-entrant call onto an object handle already checked out by an active call |
| `STATUS_CALLBACK_FAILED` | `5` | Foreign host service callback failed unexpectedly or panicked |
| `STATUS_CANCELLED` | `6` | Async task or stream cancelled via structured cancellation (`CancelSource`) |
| `STATUS_PENDING` | `7` | Non-blocking `async_poll` found the task still running |
| `STATUS_POISONED` | `8` | Object handle was poisoned by a Blood trap during an earlier mutating call |

## Stream Poll Codes (`u32`)

Returned by `<pfx>_stream_next` and `<pfx>_stream_try_next`:

| Constant | Value | Meaning |
|---|---:|---|
| `STREAM_POLL_EMPTY` | `0` | Queue is currently empty and stream is still open |
| `STREAM_POLL_ITEM` | `1` | Wire-encoded item frame popped into output buffer |
| `STREAM_POLL_CLOSED` | `2` | Stream closed and all buffered frames drained |
| `STREAM_POLL_ERROR` | `3` | Spill buffer allocation failed while marshaling an item frame |

## Object Handle Flag Bits (`u64`)

| Constant | Value | Meaning |
|---|---:|---|
| `OBJ_FLAG_DROPPED` | `1` | Handle has been dropped (`handle_drop*`) |
| `OBJ_FLAG_POISONED` | `2` | Handle poisoned by a prior trap inside a mutating or service call |
| `OBJ_FLAG_CB_UNIT` | `4` | Unit increment in bits `2..63` counting active foreign callbacks on this handle |

## Wire Protocol Version

| Constant | Value | Meaning |
|---|---:|---|
| `WIRE_VERSION` | `1` | Plasma Wire Format version (`PWF v1`) |

## Embedding Runtime Hooks

Runtime hooks stay target-scoped:

- **Native (prefixed by `--rt-prefix`, default `blood`):**
  - `int32_t <rt_prefix>_thread_enter(void)`
  - `void <rt_prefix>_thread_leave(void)`
  - `int32_t <rt_prefix>_last_trap_code(void)`
  - `const char *<rt_prefix>_last_trap_msg(void)`
  - `int32_t <rt_prefix>_cdylib_last_trap(void)`
- **WASM32 (instance-scoped exports):**
  - `blood_alloc(size, align)`
  - `blood_free(ptr, size)`
  - `__blood_last_trap_ptr()`
  - `blood_last_trap_code()`
  - On Blood `0.0.27+`, a trap permanently retires that `wasm32` instance (`__blood_last_trap_ptr()` stays readable; `blood_alloc`/`blood_free` and framed exports reject re-entry until the host instantiates a fresh module). See [WASM32 Traps and Instance Recovery](../targets/web-wasm.md#traps-and-instance-recovery).

## Per-Module Support Entrypoints

Every generated library also exports `<pfx>_abi_hash`, `<pfx>_wire_version`, `<pfx>_buf_drain`, `<pfx>_buf_free`, `<pfx>_buf_create`, `<pfx>_async_{cancel,await,poll,free}`, `<pfx>_stream_{next,try_next,close,free}`, and `<pfx>_watch_{next,try_next}`.

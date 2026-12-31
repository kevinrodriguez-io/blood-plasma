# Async Functions & Push Streams

Blood Plasma provides **zero-polling** async execution and bounded push-driven streams built strictly on Blood's `std.sys.Thread`, `std.tasks.PoolTasks`, `std.sync.Channel`, `WaitFlag`, and `std.hot`—with zero `std.Unsafe` in [`pkg/plasma_rt/async_rt.blood`](../../pkg/plasma_rt/async_rt.blood) or [`pkg/plasma_rt/stream.blood`](../../pkg/plasma_rt/stream.blood).

## 1. Async Functions (`@derive(plasma_rt.Async)`)

```blood
@derive(plasma_rt.Async)
pub fn fetch_quote_async(symbol: str, delay_ms: u64)
    -> str
    needs { std.tasks.Tasks }
    fails { LedgerError, std.tasks.Cancelled }
{ /* ... */ }
```

### Native Lifecycle
1. `<pfx>_<fn>_start(in_ptr, in_len)` spawns an OS worker thread and returns an opaque `u64` handle immediately (never blocking Swift `@MainActor` or Android UI threads).
2. `<pfx>_async_await(handle, ...)` shares the 1-shot `Shared<Channel<AsyncOutcome>>`, parks on `ch.recv()` (0% idle CPU), joins the worker thread, and frees the handle.
3. `<pfx>_async_poll(handle, ...)` returns `STATUS_PENDING (7)` if the task is still running.
4. `<pfx>_async_cancel(handle)` atomically signals `PlasmaCancel` (backed by `Shared<WaitFlag>`) without holding blocking locks, immediately waking `std.tasks.sleep`, channels, and `std.sys.Net`.
5. `<pfx>_async_free(handle)` releases an unawaited handle.

### WASM32 Execution
On single-threaded `wasm32-unknown-unknown`, `std.sys.Thread.spawn` returns `.Err`; `<sym>_start` runs inline and stores the result in the same 1-shot channel so `async_await` / `async_poll` behaves identically across runtimes.

### Host Cancellation Mapping
- **TypeScript:** `await mod.fetchQuoteAsync("BTC", 50n, { signal: controller.signal })`
- **Swift 6:** integrates with structured `Task` cancellation
- **Kotlin:** integrates with coroutine cancellation
- **Rust:** implements `Future` with proper `Drop` cancellation

## 2. Bounded Push Streams (`@derive(plasma_rt.Stream)`)

```blood
@derive(plasma_rt.Stream)
pub fn stream_ticks(
    symbol: str,
    count: u32,
    interval_ms: u64,
    sink: plasma_rt.StreamSink<Candle>,
) needs { std.tasks.Tasks } { /* ... */ }
```

- `sink.send(item)` wire-encodes `item`, applies bounded backpressure (default capacity `64` when `0` is passed), and wakes consumers parked in `<pfx>_stream_next`.
- `sink.try_send(item)` is non-blocking, returning `PushStatus.Pushed`, `PushStatus.Full`, or `PushStatus.Closed`.
- `sink.close()` wakes consumers with `STREAM_POLL_CLOSED (2)`.
- Consumer poll codes (see [Status Codes](../reference/status-codes.md)): `STREAM_POLL_EMPTY (0)`, `STREAM_POLL_ITEM (1)`, `STREAM_POLL_CLOSED (2)`, `STREAM_POLL_ERROR (3)`.
- Cross-thread traps on the producer worker drain buffered frames first and then surface the trap into caller TLS as `PlasmaTrapError`.

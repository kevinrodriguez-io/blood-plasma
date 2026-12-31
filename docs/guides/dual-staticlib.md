# Dual Staticlib Isolation (`--rt-prefix`)

Linking two Blood static libraries (for example, `ledger` and `pulse_core`) into a single native executable or iOS app collides on Blood's embedding runtime symbols (`blood_thread_enter`, `blood_thread_leave`, `blood_last_trap_code`, `blood_last_trap_msg`, `blood_cdylib_last_trap`).

## Solution: Match `--rt-prefix` on Both Commands

Pass the **exact same** ASCII C identifier (`[A-Za-z_][A-Za-z0-9_]*`) to both `plasma generate` (or `plasma pack apple`) and `blood build --emit staticlib`:

```sh
# Library A
./target/plasma generate examples/ledger/ledger.blood \
  --out target/dual_link/ledger_bindings --targets swift,c --rt-prefix ledger_rt \
  --blood-out examples/ledger/ledger_plasma_ffi.blood
blood build ledger --emit staticlib --rt-prefix ledger_rt -o target/dual_link/libledger_rt.a

# Library B
./target/plasma generate apps/pulse/core/pulse.blood \
  --out target/dual_link/pulse_bindings --targets swift,c --rt-prefix pulse_rt \
  --blood-out apps/pulse/core/pulse_plasma_ffi.blood
blood build pulse_core --emit staticlib --rt-prefix pulse_rt -o target/dual_link/libpulse_rt.a
```

Both generated C headers and Swift/Go/C#/Rust/Kotlin bindings call `<rt_prefix>_thread_enter`, `<rt_prefix>_thread_leave`, `<rt_prefix>_last_trap_code`, `<rt_prefix>_last_trap_msg`, and `<rt_prefix>_cdylib_last_trap` independently with zero symbol collisions.

In `plasma.toml`, set `rt_prefix` under `[pack.apple]`:

```toml
[pack.apple]
rt_prefix = "ledger_rt"
```

## Verification

[`scripts/verify_issue4.sh`](../../scripts/verify_issue4.sh) links both `ledger_rt` and `pulse_rt` staticlibs into a single Swift 6 binary ([`apps/pulse/tests/dual_staticlib_swift.swift`](../../apps/pulse/tests/dual_staticlib_swift.swift)) and verifies isolated ABI checks, traps, and thread lifecycle hooks.

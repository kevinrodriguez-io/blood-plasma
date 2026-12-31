# Pulse — 5-Runtime Proof of Fire (`pulse_core`)

![Pulse 5-runtime architecture overview](../../docs/assets/pulse-overview.svg)

One Blood core ([`core/pulse.blood`](core/pulse.blood)) driving five live runtimes simultaneously:

1. **Node.js WASM server** ([`server/server.ts`](server/server.ts)) — serves live board state & SSE updates
2. **Browser WASM client** ([`web/index.html`](web/index.html)) — runs `pulse_plasma.wasm` directly in the browser with zero bundler
3. **Swift 6 + SwiftUI view** ([`swift/PulseSwiftUIView.swift`](swift/PulseSwiftUIView.swift), [`swift/PulseSwiftClient.swift`](swift/PulseSwiftClient.swift)) — bound to `@Observable @MainActor PulseBoardStore`
4. **Kotlin / Jetpack Compose + JNI client** ([`kotlin/PulseComposeScreen.kt`](kotlin/PulseComposeScreen.kt), [`kotlin/PulseNative.java`](kotlin/PulseNative.java)) — bound to `PulseBoardStore`
5. **Rust native worker** ([`rust-worker/main.rs`](rust-worker/main.rs)) — claims & completes tasks over `libpulse_plasma`

## Run Locally

```sh
blood build pulse_core --emit cdylib -o target/libpulse_plasma.dylib   # .so on Linux
bash scripts/build_wasm.sh pulse_core target/pulse_plasma.wasm
sh apps/pulse/run_proof_of_fire.sh
```

Pass `--skip-build` to `run_proof_of_fire.sh` to re-run against existing binaries. Also see [`scripts/verify_issue4.sh`](../../scripts/verify_issue4.sh) for 16-thread stress tests, ASan/TSan, and dual-staticlib Swift linking (`ledger_rt` + `pulse_rt`).

import Foundation

final class SwiftAuditSink: AuditSink, @unchecked Sendable {
    var feeCalls: Int = 0
    var txCalls: Int = 0
    var failNext: Bool = false
    var bigReply: Bool = false

    func feeOverride(amountCents: Int64) -> Int64 {
        feeCalls += 1
        return amountCents / 50 // 2%
    }

    func onTx(owner: String, deltaCents: Int64) throws(LedgerError) -> String {
        txCalls += 1
        if failNext {
            throw .insufficientFunds(available: 42, requested: deltaCents)
        }
        if bigReply {
            return String(repeating: "S", count: 5200)
        }
        return "sw:\(owner):\(deltaCents)"
    }
}

@main
struct SwiftLiveTest {
    static func main() async throws {
        // 1. ABI fingerprint verification
        try LedgerPlasma.verifyABI()

        // 2. Tier 0 direct register calls
        precondition(addCents(a: 150, b: 275) == 425)
        precondition(feeBps(amountCents: 10_000, bps: 25) == 25)

        // 3. Tier 1 zero-copy blittable POD struct + slice
        let candles = [
            Candle(ts: 1, open: 10.0, close: 12.5),
            Candle(ts: 2, open: 12.5, close: 15.0),
        ]
        precondition(candleMid(c: candles[0]) == 11.25)
        precondition(sumCandles(candles: candles) == 5.0)

        // 4. Tier 2 string wire roundtrip
        precondition(greetOwner(name: "SwiftUI") == "Blood Plasma welcomes SwiftUI!")

        // 5. Stateful Blood object + Swift 6 typed throws(LedgerError)
        let ledger = try Ledger(owner: "Alice", initialCents: 1000)
        precondition(ledger.balance() == 1000)
        let afterDep = try ledger.deposit(amount: 500, memo: "payroll")
        precondition(afterDep == 1500)
        let afterWith = try ledger.withdraw(amount: 200, memo: "coffee")
        precondition(afterWith == 1300)

        var caughtInsufficient = false
        do {
            _ = try ledger.withdraw(amount: 5000, memo: "yacht")
        } catch let err {
            if err == .insufficientFunds(available: 1300, requested: 5000) {
                caughtInsufficient = true
            }
        }
        precondition(caughtInsufficient, "Expected typed LedgerError.insufficientFunds")

        let snap = ledger.snapshot()
        precondition(snap.owner == "Alice")
        precondition(snap.balanceCents == 1300)
        precondition(snap.notes == ["payroll", "coffee"])
        precondition(snap.lastMemo == "coffee")

        // 6. Spill-buffer path (> 4 KiB)
        let big = ledger.largeReport(repeats: 300)
        precondition(big.utf8.count > 6000)
        precondition(big.contains("[299] owner=Alice balance=1300"))

        // 7. Bidirectional foreign service (`needs { AuditSink }`) + Swift 6 typed throws
        let sink = SwiftAuditSink()
        let xfer = try auditedTransfer(owner: "Alice", amount: 1000, auditSink: sink)
        precondition(xfer == "sw:Alice:980|net=980|fee=20")
        precondition(sink.feeCalls == 1 && sink.txCalls == 1)

        sink.failNext = true
        var caughtCbErr = false
        do {
            _ = try auditedTransfer(owner: "Alice", amount: 1000, auditSink: sink)
        } catch let err {
            if err == .insufficientFunds(available: 42, requested: 980) {
                caughtCbErr = true
            }
        }
        precondition(caughtCbErr, "Expected Swift service typed LedgerError roundtrip")
        sink.failNext = false

        // Reverse spill (> 4 KiB) from Swift callback into Blood
        sink.bigReply = true
        let bigXfer = try auditedTransfer(owner: "Alice", amount: 1000, auditSink: sink)
        precondition(bigXfer.utf8.count > 5200 && bigXfer.hasSuffix("|net=980|fee=20"))
        sink.bigReply = false

        // Rollback when audited deposit fails inside Swift callback
        sink.failNext = true
        var caughtDepErr = false
        do {
            _ = try ledger.depositAudited(amount: 600, memo: "blocked", auditSink: sink)
        } catch {
            caughtDepErr = true
        }
        precondition(caughtDepErr)
        precondition(ledger.balance() == 1300)
        sink.failNext = false

        // 8. SwiftUI @Observable @MainActor LedgerStore + zero-polling push notifications
        #if canImport(Observation)
        if #available(macOS 14.0, *) {
            let store = await MainActor.run {
                let s = LedgerStore(core: ledger)
                precondition(s.state.balanceCents == 1300)
                precondition(s.revision == 0)
                let nextBal = try! s.deposit(amount: 700, memo: "bonus")
                precondition(nextBal == 2000)
                precondition(s.state.balanceCents == 2000)
                precondition(s.state.lastMemo == "bonus")
                precondition(s.revision == 1)

                let audRes = try! s.depositAudited(amount: 250, memo: "sw-audit", auditSink: sink)
                precondition(audRes == "sw:Alice:250|bal=2250")
                precondition(s.state.balanceCents == 2250)
                precondition(s.state.lastMemo == "sw-audit")
                precondition(s.revision == 2)
                return s
            }

            // Direct background mutation on `core` push-wakes `@MainActor` LedgerStore with 0% polling!
            _ = try ledger.deposit(amount: 100, memo: "push-bg")
            for _ in 0..<100 {
                let bal = await MainActor.run { store.state.balanceCents }
                if bal == 2350 { break }
                try await Task.sleep(nanoseconds: 5_000_000)
            }
            await MainActor.run {
                precondition(store.state.balanceCents == 2350, "Expected push update on LedgerStore")
                precondition(store.state.lastMemo == "push-bg")
                store.stopObserving()
            }
        }
        #else
        _ = try ledger.deposit(amount: 1050, memo: "no-obs-sync")
        #endif

        // 9. Zero-polling Swift async/await, typed async errors, and Task cancellation (10s -> < 2s)
        let quote = try await fetchQuoteAsync(symbol: "BTC", delayMs: 5)
        precondition(quote == "QUOTE:BTC@5ms")

        var caughtAsyncInvalid = false
        do {
            _ = try await fetchQuoteAsync(symbol: "", delayMs: 0)
        } catch let err as LedgerError where err == .invalidAmount {
            caughtAsyncInvalid = true
        }
        precondition(caughtAsyncInvalid, "Expected LedgerError.invalidAmount from async fetch")

        let cancelStart = ContinuousClock.now
        let slowTask = Task { try await fetchQuoteAsync(symbol: "SLOW", delayMs: 10_000) }
        try await Task.sleep(nanoseconds: 25_000_000)
        slowTask.cancel()
        var caughtCancel = false
        do {
            _ = try await slowTask.value
        } catch is CancellationError {
            caughtCancel = true
        }
        precondition(caughtCancel, "Expected CancellationError when Swift Task is cancelled")
        precondition(cancelStart.duration(to: .now) < .seconds(2), "Structured cancellation took too long")

        // 10. Bounded push AsyncStream (capacity=2, count=5 -> real backpressure) + drop-while-in-flight
        var ticks: [Candle] = []
        for await c in streamTicks(symbol: "BTC", count: 5, intervalMs: 0, capacity: 2) {
            ticks.append(c)
        }
        precondition(ticks.count == 5 && ticks[0].ts == 1 && ticks[4].ts == 5)

        let dropStart = ContinuousClock.now
        var seenLong = 0
        for await c in streamTicks(symbol: "LONG", count: 1000, intervalMs: 50, capacity: 2) {
            seenLong += 1
            if c.ts >= 2 { break }
        }
        precondition(seenLong == 2)
        precondition(dropStart.duration(to: .now) < .seconds(2), "Early stream break took too long")

        // 11. Lazy `eventsStream()` dropped un-iterated leaks zero GCD threads/WatchHandles,
        // and when iterated wakes immediately on mutation
        do {
            let _unusedEvents = ledger.eventsStream()
            _ = _unusedEvents
        }
        let evTask = Task { () -> [Int64] in
            var balances: [Int64] = []
            for await snap in ledger.eventsStream() {
                balances.append(snap.balanceCents)
                if balances.count >= 2 { break }
            }
            return balances
        }
        try await Task.sleep(nanoseconds: 20_000_000)
        _ = try ledger.deposit(amount: 50, memo: "stream-event")
        let evBalances = await evTask.value
        precondition(evBalances == [2350, 2400], "Unexpected eventsStream balances: \(evBalances)")

        // 12. Intentional Blood traps surface as catchable PlasmaTrapError (never silent 0 or crash)
        let threadGuard = PlasmaThreadGuard()
        var caughtOv = false
        do {
            _ = try tryAddCents(a: Int64.max, b: 1)
        } catch let trap {
            precondition(trap.code != 0)
            precondition(trap.message.contains("integer_overflow"), "unexpected trap: \(trap)")
            caughtOv = true
        }
        precondition(caughtOv, "Expected PlasmaTrapError on integer_overflow")

        var caughtReq = false
        do {
            _ = try tryCheckedPositive(n: 0)
        } catch let trap {
            precondition(trap.code != 0)
            precondition(trap.message.contains("requires_violation"), "unexpected trap: \(trap)")
            caughtReq = true
        }
        precondition(caughtReq, "Expected PlasmaTrapError on requires_violation")
        let okPos = try tryCheckedPositive(n: 11)
        precondition(okPos == 11)

        var caughtBc = false
        do {
            _ = try ledger.tryNoteAt(idx: 999)
        } catch let trap as PlasmaTrapError {
            precondition(trap.code != 0)
            precondition(trap.message.contains("bounds_check"), "unexpected trap: \(trap)")
            caughtBc = true
        }
        precondition(caughtBc, "Expected PlasmaTrapError on bounds_check")
        let okNote = try ledger.tryNoteAt(idx: 0)
        precondition(okNote == "payroll")
        precondition(LedgerPlasma.lastTrap() == nil)

        // Cross-thread async worker trap propagates cleanly as PlasmaTrapError
        var caughtAsyncTrap = false
        do {
            _ = try await fetchQuoteAsync(symbol: "__TRAP__", delayMs: 0)
        } catch let trap as PlasmaTrapError {
            precondition(trap.code == 1 && trap.message.contains("integer_overflow"), "unexpected async trap: \(trap)")
            caughtAsyncTrap = true
        }
        precondition(caughtAsyncTrap, "Expected PlasmaTrapError from trapped async worker")

        // Cross-thread StreamSink worker trap yields buffered items first, then throws PlasmaTrapError via tryStreamTicks
        var trapStreamTs: [Int64] = []
        var caughtStreamTrap = false
        do {
            for try await c in tryStreamTicks(symbol: "__TRAP__", count: 2, intervalMs: 0, capacity: 4) {
                trapStreamTs.append(c.ts)
            }
        } catch let trap as PlasmaTrapError {
            precondition(trap.code == 1 && trap.message.contains("integer_overflow"), "unexpected stream trap: \(trap)")
            caughtStreamTrap = true
        }
        precondition(trapStreamTs == [1, 2], "Expected buffered items before stream trap, got \(trapStreamTs)")
        precondition(caughtStreamTrap, "Expected PlasmaTrapError from trapped stream producer")

        // Service-method mutating trap poisons handle -> status 8 (NOT status 4) + clean close()
        let doomedSvc = try Ledger.tryCreate(owner: "DoomedSvc", initialCents: 100)
        var caughtSvcTrap = false
        do {
            _ = try doomedSvc.tryDepositAudited(amount: Int64.max, memo: "ov", auditSink: sink)
        } catch let trap as PlasmaTrapError {
            precondition(trap.code == 1 && trap.message.contains("integer_overflow"))
            caughtSvcTrap = true
        }
        precondition(caughtSvcTrap, "Expected PlasmaTrapError on depositAudited overflow")

        var caughtPoison = false
        do {
            _ = try doomedSvc.tryNoteAt(idx: 0)
        } catch PlasmaRuntimeError.ffiStatus(8) {
            caughtPoison = true
        }
        precondition(caughtPoison, "Expected PlasmaRuntimeError.ffiStatus(8) on poisoned Ledger handle")
        doomedSvc.close()

        // Nested guard + explicit unregister + re-entry must never double-leave
        let nestedGuard = PlasmaThreadGuard()
        let ok5 = try tryCheckedPositive(n: 5)
        precondition(ok5 == 5)
        nestedGuard.leave()
        threadGuard.leave()
        LedgerPlasma.unregisterCurrentThread()
        let ok6 = try tryCheckedPositive(n: 6)
        precondition(ok6 == 6)

        ledger.close()
        print("PASS: Swift 6 + SwiftUI @Observable live test (with services, async/cancel, push streams, @Observable push & trap firewall)!")
    }
}

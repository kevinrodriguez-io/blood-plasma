import Foundation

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

        // 7. SwiftUI @Observable @MainActor LedgerStore
        if #available(macOS 14.0, *) {
            await MainActor.run {
                let store = LedgerStore(core: ledger)
                precondition(store.state.balanceCents == 1300)
                precondition(store.revision == 0)
                let nextBal = try! store.deposit(amount: 700, memo: "bonus")
                precondition(nextBal == 2000)
                precondition(store.state.balanceCents == 2000)
                precondition(store.state.lastMemo == "bonus")
                precondition(store.revision == 1)
            }
        }

        ledger.close()
        print("PASS: Swift 6 + SwiftUI @Observable live test against Blood arm64 dylib!")
    }
}

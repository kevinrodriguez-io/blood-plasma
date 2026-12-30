import Foundation
import LedgerPlasma
import PulsePlasma

private final class DualErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var errs: [String] = []
    func record(_ s: String) { lock.lock(); errs.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return errs }
}

@main
struct DualStaticlibSwiftApp {
    static func main() throws {
        // 1. Both independent Blood runtimes (--rt-prefix ledger_rt and --rt-prefix pulse_rt) verify cleanly
        try LedgerPlasma.verifyABI()
        try PulsePlasma.verifyABI()

        // 2. Exercise both staticlibs side by side in the same Swift binary
        let ledger = try Ledger.tryCreate(owner: "DualLink", initialCents: 1000)
        let board = try PulseBoard.tryCreate(name: "DualLinkBoard")
        let dep0 = try ledger.tryDeposit(amount: 250, memo: "init")
        precondition(dep0 == 1250)
        let t0 = try board.tryAddTask(title: "Link two staticlibs", urgency: 10, impact: 10)
        precondition(t0.priority == 100)

        // 3. Hammer BOTH Blood runtimes simultaneously across 16 Swift OS threads
        let numThreads = 16
        let iters = 15
        let startGate = DispatchSemaphore(value: 0)
        let doneGroup = DispatchGroup()
        let errs = DualErrorBox()

        for tid in 0..<numThreads {
            doneGroup.enter()
            let th = Thread {
                defer { doneGroup.leave() }
                startGate.wait()
                do {
                    for i in 0..<iters {
                        _ = try ledger.tryDeposit(amount: 10, memo: "t\(tid)-\(i)")
                        _ = try board.tryAddTask(title: "dual-\(tid)-\(i)", urgency: 8, impact: 7)
                    }
                } catch {
                    errs.record("thread \(tid): \(error)")
                }
            }
            th.start()
        }
        for _ in 0..<numThreads { startGate.signal() }
        doneGroup.wait()

        precondition(errs.all.isEmpty, "Concurrent dual-staticlib errors: \(errs.all)")
        let expectedDeposits = Int64(numThreads * iters)
        precondition(ledger.balance() == 1250 + expectedDeposits * 10)
        precondition(board.taskCount() == UInt64(1 + numThreads * iters))

        // 4. Prove complete TLS & trap isolation: trapping inside ledger_rt does NOT affect pulse_rt!
        var caughtOv = false
        do {
            _ = try tryAddCents(a: Int64.max, b: 1)
        } catch let trap {
            precondition(trap.code != 0 && trap.message.contains("integer_overflow"))
            // Pulse runtime's isolated TLS trap state is completely untouched!
            precondition(PulsePlasma.lastTrap() == nil, "pulse_rt trap state leaked from ledger_rt!")
            caughtOv = true
        }
        precondition(caughtOv, "Expected LedgerPlasma.TrapError on integer_overflow")

        var caughtReq = false
        do {
            _ = try tryCheckedPositive(n: 0)
        } catch let trap {
            precondition(trap.code != 0 && trap.message.contains("requires_violation"))
            precondition(PulsePlasma.lastTrap() == nil)
            caughtReq = true
        }
        precondition(caughtReq, "Expected LedgerPlasma.TrapError on requires_violation")

        var caughtBc = false
        do {
            _ = try ledger.tryNoteAt(idx: 99999)
        } catch let trap as LedgerPlasma.TrapError {
            precondition(trap.code != 0 && trap.message.contains("bounds_check"))
            precondition(PulsePlasma.lastTrap() == nil)
            caughtBc = true
        }
        precondition(caughtBc, "Expected LedgerPlasma.TrapError on bounds_check")

        // Verify both runtimes recover cleanly after traps
        let firstNote = try ledger.tryNoteAt(idx: 0)
        precondition(firstNote == "init")
        precondition(LedgerPlasma.lastTrap() == nil)
        precondition(PulsePlasma.lastTrap() == nil)

        // 5. Prove REVERSE TLS & trap isolation: trapping inside pulse_rt does NOT affect ledger_rt!
        var caughtPulseReq = false
        do {
            _ = try tryCheckedUrgency(urgency: 0)
        } catch let trap {
            precondition(trap.code == 5 && trap.message.contains("requires_violation"), "unexpected pulse trap: \(trap)")
            precondition(PulsePlasma.lastTrap()?.code == 5)
            // Ledger runtime's isolated TLS trap state is completely untouched!
            precondition(LedgerPlasma.lastTrap() == nil, "ledger_rt trap state leaked from pulse_rt!")
            caughtPulseReq = true
        }
        precondition(caughtPulseReq, "Expected PulsePlasma.TrapError on checkedUrgency(0)")

        let okUrg = try tryCheckedUrgency(urgency: 7)
        precondition(okUrg == 7)
        precondition(PulsePlasma.lastTrap() == nil)
        precondition(LedgerPlasma.lastTrap() == nil)

        let prio = try tryPriorityScore(urgency: 9, impact: 9)
        precondition(prio == 90)

        ledger.close()
        board.close()
        print("PASS: Dual-staticlib Swift binary (--rt-prefix ledger_rt + --rt-prefix pulse_rt) linked & verified with 16-thread concurrency and bidirectional isolated trap firewalls!")
    }
}

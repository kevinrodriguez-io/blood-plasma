import Foundation

private final class AtomicCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var val: Int = 0
    func increment() { lock.lock(); val += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return val }
}

private final class ErrorBox: @unchecked Sendable {
    private let lock = NSLock()
    private var errors: [String] = []
    func record(_ msg: String) { lock.lock(); errors.append(msg); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return errors }
}

@main
struct SwiftPulse16ThreadStress {
    static func main() throws {
        try PulsePlasma.verifyABI()
        let board = try PulseBoard.tryCreate(name: "Swift16ThreadStress")

        let waves = 2
        let numThreads = 16
        let itersPerThread = 25
        let claimed = AtomicCounter()
        let completed = AtomicCounter()
        let errs = ErrorBox()

        for wave in 0..<waves {
            let startGate = DispatchSemaphore(value: 0)
            let doneGroup = DispatchGroup()

            for tid in 0..<numThreads {
                doneGroup.enter()
                let thread = Thread {
                    defer { doneGroup.leave() }
                    startGate.wait()
                    let samples = [
                        MetricSample(tsMs: Int64(tid), latencyUs: 40.0, load: 1.0),
                        MetricSample(tsMs: Int64(tid + 1), latencyUs: 80.0, load: 3.0),
                    ]
                    do {
                        for i in 0..<itersPerThread {
                            let item = try board.tryAddTask(
                                title: "swift-w\(wave)-t\(tid)-i\(i)",
                                urgency: UInt32((i % 10) + 1),
                                impact: UInt32(((tid + i) % 10) + 1)
                            )
                            if item.id == 0 {
                                errs.record("zero id returned")
                                return
                            }
                            if i % 5 == 0 {
                                let snap = try board.trySnapshot()
                                if snap.revision < 2 {
                                    errs.record("bad revision \(snap.revision)")
                                    return
                                }
                            }
                            let cnt = try board.tryTaskCount()
                            if cnt == 0 {
                                errs.record("zero taskCount")
                                return
                            }
                            let avg = try trySummarizeSamples(samples: samples)
                            if abs(avg - 70.0) > 1e-9 {
                                errs.record("bad avg \(avg)")
                                return
                            }
                            if i % 4 == 0 {
                                if let c = try board.tryClaimNext(workerName: "swift-worker-\(tid)") {
                                    claimed.increment()
                                    _ = try board.tryCompleteTask(id: c.id, latencyUs: 33.5)
                                    completed.increment()
                                }
                            }
                        }
                    } catch {
                        errs.record("wave \(wave) thread \(tid): \(error)")
                    }
                }
                thread.start()
            }

            // Release all 16 OS threads simultaneously (each exits at end of wave, firing pthread TLS destructor)
            for _ in 0..<numThreads { startGate.signal() }
            doneGroup.wait()
        }

        precondition(errs.all.isEmpty, "Worker errors: \(errs.all)")
        let expectedTasks = UInt64(waves * numThreads * itersPerThread)
        precondition(board.taskCount() == expectedTasks, "Expected \(expectedTasks) tasks, got \(board.taskCount())")
        let snap = board.snapshot()
        precondition(UInt64(snap.tasks.count) == expectedTasks)
        var seen = Set<UInt64>()
        for t in snap.tasks { seen.insert(t.id) }
        precondition(UInt64(seen.count) == expectedTasks, "Duplicate task IDs detected")
        precondition(claimed.value > 0 && claimed.value == completed.value)
        precondition(PulsePlasma.lastTrap() == nil)
        board.close()
        print("PASS: Swift 6 16-thread PulseBoard stress (\(waves) waves x \(numThreads) OS threads = \(expectedTasks) tasks, \(completed.value) completed, clean thread teardown)!")
    }
}

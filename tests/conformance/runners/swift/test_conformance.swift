import Foundation
#if canImport(Dispatch)
import Dispatch
#endif
import CConformancePlasma

@main
struct SwiftConformanceTest {
    static func main() throws {
        // 1. ABI verification + mismatch rejection
        try ConformancePlasma.verifyABI()
        precondition(conformance_abi_hash() == ConformancePlasma.expectedAbiHash)
        precondition(conformance_abi_hash() != (ConformancePlasma.expectedAbiHash ^ 1))

        // 2. All numeric extremes & IEEE-754 specials
        precondition(echoBool(v: true) == true)
        precondition(echoBool(v: false) == false)
        precondition(echoI8(v: Int8.min) == Int8.min)
        precondition(echoI8(v: Int8.max) == Int8.max)
        precondition(echoU8(v: UInt8.max) == UInt8.max)
        precondition(echoI16(v: Int16.min) == Int16.min)
        precondition(echoU16(v: UInt16.max) == UInt16.max)
        precondition(echoI32(v: Int32.min) == Int32.min)
        precondition(echoU32(v: UInt32.max) == UInt32.max)
        precondition(echoI64(v: Int64.min) == Int64.min)
        precondition(echoI64(v: Int64.max) == Int64.max)
        precondition(echoU64(v: UInt64.max) == UInt64.max)
        precondition(echoPriority(p: .critical) == .critical)

        precondition(echoF32(v: Float.nan).isNaN)
        precondition(echoF32(v: Float.infinity) == Float.infinity)
        precondition(echoF32(v: -Float.infinity) == -Float.infinity)
        let neg0F32 = Float(bitPattern: 0x8000_0000)
        let subF32 = Float(bitPattern: 0x0000_0001)
        precondition(f32Bits(v: neg0F32) == 0x8000_0000)
        precondition(f32Bits(v: subF32) == 0x0000_0001)
        precondition(echoF32(v: neg0F32).bitPattern == 0x8000_0000)

        precondition(echoF64(v: Double.nan).isNaN)
        precondition(echoF64(v: Double.infinity) == Double.infinity)
        precondition(echoF64(v: -Double.infinity) == -Double.infinity)
        let neg0F64 = Double(bitPattern: 0x8000_0000_0000_0000)
        let subF64 = Double(bitPattern: 0x0000_0000_0000_0001)
        precondition(f64Bits(v: neg0F64) == 0x8000_0000_0000_0000)
        precondition(f64Bits(v: subF64) == 0x0000_0000_0000_0001)

        // Tier 1 Blittable POD + nested @align(16) slice + multi-slice
        let ex = NumericExtremes(
            vI8: Int8.min,
            vU8: UInt8.max,
            vI16: Int16.min,
            vU16: UInt16.max,
            vI32: Int32.min,
            vU32: UInt32.max,
            vI64: Int64.min,
            vU64: UInt64.max,
            vF32: neg0F32,
            vF64: subF64,
            priority: .high
        )
        let ex2 = echoExtremes(x: ex)
        precondition(ex2.vI64 == Int64.min && ex2.vU64 == UInt64.max)
        precondition(ex2.vF32.bitPattern == 0x8000_0000)
        precondition(ex2.vF64.bitPattern == 0x0000_0000_0000_0001)
        precondition(ex2.priority == .high)

        let padded = [
            OuterPadded(tag: 3, inner: Aligned16(id: 1, weight: 10.5)),
            OuterPadded(tag: 7, inner: Aligned16(id: 2, weight: 20.25)),
        ]
        precondition(abs(sumOuterPadded(xs: padded) - 40.75) < 1e-12)
        precondition(abs(dotF64Slices(a: [1.0, 2.0, 3.0], b: [4.0, 5.0, 6.0]) - 32.0) < 1e-12)

        // 3. Unicode stress + NUL-bearing bytes + 64 KiB+ spill
        precondition(echoStr(s: "") == "")
        let uni = "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\u{0301} 血液プラズマ"
        precondition(echoStr(s: uni) == uni)
        precondition(strByteLen(s: uni) == UInt64(uni.utf8.count))

        let nulBytes = Data([0, 65, 0, 255, 0, 127, 0])
        precondition(echoBytes(data: nulBytes) == nulBytes)

        let spill = makeSpillStr(byteLen: 70_000, fillAscii: 83) // 'S'
        precondition(spill.utf8.count == 70_000 && spill.first == "S" && spill.last == "S")
        precondition(echoStr(s: spill) == spill)

        // 4. Deeply nested Option<Vec<Map<str, PayloadEnum>>> & typed throws
        let emptyEnv = NestedEnvelope(data: nil, memo: nil, flag: false)
        precondition(echoEnvelope(env: emptyEnv) == emptyEnv)

        let map: [String: PayloadEnum] = [
            "empty": .empty,
            "pair": .intPair(lo: Int64.min, hi: UInt64.max),
            "flt": .floatSpecial(f32v: Float.nan, f64v: neg0F64),
            "blob": .textBlob(text: uni, bytes: nulBytes),
            "nested": .nested(
                leaf: InnerLeaf(label: "sw:\(uni)", weight: -3.5, raw: nulBytes),
                priority: .critical
            ),
        ]
        let env = NestedEnvelope(data: [map], memo: uni, flag: true)
        let envOut = echoEnvelope(env: env)
        precondition(envOut.flag && envOut.memo == uni && envOut.data?.count == 1)
        let rm = envOut.data![0]
        precondition(rm["empty"] == .empty)
        precondition(rm["pair"] == .intPair(lo: Int64.min, hi: UInt64.max))
        if case let .floatSpecial(f32v, f64v) = rm["flt"] {
            precondition(f32v.isNaN && f64v.bitPattern == 0x8000_0000_0000_0000)
        } else {
            preconditionFailure("Expected .floatSpecial")
        }
        precondition(rm["blob"] == .textBlob(text: uni, bytes: nulBytes))
        if case let .nested(leaf, priority) = rm["nested"] {
            precondition(priority == .critical && leaf.label == "sw:\(uni)" && leaf.weight == -3.5 && leaf.raw == nulBytes)
        } else {
            preconditionFailure("Expected .nested")
        }

        let vk = try validateKey(key: "sw", value: 12)
        precondition(vk == "sw=12")
        var sawEmpty = false, sawNeg = false, sawOvf = false
        do { _ = try validateKey(key: "", value: 1) } catch let e { sawEmpty = (e == .emptyKey) }
        do { _ = try validateKey(key: "k", value: -5) } catch let e { sawNeg = (e == .negativeInput(value: -5)) }
        do { _ = try validateKey(key: "k", value: 2_000_000) } catch let e {
            if case .overflow = e { sawOvf = true }
        }
        precondition(sawEmpty && sawNeg && sawOvf)

        // 5. Object lifecycle: cross-thread handoff, 4-thread parallel handles, double-close, use-after-close, leak loop
        let ctr = try StressCounter(name: "swift", initial: 10)
        let serialGroup = DispatchGroup()
        let q1 = DispatchQueue(label: "plasma.conformance.handoff1")
        let q2 = DispatchQueue(label: "plasma.conformance.handoff2")
        q1.async(group: serialGroup) {
            for _ in 0..<500 { _ = ctr.add(delta: 1) }
        }
        serialGroup.wait()
        q2.async(group: serialGroup) {
            for _ in 0..<500 { _ = ctr.add(delta: 1) }
        }
        serialGroup.wait()
        precondition(ctr.value() == 1010)
        precondition(ctr.label() == "swift:1010")
        // Concurrent same-handle mutation + reads: 4 threads x 250 add(1) on shared handle
        let sharedGroup = DispatchGroup()
        let sharedQ = DispatchQueue(label: "plasma.conformance.shared", attributes: .concurrent)
        for _ in 0..<4 {
            sharedQ.async(group: sharedGroup) {
                for i in 0..<250 {
                    _ = ctr.add(delta: 1)
                    if (i & 31) == 0 { _ = ctr.value() }
                }
            }
        }
        sharedGroup.wait()
        precondition(ctr.value() == 2010)
        precondition(ctr.appendNote(note: uni) == 1)
        precondition(ctr.notes() == [uni])

        let group = DispatchGroup()
        let queue = DispatchQueue(label: "plasma.conformance", attributes: .concurrent)
        for tid in 0..<4 {
            queue.async(group: group) {
                let local = try! StressCounter(name: "swift-\(tid)", initial: Int64(tid * 100))
                for _ in 0..<250 { _ = local.add(delta: 1) }
                precondition(local.value() == Int64(tid * 100 + 250))
                precondition(local.label() == "swift-\(tid):\(tid * 100 + 250)")
                precondition(echoStr(s: uni) == uni)
                let sp = makeSpillStr(byteLen: 5_000, fillAscii: UInt8(65 + tid))
                precondition(sp.utf8.count == 5_000)
                local.close()
            }
        }
        group.wait()

        let rawBeforeClose = ctr.rawHandle
        ctr.close()
        ctr.close() // double-close safe no-op

        // Use-after-close returns PLASMA_STATUS_BAD_HANDLE (2) cleanly
        var scratch = [UInt8](repeating: 0, count: 64)
        var written: UInt64 = 0
        var spillH: UInt64 = 0
        let uacStatus = scratch.withUnsafeMutableBufferPointer { buf in
            conformance_stress_counter_label(rawBeforeClose, nil, 0, buf.baseAddress, buf.count, &written, &spillH)
        }
        precondition(uacStatus == PLASMA_STATUS_BAD_HANDLE && spillH == 0)

        for i in 0..<1000 {
            let tmp = try StressCounter(name: "leak", initial: Int64(i))
            precondition(tmp.add(delta: 1) == Int64(i + 1))
            tmp.close()
        }

        // 6. Blood trap propagation & clean recovery
        precondition(conformance_trigger_trap_direct(0) == 42)
        precondition(blood_last_trap_code() == 0)
        _ = conformance_trigger_trap_direct(1)
        precondition(blood_last_trap_code() != 0)
        precondition(conformance_trigger_trap_direct(0) == 42)
        precondition(blood_last_trap_code() == 0)
        precondition(triggerTrapWire(kind: 0, tag: "recovered") == "ok:recovered")

        print("PASS: Swift 6 universal conformance suite!")
    }
}

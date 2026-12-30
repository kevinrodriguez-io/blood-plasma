package blood.conformance

import kotlin.math.abs

private fun checkCond(cond: Boolean, msg: String) {
    if (!cond) throw AssertionError("Kotlin conformance failed: $msg")
}

fun main(args: Array<String>) {
    require(args.isNotEmpty()) { "Pass path to libconformance_jni shared library" }
    System.load(args[0])
    ConformancePlasma.verifyAbi()
    checkCond(ConformanceNative.abiHash().toULong() != (ConformancePlasma.EXPECTED_ABI_HASH xor 1uL), "abi mismatch check")

    // 1. Numeric extremes & IEEE-754 specials
    checkCond(echoBool(true) && !echoBool(false), "echoBool")
    checkCond(echoI8(Byte.MIN_VALUE) == Byte.MIN_VALUE && echoI8(Byte.MAX_VALUE) == Byte.MAX_VALUE, "echoI8")
    checkCond(echoU8(UByte.MAX_VALUE) == UByte.MAX_VALUE, "echoU8")
    checkCond(echoI16(Short.MIN_VALUE) == Short.MIN_VALUE && echoU16(UShort.MAX_VALUE) == UShort.MAX_VALUE, "echoI16/U16")
    checkCond(echoI32(Int.MIN_VALUE) == Int.MIN_VALUE && echoU32(UInt.MAX_VALUE) == UInt.MAX_VALUE, "echoI32/U32")
    checkCond(echoI64(Long.MIN_VALUE) == Long.MIN_VALUE && echoI64(Long.MAX_VALUE) == Long.MAX_VALUE, "echoI64")
    checkCond(echoU64(ULong.MAX_VALUE) == ULong.MAX_VALUE, "echoU64")
    checkCond(echoPriority(Priority.CRITICAL) == Priority.CRITICAL, "echoPriority")

    checkCond(echoF32(Float.NaN).isNaN(), "f32 NaN")
    checkCond(echoF32(Float.POSITIVE_INFINITY) == Float.POSITIVE_INFINITY, "f32 +Inf")
    checkCond(echoF32(Float.NEGATIVE_INFINITY) == Float.NEGATIVE_INFINITY, "f32 -Inf")
    val neg0F32 = java.lang.Float.intBitsToFloat(0x80000000.toInt())
    val subF32 = java.lang.Float.intBitsToFloat(1)
    checkCond(f32Bits(neg0F32) == 0x80000000u, "f32 -0.0 bits")
    checkCond(f32Bits(subF32) == 1u, "f32 subnormal bits")

    checkCond(echoF64(Double.NaN).isNaN(), "f64 NaN")
    checkCond(echoF64(Double.POSITIVE_INFINITY) == Double.POSITIVE_INFINITY, "f64 +Inf")
    checkCond(echoF64(Double.NEGATIVE_INFINITY) == Double.NEGATIVE_INFINITY, "f64 -Inf")
    val neg0F64 = java.lang.Double.longBitsToDouble(Long.MIN_VALUE)
    val subF64 = java.lang.Double.longBitsToDouble(1L)
    checkCond(f64Bits(neg0F64) == 0x8000000000000000uL, "f64 -0.0 bits")
    checkCond(f64Bits(subF64) == 1uL, "f64 subnormal bits")

    // Tier 1 Blittable POD + nested @align(16) slice + multi-slice
    val ex = NumericExtremes(
        vI8 = Byte.MIN_VALUE,
        vU8 = UByte.MAX_VALUE,
        vI16 = Short.MIN_VALUE,
        vU16 = UShort.MAX_VALUE,
        vI32 = Int.MIN_VALUE,
        vU32 = UInt.MAX_VALUE,
        vI64 = Long.MIN_VALUE,
        vU64 = ULong.MAX_VALUE,
        vF32 = neg0F32,
        vF64 = subF64,
        priority = Priority.HIGH,
    )
    val ex2 = echoExtremes(ex)
    checkCond(ex2.vI64 == Long.MIN_VALUE && ex2.vU64 == ULong.MAX_VALUE && ex2.priority == Priority.HIGH, "echoExtremes")
    checkCond(java.lang.Float.floatToRawIntBits(ex2.vF32) == 0x80000000.toInt(), "echoExtremes f32")
    checkCond(java.lang.Double.doubleToRawLongBits(ex2.vF64) == 1L, "echoExtremes f64")

    val padded = listOf(
        OuterPadded(tag = 3u, inner = Aligned16(id = 1uL, weight = 10.5)),
        OuterPadded(tag = 7u, inner = Aligned16(id = 2uL, weight = 20.25)),
    )
    checkCond(abs(sumOuterPadded(padded) - 40.75) < 1e-12, "sumOuterPadded")
    checkCond(abs(dotF64Slices(listOf(1.0, 2.0, 3.0), listOf(4.0, 5.0, 6.0)) - 32.0) < 1e-12, "dotF64Slices")

    // 2. Unicode + NUL-bearing bytes + 70 KiB spill
    checkCond(echoStr("") == "", "empty str")
    val uni = "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\u0301 血液プラズマ"
    checkCond(echoStr(uni) == uni, "unicode str")
    checkCond(strByteLen(uni) == uni.toByteArray(Charsets.UTF_8).size.toULong(), "unicode byte len")

    val nulBytes = byteArrayOf(0, 65, 0, -1, 0, 127, 0)
    checkCond(echoBytes(nulBytes).contentEquals(nulBytes), "nul bytes")

    val spill = makeSpillStr(70000u, 'K'.code.toUByte())
    checkCond(spill.length == 70000 && spill.first() == 'K' && spill.last() == 'K', "spill str")
    checkCond(echoStr(spill) == spill, "spill roundtrip")

    // 3. Deeply nested Option<Vec<Map<str, PayloadEnum>>> & typed sealed exceptions
    val emptyOut = echoEnvelope(NestedEnvelope(data = null, memo = null, flag = false))
    checkCond(emptyOut.data == null && emptyOut.memo == null && !emptyOut.flag, "empty envelope")

    val env = NestedEnvelope(
        data = listOf(
            mapOf(
                "empty" to PayloadEnum.Empty,
                "pair" to PayloadEnum.IntPair(lo = Long.MIN_VALUE, hi = ULong.MAX_VALUE),
                "flt" to PayloadEnum.FloatSpecial(f32v = Float.NaN, f64v = neg0F64),
                "blob" to PayloadEnum.TextBlob(text = uni, bytes = nulBytes),
                "nested" to PayloadEnum.Nested(
                    leaf = InnerLeaf(label = "kt:$uni", weight = -3.5, raw = nulBytes),
                    priority = Priority.CRITICAL,
                ),
            )
        ),
        memo = uni,
        flag = true,
    )
    val envOut = echoEnvelope(env)
    checkCond(envOut.flag && envOut.memo == uni && envOut.data?.size == 1, "nested envelope")
    val rm = envOut.data!![0]
    checkCond(rm["empty"] == PayloadEnum.Empty, "empty variant")
    checkCond(rm["pair"] == PayloadEnum.IntPair(Long.MIN_VALUE, ULong.MAX_VALUE), "pair variant")
    val flt = rm["flt"] as PayloadEnum.FloatSpecial
    checkCond(flt.f32v.isNaN() && java.lang.Double.doubleToRawLongBits(flt.f64v) == Long.MIN_VALUE, "flt variant")
    val blob = rm["blob"] as PayloadEnum.TextBlob
    checkCond(blob.text == uni && blob.bytes.contentEquals(nulBytes), "blob variant")
    val nested = rm["nested"] as PayloadEnum.Nested
    checkCond(
        nested.priority == Priority.CRITICAL &&
            nested.leaf.label == "kt:$uni" &&
            nested.leaf.weight == -3.5 &&
            nested.leaf.raw.contentEquals(nulBytes),
        "nested variant",
    )

    checkCond(validateKey("kt", 7L) == "kt=7", "validateKey ok")
    var sawEmpty = false
    var sawNeg = false
    var sawOvf = false
    try { validateKey("", 1L) } catch (_: ConformanceError.EmptyKey) { sawEmpty = true }
    try { validateKey("k", -3L) } catch (e: ConformanceError.NegativeInput) { sawNeg = e.value == -3L }
    try { validateKey("k", 2000000L) } catch (_: ConformanceError.Overflow) { sawOvf = true }
    checkCond(sawEmpty && sawNeg && sawOvf, "sealed exceptions")

    // 4. Object lifecycle: cross-thread handoff, 4-thread parallel handles, double-close, use-after-close, leak loop
    val ctr = StressCounter.create("kt", 10L)
    repeat(2) {
        val t = Thread { repeat(500) { ctr.add(1L) } }
        t.start()
        t.join()
    }
    checkCond(ctr.value() == 1010L, "handoff value=${ctr.value()}")
    checkCond(ctr.label() == "kt:1010", "label")
    // Concurrent same-handle mutation + reads: 4 threads x 250 add(1)
    val sharedErrors = java.util.concurrent.CopyOnWriteArrayList<Throwable>()
    val sharedThreads = List(4) {
        Thread {
            try {
                for (i in 0 until 250) {
                    ctr.add(1L)
                    if ((i and 31) == 0) ctr.value()
                }
            } catch (t: Throwable) {
                sharedErrors.add(t)
            }
        }.also { it.start() }
    }
    sharedThreads.forEach { it.join() }
    if (sharedErrors.isNotEmpty()) throw sharedErrors.first()
    checkCond(ctr.value() == 2010L, "concurrent same-handle value=${ctr.value()}")
    checkCond(ctr.appendNote(uni) == 1uL, "appendNote")
    checkCond(ctr.notes() == listOf(uni), "notes")

    val errors = java.util.concurrent.CopyOnWriteArrayList<Throwable>()
    val threads = List(4) { tid ->
        Thread {
            try {
                StressCounter.create("kt-$tid", tid * 100L).use { local ->
                    repeat(250) { local.add(1L) }
                    checkCond(local.value() == tid * 100L + 250L, "parallel local value")
                    checkCond(local.label() == "kt-$tid:${tid * 100 + 250}", "parallel local label")
                    checkCond(echoStr(uni) == uni, "parallel echoStr")
                    val sp = makeSpillStr(5000u, ('A'.code + tid).toUByte())
                    checkCond(sp.length == 5000 && sp[0] == ('A' + tid), "parallel spill")
                }
            } catch (t: Throwable) {
                errors.add(t)
            }
        }.also { it.start() }
    }
    threads.forEach { it.join() }
    if (errors.isNotEmpty()) throw errors.first()

    ctr.close()
    ctr.close() // double-close safe
    var sawClosed = false
    try { ctr.label() } catch (_: IllegalStateException) { sawClosed = true }
    checkCond(sawClosed, "use-after-close IllegalStateException")

    for (i in 0L until 1000L) {
        StressCounter.create("leak", i).use { tmp ->
            checkCond(tmp.add(1L) == i + 1L, "leak loop")
        }
    }

    // 5. Blood trap propagation & recovery
    checkCond(triggerTrapWire(0u, "ok") == "ok:ok", "trap wire ok")
    var sawTrap = false
    try { triggerTrapWire(1u, "boom") } catch (e: IllegalStateException) {
        sawTrap = e.message?.contains("trap", ignoreCase = true) == true
    }
    checkCond(sawTrap, "trap propagation")
    checkCond(triggerTrapWire(0u, "recovered") == "ok:recovered", "post-trap recovery")

    println("PASS: Kotlin (kotlinc + JNI) universal conformance suite!")
}

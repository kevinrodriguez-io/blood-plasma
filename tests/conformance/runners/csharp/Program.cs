using System;
using System.Collections.Generic;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading.Tasks;
using Blood.Conformance;

static class ConformanceProgram
{
    private static void Check(bool cond, string msg)
    {
        if (!cond) throw new Exception($"Conformance assertion failed: {msg}");
    }

    public static void Main(string[] args)
    {
        string libPath = args.Length > 0
            ? Path.GetFullPath(args[0])
            : Path.GetFullPath(Path.Combine(AppContext.BaseDirectory, "..", "..", "..", "..", "..", "..", "target",
                OperatingSystem.IsMacOS() ? "libconformance_plasma.dylib" : "libconformance_plasma.so"));

        NativeLibrary.SetDllImportResolver(typeof(ConformancePlasma).Assembly, (name, assembly, path) =>
        {
            if (name == "conformance_plasma")
            {
                return NativeLibrary.Load(libPath);
            }
            return IntPtr.Zero;
        });

        // 1. ABI & layout verification
        ConformancePlasma.VerifyAbi();

        // 2. Numeric extremes & IEEE-754 specials
        Check(ConformancePlasma.EchoBool(true), "EchoBool(true)");
        Check(!ConformancePlasma.EchoBool(false), "EchoBool(false)");
        Check(ConformancePlasma.EchoI8(sbyte.MinValue) == sbyte.MinValue, "i8.Min");
        Check(ConformancePlasma.EchoI8(sbyte.MaxValue) == sbyte.MaxValue, "i8.Max");
        Check(ConformancePlasma.EchoU8(byte.MaxValue) == byte.MaxValue, "u8.Max");
        Check(ConformancePlasma.EchoI16(short.MinValue) == short.MinValue, "i16.Min");
        Check(ConformancePlasma.EchoU16(ushort.MaxValue) == ushort.MaxValue, "u16.Max");
        Check(ConformancePlasma.EchoI32(int.MinValue) == int.MinValue, "i32.Min");
        Check(ConformancePlasma.EchoU32(uint.MaxValue) == uint.MaxValue, "u32.Max");
        Check(ConformancePlasma.EchoI64(long.MinValue) == long.MinValue, "i64.Min");
        Check(ConformancePlasma.EchoI64(long.MaxValue) == long.MaxValue, "i64.Max");
        Check(ConformancePlasma.EchoU64(ulong.MaxValue) == ulong.MaxValue, "u64.Max");
        Check(ConformancePlasma.EchoPriority(Priority.Critical) == Priority.Critical, "Priority.Critical");

        Check(float.IsNaN(ConformancePlasma.EchoF32(float.NaN)), "f32 NaN");
        Check(float.IsPositiveInfinity(ConformancePlasma.EchoF32(float.PositiveInfinity)), "f32 +Inf");
        Check(float.IsNegativeInfinity(ConformancePlasma.EchoF32(float.NegativeInfinity)), "f32 -Inf");
        float neg0F32 = BitConverter.UInt32BitsToSingle(0x80000000u);
        float subF32 = BitConverter.UInt32BitsToSingle(0x00000001u);
        Check(ConformancePlasma.F32Bits(neg0F32) == 0x80000000u, "f32 -0.0 bits");
        Check(ConformancePlasma.F32Bits(subF32) == 0x00000001u, "f32 subnormal bits");
        Check(BitConverter.SingleToUInt32Bits(ConformancePlasma.EchoF32(neg0F32)) == 0x80000000u, "f32 -0.0 echo");

        Check(double.IsNaN(ConformancePlasma.EchoF64(double.NaN)), "f64 NaN");
        Check(double.IsPositiveInfinity(ConformancePlasma.EchoF64(double.PositiveInfinity)), "f64 +Inf");
        Check(double.IsNegativeInfinity(ConformancePlasma.EchoF64(double.NegativeInfinity)), "f64 -Inf");
        double neg0F64 = BitConverter.UInt64BitsToDouble(0x8000000000000000UL);
        double subF64 = BitConverter.UInt64BitsToDouble(0x0000000000000001UL);
        Check(ConformancePlasma.F64Bits(neg0F64) == 0x8000000000000000UL, "f64 -0.0 bits");
        Check(ConformancePlasma.F64Bits(subF64) == 0x0000000000000001UL, "f64 subnormal bits");

        // Tier 1 Blittable POD + nested @align(16) slice + multi-slice
        var ex = new NumericExtremes(
            sbyte.MinValue, byte.MaxValue, short.MinValue, ushort.MaxValue,
            int.MinValue, uint.MaxValue, long.MinValue, ulong.MaxValue,
            neg0F32, subF64, Priority.High);
        var ex2 = ConformancePlasma.EchoExtremes(ex);
        Check(ex2.VI64 == long.MinValue && ex2.VU64 == ulong.MaxValue, "EchoExtremes ints");
        Check(BitConverter.SingleToUInt32Bits(ex2.VF32) == 0x80000000u, "EchoExtremes f32");
        Check(BitConverter.DoubleToUInt64Bits(ex2.VF64) == 1UL, "EchoExtremes f64");
        Check(ex2.Priority == Priority.High, "EchoExtremes priority");

        ReadOnlySpan<OuterPadded> padded = new[]
        {
            new OuterPadded(3, new Aligned16(1UL, 10.5)),
            new OuterPadded(7, new Aligned16(2UL, 20.25)),
        };
        Check(Math.Abs(ConformancePlasma.SumOuterPadded(padded) - 40.75) < 1e-12, "SumOuterPadded");
        Check(Math.Abs(ConformancePlasma.DotF64Slices(new[] { 1.0, 2.0, 3.0 }, new[] { 4.0, 5.0, 6.0 }) - 32.0) < 1e-12, "DotF64Slices");

        // 3. Unicode + NUL-bearing bytes + 70 KiB spill
        Check(ConformancePlasma.EchoStr("") == "", "empty str");
        string uni = "مرحبا שלום 👨‍👩‍👧‍👦 👩🏽‍🔬 🏳️‍🌈 e\u0301 血液プラズマ";
        Check(ConformancePlasma.EchoStr(uni) == uni, "unicode str");
        Check(ConformancePlasma.StrByteLen(uni) == (ulong)Encoding.UTF8.GetByteCount(uni), "unicode byte len");

        byte[] nulBytes = new byte[] { 0, 65, 0, 255, 0, 127, 0 };
        var echoedBytes = ConformancePlasma.EchoBytes(nulBytes);
        Check(echoedBytes.AsSpan().SequenceEqual(nulBytes), "nul bytes");

        string spill = ConformancePlasma.MakeSpillStr(70000u, (byte)'C');
        Check(spill.Length == 70000 && spill[0] == 'C' && spill[^1] == 'C', "spill str");
        Check(ConformancePlasma.EchoStr(spill) == spill, "spill roundtrip");

        // 4. Deeply nested Option<Vec<Map<str, PayloadEnum>>> & typed exceptions
        var emptyOut = ConformancePlasma.EchoEnvelope(new NestedEnvelope(null, null, false));
        Check(emptyOut.Data is null && emptyOut.Memo is null && !emptyOut.Flag, "empty envelope");

        var dict = new Dictionary<string, PayloadEnum>
        {
            ["empty"] = new PayloadEnum_Empty(),
            ["pair"] = new PayloadEnum_IntPair(long.MinValue, ulong.MaxValue),
            ["flt"] = new PayloadEnum_FloatSpecial(float.NaN, neg0F64),
            ["blob"] = new PayloadEnum_TextBlob(uni, nulBytes),
            ["nested"] = new PayloadEnum_Nested(new InnerLeaf($"cs:{uni}", -3.5, nulBytes), Priority.Critical),
        };
        var envOut = ConformancePlasma.EchoEnvelope(new NestedEnvelope(new List<Dictionary<string, PayloadEnum>> { dict }, uni, true));
        Check(envOut.Flag && envOut.Memo == uni && envOut.Data is { Count: 1 }, "nested envelope");
        var rm = envOut.Data![0];
        Check(rm["empty"] is PayloadEnum_Empty, "empty variant");
        Check(rm["pair"] is PayloadEnum_IntPair { Lo: long.MinValue, Hi: ulong.MaxValue }, "int pair variant");
        Check(rm["flt"] is PayloadEnum_FloatSpecial flt && float.IsNaN(flt.F32v) && BitConverter.DoubleToUInt64Bits(flt.F64v) == 0x8000000000000000UL, "float variant");
        Check(rm["blob"] is PayloadEnum_TextBlob blob && blob.Text == uni && blob.Bytes.AsSpan().SequenceEqual(nulBytes), "blob variant");
        Check(rm["nested"] is PayloadEnum_Nested n && n.Priority == Priority.Critical && n.Leaf.Raw.AsSpan().SequenceEqual(nulBytes), "nested variant");

        Check(ConformancePlasma.ValidateKey("cs", 11) == "cs=11", "ValidateKey ok");
        bool sawEmpty = false, sawNeg = false, sawOvf = false;
        try { _ = ConformancePlasma.ValidateKey("", 1); } catch (EmptyKeyException) { sawEmpty = true; }
        try { _ = ConformancePlasma.ValidateKey("k", -6); } catch (NegativeInputException e) { sawNeg = e.Value == -6; }
        try { _ = ConformancePlasma.ValidateKey("k", 2000000); } catch (Blood.Conformance.OverflowException) { sawOvf = true; }
        Check(sawEmpty && sawNeg && sawOvf, "typed exceptions");

        // 5. Object lifecycle: cross-thread handoff, 4-thread parallel handles, double-close, use-after-close, leak loop
        var ctr = StressCounter.Create("cs", 10);
        Task.Run(() => { for (int i = 0; i < 500; i++) _ = ctr.Add(1); }).GetAwaiter().GetResult();
        Task.Run(() => { for (int i = 0; i < 500; i++) _ = ctr.Add(1); }).GetAwaiter().GetResult();
        Check(ctr.Value() == 1010, "handoff add");
        Check(ctr.Label() == "cs:1010", "label");
        // Concurrent same-handle mutation + reads: 4 tasks x 250 Add(1)
        Parallel.For(0, 4, _ =>
        {
            for (int i = 0; i < 250; i++)
            {
                _ = ctr.Add(1);
                if ((i & 31) == 0) _ = ctr.Value();
            }
        });
        Check(ctr.Value() == 2010, "concurrent same-handle add");
        Check(ctr.AppendNote(uni) == 1UL, "append note");
        var notes = ctr.Notes();
        Check(notes.Count == 1 && notes[0] == uni, "notes");

        Parallel.For(0, 4, tid =>
        {
            using var local = StressCounter.Create($"cs-{tid}", tid * 100);
            for (int i = 0; i < 250; i++) _ = local.Add(1);
            Check(local.Value() == tid * 100 + 250, "parallel local value");
            Check(local.Label() == $"cs-{tid}:{tid * 100 + 250}", "parallel local label");
            Check(ConformancePlasma.EchoStr(uni) == uni, "parallel EchoStr");
            string sp = ConformancePlasma.MakeSpillStr(5000u, (byte)('A' + tid));
            Check(sp.Length == 5000 && sp[0] == (char)('A' + tid), "parallel spill");
        });

        ctr.Dispose();
        ctr.Dispose(); // double-close safe
        bool sawDisposed = false;
        try { _ = ctr.Label(); } catch (ObjectDisposedException) { sawDisposed = true; }
        Check(sawDisposed, "use-after-close ObjectDisposedException");

        for (int i = 0; i < 1000; i++)
        {
            using var tmp = StressCounter.Create("leak", i);
            Check(tmp.Add(1) == i + 1, "leak add");
        }

        // 6. Trap propagation & clean recovery
        Check(ConformancePlasma.TriggerTrapWire(0u, "ok") == "ok:ok", "trap wire ok");
        bool sawTrap = false;
        try { _ = ConformancePlasma.TriggerTrapWire(1u, "boom"); }
        catch (PlasmaTrapError e) { sawTrap = e.Code != 0 && e.Message.Contains("trap", StringComparison.OrdinalIgnoreCase); }
        Check(sawTrap, "trap propagation");
        Check(ConformancePlasma.TriggerTrapWire(0u, "recovered") == "ok:recovered", "post-trap recovery");

        Console.WriteLine("PASS: C# (.NET LibraryImport) universal conformance suite!");
    }
}

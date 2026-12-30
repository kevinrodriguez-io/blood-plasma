using System;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using Blood.PlasmaBench;

static class BenchProgram
{
    private static long _sinkI64;
    private static double _sinkF64;
    private static int _sinkInt;

    private static void RunBench(string name, int iters, Action fn)
    {
        int warm = Math.Max(iters / 4, 1);
        for (int i = 0; i < warm; i++) fn();
        double[] samples = new double[21];
        double nsPerTick = 1_000_000_000.0 / Stopwatch.Frequency;
        for (int s = 0; s < samples.Length; s++)
        {
            long t0 = Stopwatch.GetTimestamp();
            for (int i = 0; i < iters; i++) fn();
            long dt = Stopwatch.GetTimestamp() - t0;
            samples[s] = (dt * nsPerTick) / iters;
        }
        Array.Sort(samples);
        double med = samples[samples.Length / 2];
        double p95 = samples[(samples.Length * 95) / 100];
        double ops = med > 0 ? 1e9 / med : 0;
        Console.WriteLine(string.Format(
            CultureInfo.InvariantCulture,
            "{{\"lang\":\"csharp_dotnet\",\"bench\":\"{0}\",\"median_ns\":{1:F3},\"p95_ns\":{2:F3},\"ops_per_sec\":{3:F1}}}",
            name, med, p95, ops));
    }

    public static void Main(string[] args)
    {
        string libPath = Path.GetFullPath(args[0]);
        NativeLibrary.SetDllImportResolver(typeof(PlasmaBenchPlasma).Assembly, (name, _, _) =>
            name == "plasma_bench_plasma" ? NativeLibrary.Load(libPath) : IntPtr.Zero);

        PlasmaBenchPlasma.VerifyAbi();

        var c10k = new BenchCandle[10_000];
        var open10k = new double[10_000];
        var close10k = new double[10_000];
        for (int i = 0; i < 10_000; i++)
        {
            double o = 100.0 + i * 0.25;
            double cl = o + 0.5;
            c10k[i] = new BenchCandle(i, o, cl);
            open10k[i] = o;
            close10k[i] = cl;
        }
        var c1k = c10k[..1_000];
        var open1k = open10k[..1_000];
        var close1k = close10k[..1_000];
        using var book10k = SoaCandleBook.Create(10_000u);

        long acc = 0;
        RunBench("tier0_add_cents", 1_000_000, () => { acc = PlasmaBenchPlasma.AddCents(acc, 7); });
        _sinkI64 = acc;
        RunBench("tier1_pod_1k", 10_000, () => { _sinkF64 = PlasmaBenchPlasma.SumCandles(c1k); });
        RunBench("tier1_pod_10k", 1_500, () => { _sinkF64 = PlasmaBenchPlasma.SumCandles(c10k); });
        RunBench("tier1_soa_1k", 10_000, () => { _sinkF64 = PlasmaBenchPlasma.SumSoaColumns(open1k, close1k); });
        RunBench("tier1_soa_10k", 1_500, () => { _sinkF64 = PlasmaBenchPlasma.SumSoaColumns(open10k, close10k); });
        RunBench("tier1_soa_book_10k", 1_500, () => { _sinkF64 = book10k.SumSpread(); });
        RunBench("tier2_small_str", 25_000, () => { _sinkInt = PlasmaBenchPlasma.EchoSmallStr("blood-plasma-ffi").Length; });
        RunBench("tier2_snapshot", 10_000, () => { _sinkInt = PlasmaBenchPlasma.BuildSnapshot(42UL).Tags.Count; });
        RunBench("tier2_spill_64k", 1_000, () => { _sinkInt = PlasmaBenchPlasma.BuildSpillPayload(65_536u).Length; });

        if (_sinkI64 == long.MinValue && _sinkF64 == -1.0 && _sinkInt == -1) Console.WriteLine("");
    }
}

using System;
using System.Runtime.InteropServices;

internal static class Probe
{
    [StructLayout(LayoutKind.Sequential)]
    private struct Sample
    {
        public ulong ElapsedMs;
        public double Dx, Dy;
        public int Sector;
    }

    [DllImport("orbit_probe", CallingConvention = CallingConvention.Cdecl)]
    private static extern uint orbit_probe_version();

    [DllImport("orbit_probe", CallingConvention = CallingConvention.Cdecl)]
    private static extern Sample orbit_probe_sample(Sample input);

    public static int Main()
    {
        var result = orbit_probe_sample(new Sample { ElapsedMs = 4294967296, Dx = -12.5, Dy = 4.25, Sector = -1 });
        if (orbit_probe_version() != 1 || Marshal.SizeOf(typeof(Sample)) != 32 ||
            result.ElapsedMs != 4294967297 || result.Dx != 4.25 || result.Dy != -12.5 || result.Sector != 0)
            return 1;
        Console.WriteLine("C#/Rust ABI probe passed");
        return 0;
    }
}

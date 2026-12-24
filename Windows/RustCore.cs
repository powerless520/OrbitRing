using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace OrbitRing
{
    // All state travels by value. Never keep a pointer into a managed object.
    internal static class RustCore
    {
        [StructLayout(LayoutKind.Sequential)]
        internal struct State
        {
            public double LastMs, OpenMs;
            public int Root, Branch, Leaf;
            public uint Returned;
            public double AnchorX, AnchorY;
            public ulong Turned;
            public static State Empty => new State { OpenMs = -1, Root = -1, Branch = -1, Leaf = -1 };
        }

        [StructLayout(LayoutKind.Sequential)]
        internal struct Input
        {
            public double Ms, Dx, Dy, Travel, Diameter;
            public uint Bounded, Shifted, DwellMs, TurnAngle;
            public double TurnDistance;
        }

        private const string Library = "orbit_ffi.dll";
        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern uint orbit_abi_version();

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v2_step")]
        internal static extern State Step(ulong layout, State state, Input input);

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v1_direction")]
        internal static extern int Direction(double dx, double dy, int count, int previous);

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v1_fit")]
        internal static extern double Fit(double size, double factor, double usable, double clearance, double padding);

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v1_flick")]
        internal static extern uint Flick(double ms, double dx, double dy, double diameter);

        // Resolve every symbol before opting in. The engine stays fixed for the process.
        public static readonly bool Enabled = Probe();

        private static bool Probe()
        {
#if ORBIT_RUST
            if (Environment.GetEnvironmentVariable("ORBITRING_ENGINE") == "native" || IntPtr.Size != 8)
                return false;
            try {
                if (orbit_abi_version() != 2 || Marshal.SizeOf<State>() != 56 || Marshal.SizeOf<Input>() != 64)
                    return false;
                var result = Step(0x010104, State.Empty, new Input { Dy = -100, Travel = 100, Diameter = 330, DwellMs = 250 });
                return result.Root == 0 && result.OpenMs == 250 && result.Branch == -1 && result.Leaf == -1 &&
                    Direction(100, 0, 4, -1) == 1 && Fit(330, 1, 720, 300, 0) == 330 &&
                    Flick(100, 110, 0, 330) == 1;
            } catch (Exception ex) when (ex is DllNotFoundException || ex is EntryPointNotFoundException ||
                                         ex is BadImageFormatException) {
                return false;
            }
#else
            return false;
#endif
        }

        public static ulong Layout(List<Sector> items)
        {
            if (items.Count < 3 || items.Count > 8) return 0;
            ulong layout = 0;
            for (int i = 0; i < items.Count; i++) {
                int width = 1;
                if (items[i].kind == "group") {
                    width = items[i].children?.Count ?? 0;
                    if (width < 3 || width > 8) return 0;
                }
                layout |= (ulong)width << (8 * i);
            }
            return layout;
        }
    }
}

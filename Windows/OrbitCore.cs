using System;
using System.IO;
using System.Runtime.InteropServices;

namespace OrbitRing
{
    // Blittable, passed by reference for one sample. The struct and Cdecl exports match Core/include/orbit_core.h.
    [StructLayout(LayoutKind.Sequential)]
    internal struct OrbitState
    {
        public double OpenAt;
        public int Root, Branch, Leaf, Rearm;
        internal static OrbitState Empty => new OrbitState { Root = -1, Branch = -1, Leaf = -1, OpenAt = -1 };
    }

    internal static class OrbitCore
    {
        private const string Library = "orbit_core";
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        private static extern uint orbit_abi_version();
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        internal static extern double orbit_hub_ratio();
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        internal static extern double orbit_bearing(int index, int count, int child, int children);
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int orbit_direction(double dx, double dy, int count, int previous);
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        internal static extern int orbit_flick(double elapsedMs, double dx, double dy, double diameter, int room);
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        internal static extern double orbit_fit(double diameter, double factor, double shorterSide,
                                                double clearance, double reserved, double padding);
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl)]
        internal static extern void orbit_update(ref OrbitState state, uint groups, int count, double dx, double dy,
                                                      double diameter, double travel, double ms, uint bounds);

#if NETFRAMEWORK
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr LoadLibraryExW(string path, IntPtr file, uint flags);
#endif

        static OrbitCore()
        {
#if NETFRAMEWORK
            // The portable ZIP has one DLL per process architecture. Developer builds use a sibling DLL.
            string folder = AppDomain.CurrentDomain.BaseDirectory;
            string arch = RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant();
            if (Directory.Exists(Path.Combine(folder, "native")))
                folder = Path.Combine(folder, "native", arch);
            string library = Path.Combine(folder, Library + ".dll");
            const uint dllDirectoryAndSystem32 = 0x100 | 0x800;
            if (LoadLibraryExW(library, IntPtr.Zero, dllDirectoryAndSystem32) == IntPtr.Zero)
                throw new InvalidOperationException("无法加载 " + arch + " 轮盘核心，请完整解压新版安装包。错误 " +
                    Marshal.GetLastWin32Error());
#endif
            Hub = orbit_hub_ratio();
            if (Marshal.SizeOf<OrbitState>() != 24 || orbit_abi_version() != 1)
                throw new InvalidOperationException("轮盘核心版本不匹配，请完整解压新版安装包。");
        }

        public static readonly double Hub;
    }
}

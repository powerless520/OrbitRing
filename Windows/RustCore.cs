using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Runtime.InteropServices;

namespace OrbitRing
{
    // The DLL borrows the gesture state and config buffers only for a single call.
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
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v2_update")]
        internal static extern void Update(ulong layout, ref State state, ref Input input);

        internal static bool InPlace { get; private set; }

#if NETFRAMEWORK && ORBIT_RUST
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        private static extern IntPtr LoadLibraryExW(string path, IntPtr file, uint flags);
#endif

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v1_direction")]
        internal static extern int Direction(double dx, double dy, int count, int previous);

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v1_fit")]
        internal static extern double Fit(double size, double factor, double usable, double clearance, double padding);

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v1_flick")]
        internal static extern uint Flick(double ms, double dx, double dy, double diameter);

        [StructLayout(LayoutKind.Sequential)]
        internal struct Workflow
        {
            public uint Count, Index;
            public Phase Phase;
            public uint WaitedMs;
        }

        internal enum Phase : uint { Ready, Opening, Waiting, Complete, Failed, Cancelled, Invalid }
        internal enum Event : uint { Begin, Success, Failure, Cancel }

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v1_workflow")]
        internal static extern Workflow Advance(Workflow state, Event signal, uint index, uint delayMs = 0);

        internal enum ConfigOp : uint {
            ImportWindows = 1, ExportPortable = 3, UniqueName = 4, ReadPlugin = 5, EncodePlugin = 6, PlanCommand = 7,
            ReadScene = 8, EncodeScene = 9, SceneName = 10, SearchRank = 11, PlanScene = 12,
            Matches = 20, Deliver = 21, FailurePolicy = 22, ParallelEnd = 23
        }

        [DefaultDllImportSearchPaths(DllImportSearchPath.AssemblyDirectory | DllImportSearchPath.System32)]
        [DllImport(Library, CallingConvention = CallingConvention.Cdecl, EntryPoint = "orbit_v1_config")]
        private static extern int Transform(ConfigOp op, [In] byte[] input, uint length,
                                            [Out] byte[] output, uint capacity);

        internal static int Decision(ConfigOp op, params object[] args) => ReadDecision(op, Json.Write(args));

        private static int ReadDecision(ConfigOp op, byte[] bytes)
        {
            var output = new byte[2];
            int n = Transform(op, bytes, (uint)bytes.Length, output, (uint)output.Length);
            if (n < 1 || n > output.Length || !int.TryParse(Encoding.ASCII.GetString(output, 0, n), out int result))
                throw new InvalidDataException("工作流规则无效。");
            return result;
        }

        internal static byte[] Config(ConfigOp op, byte[] input, bool validateOnly = false)
        {
            if (input == null || input.Length == 0) throw new InvalidDataException("方案内容为空。");
            bool plugin = op == ConfigOp.ReadPlugin || op == ConfigOp.EncodePlugin || op == ConfigOp.PlanCommand;
            bool scene = op == ConfigOp.ReadScene || op == ConfigOp.EncodeScene || op == ConfigOp.SceneName || op == ConfigOp.PlanScene;
            int capacity = op == ConfigOp.UniqueName || op == ConfigOp.SceneName || op == ConfigOp.SearchRank || op == ConfigOp.PlanScene ? 512 :
                plugin || scene ? Plugin.Limit : Archive.Limit;
            var output = validateOnly ? Array.Empty<byte>() : new byte[capacity];
            int count = Transform(op, input, (uint)input.Length, output, (uint)output.Length);
            if (validateOnly && count > 0 && count <= capacity) return output;
            if (scene && (count <= 0 || count > capacity)) {
                var error = new InvalidDataException(SceneMessage(count));
                error.Data["OrbitRingScene"] = count;
                throw error;
            }
            if (plugin && (count <= 0 || count > output.Length)) {
                switch (count) {
                    case -3: throw new InvalidDataException("插件文件不能超过 64 KB。");
                    case -10: throw new InvalidDataException("请检查插件标识、名称、版本和修订号。");
                    case -11: throw new InvalidDataException("动作标识须唯一，每个插件支持 1–12 个动作，每个动作支持 1–32 步。");
                    case -12: throw new InvalidDataException("步骤类型或参数无效。");
                    case -13: throw new InvalidDataException("单次等待 1–30000 毫秒，总计最多 120 秒，不能以等待结束。");
                    case -14: throw new InvalidDataException("找不到此插件动作，请重新绑定。");
                    default: throw new InvalidDataException("请检查插件 JSON 格式及字段。");
                }
            }
            if (count == -2) throw new InvalidDataException("不支持这个方案版本。");
            if (count == -3) throw new InvalidDataException("方案文件过大。");
            if (count <= 0 || count > output.Length) throw new InvalidDataException("请检查方案格式、分区层级、名称与网址。");
            Array.Resize(ref output, count);
            return output;
        }

        private static string SceneMessage(int code)
        {
            if (code <= -31 && code >= -62) return "第 " + (-30 - code) + " 步的类型或参数无效。";
            switch (code) {
                case -3: return "场景数据过大。";
                case -20: return "场景名称需要 1–32 个字符。";
                case -21: return "模板最多 4000 字，不能包含隐藏控制字符。";
                case -22: return "每个场景需要 1–32 步。";
                case -23: return "累计等待不能超过 120 秒，末步不能是等待。";
                default: return "请检查 OrbitRingScene v1 格式及字段。";
            }
        }

        // Resolve every symbol before opting in. The engine stays fixed for the process.
        public static readonly bool Enabled = Probe();
        // Older v4 DLLs reject unknown operations. Decide once, before accepting user input.
        internal static readonly bool SupportsScenes = Enabled && ProbeScenes();

        internal static readonly bool SupportsPlan = SupportsScenes && ProbePlan();

        // Keep compatible v4 gesture, search and preflight support even when the
        // loaded library predates local automation. Probe once, never on user input.
        internal static readonly bool SupportsSearch = Enabled &&
            HasResult(ConfigOp.SearchRank, "[[\"z\"],[\"zero\",\"\",\"\",\"\"]]", "[0]");
        internal static readonly bool SupportsAutomation = Enabled &&
            HasResult(ConfigOp.Matches, "[2,false,\"\",\"\"]", "1") &&
            HasResult(ConfigOp.Deliver, "[1,1]", "0") &&
            HasResult(ConfigOp.FailurePolicy, "[3,0]", "2") &&
            HasResult(ConfigOp.ParallelEnd, "[2,false,32]", "31");

        private static bool HasResult(ConfigOp op, string probe, string expected)
        {
            var input = Encoding.UTF8.GetBytes(probe);
            var result = new byte[expected.Length];
            int n = Transform(op, input, (uint)input.Length, result, (uint)result.Length);
            return n == result.Length && Encoding.ASCII.GetString(result) == expected;
        }

        // Older v4 converters may silently replace newer sectors with placeholders.
        private static bool SupportsCurrentProfiles()
        {
            var input = Encoding.UTF8.GetBytes(@"{""format"":""OrbitRing"",""version"":7,""platform"":""macOS"",""portable"":true,""profile"":{""id"":""00000000-0000-0000-0000-000000000000"",""name"":""probe"",""actions"":[
                {""id"":""00000000-0000-0000-0000-000000000001"",""kind"":""color"",""name"":"""",""symbol"":"""",""target"":""""},
                {""id"":""00000000-0000-0000-0000-000000000002"",""kind"":""clipboard"",""name"":"""",""symbol"":"""",""target"":""""},
                {""id"":""00000000-0000-0000-0000-000000000003"",""kind"":""search"",""searchScope"":""apps"",""name"":"""",""symbol"":"""",""target"":""""},
                {""id"":""00000000-0000-0000-0000-000000000004"",""kind"":""window"",""placement"":""leftThird"",""name"":"""",""symbol"":"""",""target"":""""}
                ]}}");
            var data = new byte[1024];
            int n = Transform(ConfigOp.ExportPortable, input, (uint)input.Length, data, (uint)data.Length);
            if (n <= 0 || n > data.Length) return false;
            var reply = Encoding.UTF8.GetString(data, 0, n);
            return reply.Contains("\"color\"") && reply.Contains("\"clipboard\"") && reply.Contains("\"search\"") &&
                reply.Contains("\"apps\"") && reply.Contains("\"leftThird\"");
        }

        private static bool ProbePlan()
        {
            try { return Encoding.UTF8.GetString(Config(ConfigOp.PlanScene, Encoding.UTF8.GetBytes("[0,-1]"))) == "[-2]"; }
            catch (InvalidDataException) { return false; }
        }

        private static bool ProbeScenes()
        {
            try {
                var names = Encoding.UTF8.GetBytes("[\"A\",\"a\"]");
                return Encoding.UTF8.GetString(Config(ConfigOp.SceneName, names)) == "A (2)";
            } catch (InvalidDataException) { return false; }
        }

        private static bool Probe()
        {
#if ORBIT_RUST
            if (Environment.GetEnvironmentVariable("ORBITRING_ENGINE") == "native") return false;
            try {
#if NETFRAMEWORK
                // Multi-architecture packages use the process architecture, including WOW64.
                // Developer builds and earlier x64 packages keep a sibling DLL.
                string native = Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "native");
                if (Directory.Exists(native)) {
                    string arch = RuntimeInformation.ProcessArchitecture.ToString().ToLowerInvariant();
                    string path = Path.Combine(native, arch, Library);
                    const uint searchDllDirectoryAndSystem32 = 0x100 | 0x800;
                    if (LoadLibraryExW(path, IntPtr.Zero, searchDllDirectoryAndSystem32) == IntPtr.Zero) return false;
                }
#endif
                if (orbit_abi_version() != 4 || Marshal.SizeOf<Workflow>() != 16 || Marshal.SizeOf<State>() != 56 || Marshal.SizeOf<Input>() != 64)
                    return false;
                // Some ABI v4 libraries only accept eight steps. Reject them before loading settings.
                var limit = Advance(new Workflow { Count = 32, Index = 3, WaitedMs = 90000 }, Event.Begin, 3, 30000);
                if (limit.Phase != Phase.Waiting || limit.WaitedMs != 120000 || !SupportsCurrentProfiles()) return false;
                var opening = Advance(new Workflow { Count = 1 }, Event.Begin, 0);
                if (opening.Phase != Phase.Opening || Advance(opening, Event.Success, 0).Phase != Phase.Complete)
                    return false;
                var name = Config(ConfigOp.UniqueName, Encoding.UTF8.GetBytes("[\"A\",\"a\"]"));
                if (Encoding.UTF8.GetString(name) != "A (2)") return false;
                var input = new Input { Dy = -100, Travel = 100, Diameter = 330, DwellMs = 250 };
                var result = Step(0x010104, State.Empty, input);
                if (Environment.GetEnvironmentVariable("ORBITRING_STEP") != "value") {
                    try {
                        var updated = State.Empty;
                        Update(0x010104, ref updated, ref input);
                        if (!updated.Equals(result)) return false;
                        InPlace = true;
                    } catch (EntryPointNotFoundException) {
                        // Earlier ABI v4 builds only export Step.
                    }
                }
                return result.Root == 0 && result.OpenMs == 250 && result.Branch == -1 && result.Leaf == -1 &&
                    Direction(100, 0, 4, -1) == 1 && Fit(330, 1, 720, 300, 0) == 330 &&
                    Flick(100, 110, 0, 330) == 1;
            } catch (Exception ex) when (ex is DllNotFoundException || ex is EntryPointNotFoundException ||
                                         ex is BadImageFormatException || ex is InvalidDataException) {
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

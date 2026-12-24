using System;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Threading;
using System.Threading.Tasks;
using Microsoft.Win32;
using Microsoft.Win32.SafeHandles;

namespace OrbitRing
{
    internal static class LinkRegistration
    {
        private const string Key = @"Software\Classes\orbitring";
        private const string CommandKey = @"shell\open\command";
        private static string Command => "\"" + Assembly.GetExecutingAssembly().Location + "\" --import-link \"%1\"";

        internal static bool Enabled
        {
            get {
                using (var root = Registry.CurrentUser.OpenSubKey(Key))
                using (var command = root?.OpenSubKey(CommandKey))
                    return root?.GetValue("URL Protocol") is string && command?.GetValue("") as string == Command;
            }
        }

        internal static void Set(bool enabled)
        {
            using (var root = Registry.CurrentUser.OpenSubKey(Key)) {
                if (root != null && !Enabled)
                    throw new InvalidOperationException("此协议已由其他程序或路径注册，请先从原位置注销。");
            }
            if (!enabled) {
                if (Enabled) Registry.CurrentUser.DeleteSubKeyTree(Key);
                return;
            }
            using (var root = Registry.CurrentUser.CreateSubKey(Key)) {
                root.SetValue("", "URL:OrbitRing Import");
                root.SetValue("URL Protocol", "");
                using (var command = root.CreateSubKey(CommandKey)) command.SetValue("", Command);
            }
        }
    }

    // One strictly bounded request per connection. The desktop owns all consent and draft state.
    internal static class LocalBridge
    {
        private static readonly SecurityIdentifier User = WindowsIdentity.GetCurrent().User;
        private static readonly int Session = Process.GetCurrentProcess().SessionId;
        private static readonly string Name = "OrbitRing.Import." + User.Value + "." + Session;

        [DllImport("kernel32.dll", SetLastError = true)]
        private static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe, out int pid);

        private static NamedPipeServerStream Server()
        {
            var acl = new PipeSecurity();
            acl.SetAccessRuleProtection(true, false);
            acl.AddAccessRule(new PipeAccessRule(new SecurityIdentifier(WellKnownSidType.NetworkSid, null),
                PipeAccessRights.FullControl, AccessControlType.Deny));
            acl.AddAccessRule(new PipeAccessRule(User, PipeAccessRights.FullControl, AccessControlType.Allow));
            return new NamedPipeServerStream(Name, PipeDirection.InOut, 1, PipeTransmissionMode.Byte,
                PipeOptions.Asynchronous, 4096, 4096, acl);
        }

        internal static async Task Listen(Func<string, string, string> dispatch, CancellationToken stop)
        {
            while (!stop.IsCancellationRequested) {
                try {
                    using (var pipe = Server())
                    using (stop.Register(pipe.Dispose)) {
                        await pipe.WaitForConnectionAsync().ConfigureAwait(false);
                        string request;
                        using (var timer = new Timer(_ => pipe.Dispose(), null, 5000, Timeout.Infinite))
                            request = Read(pipe, Archive.Limit + 64);
                        int split = request.IndexOf('\n');
                        if (split < 1) continue;
                        string response = dispatch(request.Substring(0, split), request.Substring(split + 1));
                        using (var timer = new Timer(_ => pipe.Dispose(), null, 5000, Timeout.Infinite))
                            Write(pipe, response);
                    }
                } catch (Exception) when (stop.IsCancellationRequested) { return; }
                catch (Exception e) when (e is IOException || e is InvalidDataException ||
                    e is InvalidOperationException || e is ArgumentException || e is UnauthorizedAccessException) {
                    await Task.Delay(100).ConfigureAwait(false);
                }
            }
        }

        internal static string Send(string method, string value)
        {
            using (var pipe = new NamedPipeClientStream(".", Name, PipeDirection.InOut, PipeOptions.Asynchronous,
                TokenImpersonationLevel.Identification)) {
                pipe.Connect(3500);
                if (!GetNamedPipeServerProcessId(pipe.SafePipeHandle, out int pid))
                    throw new IOException("无法识别 OrbitRing 桌面进程。");
                using (var server = Process.GetProcessById(pid)) {
                    if (server.SessionId != Session || !string.Equals(server.MainModule.FileName,
                        Assembly.GetExecutingAssembly().Location, StringComparison.OrdinalIgnoreCase))
                        throw new IOException("请使用正在运行的 OrbitRing 所在路径。");
                }
                Write(pipe, method + "\n" + value);
                return Read(pipe, 2 * 1024 * 1024);
            }
        }

        private static string Read(Stream pipe, int limit)
        {
            using (var reader = new BinaryReader(pipe, ImportDraft.Utf8, true)) {
                int length = reader.ReadInt32();
                if (length < 0 || length > limit) throw new InvalidDataException("请求大小无效。");
                byte[] bytes = reader.ReadBytes(length);
                if (bytes.Length != length) throw new EndOfStreamException();
                return ImportDraft.Utf8.GetString(bytes);
            }
        }

        private static void Write(Stream pipe, string value)
        {
            byte[] bytes = ImportDraft.Utf8.GetBytes(value);
            using (var writer = new BinaryWriter(pipe, ImportDraft.Utf8, true)) {
                writer.Write(bytes.Length);
                writer.Write(bytes);
            }
        }
    }
}

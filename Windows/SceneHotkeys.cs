using System;
using System.Collections.Generic;
using System.Linq;
using System.Runtime.InteropServices;
using System.Windows.Interop;

namespace OrbitRing
{
    internal sealed class SceneHotkeys : IDisposable
    {
        [DllImport("user32.dll", SetLastError = true)]
        private static extern bool RegisterHotKey(IntPtr window, int id, uint modifiers, uint key);
        [DllImport("user32.dll")]
        private static extern bool UnregisterHotKey(IntPtr window, int id);

        private const int BaseId = 0x3500, HotkeyMessage = 0x0312;
        private const uint ControlAltNoRepeat = 0x4003;
        private readonly Studio studio;
        private readonly Settings settings;
        private readonly Dictionary<int, string> registered = new Dictionary<int, string>();
        private HwndSource source;

        internal SceneHotkeys(Studio studio, Settings settings)
        {
            this.studio = studio;
            this.settings = settings;
        }

        internal void Attach()
        {
            source = HwndSource.FromHwnd(new WindowInteropHelper(studio).Handle);
            source.AddHook(Receive);
            Refresh();
            if (!settings.paused && settings.scenes.Any(s => s.shortcut != 0 && !Active(s)))
                studio.Note("部分场景快捷键已被占用，请到「场景」中更换。");
        }

        internal bool Active(Scene scene) =>
            registered.TryGetValue(scene.shortcut, out var id) && id == scene.id;

        internal bool Available(int key)
        {
            if (source == null || source.IsDisposed || key == 0) return true;
            if (!RegisterHotKey(source.Handle, BaseId, ControlAltNoRepeat, (uint)(0x30 + key))) return false;
            UnregisterHotKey(source.Handle, BaseId);
            return true;
        }

        private const int CaptureId = BaseId + 21;
        private string captureKey;
        private const int SearchId = BaseId + 20;
        internal Action<IntPtr> Search;
        internal bool SearchRegistered { get; private set; }
        internal bool Diagnosing { get; set; }

        internal void Refresh()
        {
            if (source == null || source.IsDisposed) return;
            bool enabled = !Diagnosing && !settings.paused && !DesktopTools.Session.Suspended;
            foreach (var pair in registered.ToArray()) {
                if (enabled && settings.scenes.Any(s => s.id == pair.Value && s.shortcut == pair.Key)) continue;
                UnregisterHotKey(source.Handle, BaseId + pair.Key);
                registered.Remove(pair.Key);
            }
            bool wantSearch = settings.searchHotkey && enabled;
            if (wantSearch && !SearchRegistered)
                SearchRegistered = RegisterHotKey(source.Handle, SearchId, 0x4006, 0x20); // Ctrl + Shift + Space, no repeat
            if (!wantSearch && SearchRegistered) {
                UnregisterHotKey(source.Handle, SearchId);
                SearchRegistered = false;
            }
            string wanted = enabled ? settings.tools.captureKey : null;
            if (captureKey != wanted) {
                if (captureKey != null) UnregisterHotKey(source.Handle, CaptureId);
                captureKey = null;
                if (Chord.Valid(wanted) && wanted != "%{ENTER}") {
                    uint mask = 0x4000u | (wanted.Contains("^") ? 2u : 0u) |
                        (wanted.Contains("%") ? 1u : 0u) | (wanted.Contains("+") ? 4u : 0u);
                    if (RegisterHotKey(source.Handle, CaptureId, mask, char.ToUpperInvariant(wanted.Last())))
                        captureKey = wanted;
                    else studio.Note("截图快捷键已被占用，请在截图与贴图中重新录制。");
                }
            }
            if (!enabled) return;
            foreach (var scene in settings.scenes) {
                int key = scene.shortcut;
                if (key != 0 && !registered.ContainsKey(key) &&
                    RegisterHotKey(source.Handle, BaseId + key, ControlAltNoRepeat, (uint)(0x30 + key)))
                    registered.Add(key, scene.id);
            }
        }

        private IntPtr Receive(IntPtr window, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
        {
            if (message != HotkeyMessage || DesktopTools.Session.Suspended || settings.paused || Diagnosing)
                return IntPtr.Zero;
            if (wParam.ToInt32() == CaptureId && captureKey != null) {
                handled = true;
                var front = Native.GetForegroundWindow();
                if (!studio.SceneBlocked && !studio.Exiting && !Snip.Active &&
                    !DesktopTools.SearchActive && settings.Resolve(Native.ExecutableFor(front)) != null)
                    Snip.Begin("copy");
                return IntPtr.Zero;
            }
            if (wParam.ToInt32() == SearchId && SearchRegistered) {
                handled = true;
                var front = Native.GetForegroundWindow();
                if (settings.searchHotkey && settings.Resolve(Native.ExecutableFor(front)) != null)
                    Search?.Invoke(front);
                return IntPtr.Zero;
            }
            if (registered.TryGetValue(wParam.ToInt32() - BaseId, out string id)) {
                handled = true;
                var origin = Native.GetForegroundWindow();
                if (DesktopTools.SearchActive || origin == IntPtr.Zero || studio.SceneBlocked || Snip.Active) return IntPtr.Zero;
                if (settings.rules.Count > 0 && settings.Resolve(Native.ExecutableFor(origin)) == null) return IntPtr.Zero;
                var session = DesktopTools.Session.Token;
                studio.Dispatcher.BeginInvoke(new Action(() => {
                    if (!session.IsCancellationRequested && !Diagnosing && !settings.paused && !studio.SceneBlocked && !Snip.Active && Native.GetForegroundWindow() == origin)
                        studio.RunScene(id, origin);
                }));
            }
            return IntPtr.Zero;
        }

        public void Dispose()
        {
            if (source != null && !source.IsDisposed) {
                if (captureKey != null) UnregisterHotKey(source.Handle, CaptureId);
                if (SearchRegistered) UnregisterHotKey(source.Handle, SearchId);
                foreach (int key in registered.Keys) UnregisterHotKey(source.Handle, BaseId + key);
                source.RemoveHook(Receive);
            }
            registered.Clear();
            source = null;
        }
    }
}

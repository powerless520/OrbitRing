using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Automation;

namespace OrbitRing
{
    // Only the new process returned by the final launch is eligible. A handoff to
    // another instance, ambiguous focus, or an unsupported control fails closed.
    internal static class ScenePrefill
    {
        [DllImport("user32.dll")]
        private static extern uint GetWindowThreadProcessId(IntPtr handle, out uint pid);

        internal static Task<bool> TryFill(Process launched, string path, string text, CancellationToken token)
        {
            return Task.Run(async () => {
                var clock = Stopwatch.StartNew();
                while (clock.ElapsedMilliseconds < 5000 && !launched.HasExited) {
                    token.ThrowIfCancellationRequested();
                    var window = Native.GetForegroundWindow();
                    GetWindowThreadProcessId(window, out uint pid);
                    if (pid == launched.Id && LocalApp.Comparer.Equals(path, Native.ExecutableFor(window))) {
                        try {
                            var field = AutomationElement.FocusedElement;
                            if (field != null && field.Current.ProcessId == launched.Id &&
                                field.Current.ControlType == ControlType.Edit && field.Current.HasKeyboardFocus &&
                                field.Current.IsEnabled && !field.Current.IsOffscreen && !field.Current.IsPassword &&
                                field.TryGetCurrentPattern(ValuePattern.Pattern, out var raw)) {
                                var value = (ValuePattern)raw;
                                if (value.Current.IsReadOnly || value.Current.Value != "") return false;
                                await Task.Delay(150, token);
                                if (Native.GetForegroundWindow() != window || launched.HasExited ||
                                    !field.Current.HasKeyboardFocus || field.Current.IsPassword ||
                                    !Automation.Compare(field, AutomationElement.FocusedElement) ||
                                    value.Current.Value != "" || clock.ElapsedMilliseconds >= 5000) return false;
                                token.ThrowIfCancellationRequested();
                                value.SetValue(text);
                                return true;
                            }
                        } catch (ElementNotAvailableException) { return false; }
                          catch (InvalidOperationException) { return false; }
                          catch (COMException) { return false; }
                          catch (ArgumentException) { return false; }
                    }
                    await Task.Delay(100, token);
                }
                return false;
            }, token);
        }
    }
}

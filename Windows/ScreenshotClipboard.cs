using System;
using System.Runtime.InteropServices;

namespace OrbitRing
{
    // Compare sequence numbers only. Never fetch the previous clipboard data.
    internal static class ScreenshotClipboard
    {
        [DllImport("user32.dll")]
        internal static extern uint GetClipboardSequenceNumber();

        internal enum Result { Copied, Changed, Unavailable }

        internal static Result TryCopy(uint initial, uint current, Action write)
        {
            if (initial == 0 || current == 0) return Result.Unavailable;
            if (current != initial) return Result.Changed;
            try {
                write();
                return Result.Copied;
            } catch (ExternalException) {
                // Another process can still have the clipboard open.
                return Result.Unavailable;
            }
        }
    }
}

namespace OrbitRing
{
    // IDs 0..2 are persisted in older settings. Bits 0..2 are left Alt/Ctrl/Shift.
    internal static class TriggerBinding
    {
        public static readonly string[] Labels = {
            "左 Alt", "左 Ctrl", "左 Shift", "左 Alt + Ctrl", "左 Alt + Shift",
            "左 Ctrl + Shift", "左 Alt + Ctrl + Shift", "鼠标中键", "鼠标侧键 1", "鼠标侧键 2"
        };
        private static readonly int[] Masks = { 1, 2, 4, 3, 5, 6, 7, 8, 16, 32 };
        public static bool Valid(int id) => id >= 0 && id < Masks.Length;
        public static bool IsMouse(int id) => Valid(id) && id >= 7;
        public static int Mask(int id) => Masks[id];

        public static int MouseMask(int message, int data)
        {
            if (message == 0x207 || message == 0x208) return 8;
            if (message != 0x20B && message != 0x20C) return 0;
            int button = (data >> 16) & 0xffff;
            return button == 1 ? 16 : button == 2 ? 32 : 0;
        }
    }

    internal sealed class TriggerGate
    {
        private bool blocked;
        private int heldModifiers;
        public void Reset(bool pressed) { blocked = pressed; }

        // The hook starts after polling has detected the full trigger. Windows can
        // repeat its key-downs, but a release followed by a new press between
        // polls is a separate input and must still cancel the gesture.
        public bool InterruptsHold(int message, int key)
        {
            int bit = key == 0xA4 ? 1 : key == 0xA2 ? 2 : key == 0xA0 ? 4 : 0;
            if (message == 0x101 || message == 0x105) { // WM_KEYUP / WM_SYSKEYUP
                heldModifiers &= ~bit;
                return false;
            }
            return (message == 0x100 || message == 0x104) && (heldModifiers & bit) == 0;
        }

        // A partial release commits once. Re-pressing during that release or
        // removing an extra modifier cannot create a second gesture.
        public bool Down(int wanted, int pressed, bool held, out bool conflict)
        {
            conflict = (pressed & ~wanted) != 0;
            if (pressed == 0) { blocked = false; return false; }
            if (conflict || (held && pressed != wanted)) blocked = true;
            if (blocked || pressed != wanted) return false;
            if (!held) heldModifiers = wanted;
            return true;
        }
    }
}

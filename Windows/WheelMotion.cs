using System;

namespace OrbitRing
{
    // Distances are in DIPs. A shifted ring always requires an actual hit inside its bounds.
    internal static class WheelMotion
    {
        // Editor coordinates are relative to the dial center. Unlike a global
        // gesture, an editor drag may never select beyond the visible wheel.
        public static int EditorHit(double x, double y, double diameter, int count)
        {
            double radius = Math.Sqrt(x * x + y * y);
            return count >= 3 && count <= 8 && diameter > 0 && radius > diameter * .17 && radius <= diameter * .5
                ? Aim.Direction(x / diameter, y / diameter, count, -1, diameter) : -1;
        }

        public static double SpanFactor(bool hasGroup) => hasGroup ? 1.64 : 1.08;

        public static double Fit(double size, double spanFactor, double width, double height, double clearance)
        {
            if (RustCore.Enabled) return RustCore.Fit(size, spanFactor, Math.Min(width, height) - 10, clearance, 0);
            double normal = Math.Min(size, Math.Max(1, (Math.Min(width, height) - 10) / spanFactor));
            double margin = normal * spanFactor / 2;
            double blend = Math.Max(0, Math.Min(1, 1 - clearance / margin));
            return Math.Min(normal, Math.Max(240, normal * (1 - .18 * blend)));
        }

        private static double FlickThreshold(double size) => Math.Max(80, size * .28);

        internal static string FlickHint(int size, int delay) =>
            $"按下后立即向目标划出至少 {Math.Ceiling(FlickThreshold(size))} DIP，在 55–{Math.Min(delay, 280)} 毫秒内松键可提前执行。慢一些仍可长按选择，靠近屏幕边缘请长按。";

        public static bool Flick(long ms, double dx, double dy, double size, double spanFactor,
                                 double clearance, bool sameScreen)
        {
            if (!sameScreen || clearance < size * spanFactor / 2 + 1) return false;
            if (RustCore.Enabled) return RustCore.Flick(ms, dx, dy, size) == 1;
            if (ms < 55 || ms > 280) return false;
            double threshold = FlickThreshold(size);
            return dx * dx + dy * dy >= threshold * threshold;
        }
    }

    // Only back off ordinary long holds. A fast flick can finish between two idle ticks.
    internal sealed class TriggerPolling
    {
        private readonly Func<uint?> lastInput;
        private uint? sampledAt;
        private bool idle;

        public TriggerPolling(Func<uint?> lastInput) { this.lastInput = lastInput; }

        public int Interval(bool paused, bool held, bool quick, int delay, uint now, bool diagnosing = false,
                            int trigger = 0, bool drag = false)
        {
            // Mouse down/up already arrive through the button hook. Only the optional
            // file-drag wheel needs Alt + left button samples between mouse gestures.
            bool stop = paused || (!held && !diagnosing && !drag && TriggerBinding.IsMouse(trigger));
            if (stop || held || quick || diagnosing || delay < 200) {
                sampledAt = null;
                idle = false;
                return stop ? 0 : held || quick || diagnosing ? 16 : 32;
            }

            // Sample at most once a second while active and four times a second while idle.
            // A trigger press always takes priority. Both timestamps wrap at 32 bits.
            if (!sampledAt.HasValue || unchecked(now - sampledAt.Value) >= (idle ? 250u : 1000u)) {
                sampledAt = now;
                uint? last = lastInput();
                uint age = last.HasValue ? unchecked(now - last.Value) : 0;
                idle = age >= 30000 && age <= int.MaxValue;
            }
            return idle ? 64 : 32;
        }
    }
}

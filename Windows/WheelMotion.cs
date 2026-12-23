using System;

namespace OrbitRing
{
    // Distances are in DIPs. A shifted ring always requires an actual hit inside its bounds.
    internal static class WheelMotion
    {
        public static double Fit(double size, double spanFactor, double width, double height, double clearance)
        {
            double normal = Math.Min(size, Math.Max(1, (Math.Min(width, height) - 10) / spanFactor));
            double margin = normal * spanFactor / 2;
            double blend = Math.Max(0, Math.Min(1, 1 - clearance / margin));
            return Math.Min(normal, Math.Max(240, normal * (1 - .18 * blend)));
        }

        public static bool Flick(long ms, double dx, double dy, double size, double spanFactor,
                                 double clearance, bool sameScreen)
        {
            if (!sameScreen || clearance < size * spanFactor / 2 + 1 || ms < 55 || ms > 280) return false;
            double threshold = Math.Max(80, size * .28);
            return dx * dx + dy * dy >= threshold * threshold;
        }

        public static int PollMilliseconds(bool paused, bool held, bool quick) =>
            paused ? 0 : held || quick ? 16 : 32;
    }
}

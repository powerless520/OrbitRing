using System;
using System.Linq;
using System.Text;

namespace OrbitRing
{
    internal sealed class GestureTiming
    {
        internal bool Enabled;
        private readonly System.Collections.Generic.Queue<double>[] samples =
            Enumerable.Range(0, 3).Select(_ => new System.Collections.Generic.Queue<double>()).ToArray();
        internal void Add(int stage, double ms)
        {
            if (!Enabled || ms < 0 || double.IsNaN(ms) || double.IsInfinity(ms)) return;
            if (samples[stage].Count == 256) samples[stage].Dequeue();
            samples[stage].Enqueue(ms);
        }
        internal void Clear() { foreach (var group in samples) group.Clear(); }
        internal string Summary {
            get {
                string[] labels = { "按下至触发", "触发至首次窗口更新", "松键至动作回调" };
                var rows = new System.Collections.Generic.List<string>();
                for (int i = 0; i < samples.Length; i++) {
                    var values = samples[i].OrderBy(n => n).ToArray();
                    if (values.Length == 0) continue;
                    string Percentile(int p) => values[(values.Length * p + 99)/100 - 1].ToString("F2", System.Globalization.CultureInfo.InvariantCulture);
                    rows.Add(labels[i] + " · " + values.Length + " 次 · P50 " + Percentile(50) + " / P95 " + Percentile(95) + " ms");
                }
                return string.Join("\n", rows);
            }
        }
    }

    internal sealed class GesturePractice
    {
        internal static readonly string[] Directions = { "上", "右上", "右", "右下", "下", "左下", "左", "左上" };
        internal static readonly int[] Thresholds = { 0, 2, 4, 6 };
        internal static double Margin(double dx, double dy, int count)
        {
            if (count < 3 || (dx == 0 && dy == 0) || double.IsNaN(dx) || double.IsNaN(dy) ||
                double.IsInfinity(dx) || double.IsInfinity(dy)) return 0;
            double width = 360.0 / count, angle = Math.Atan2(dx, -dy) * 180 / Math.PI;
            return Math.Max(0, width / 2 - Math.Abs(Math.IEEERemainder(angle, width)));
        }
        internal static bool Blocks(int threshold, double margin) =>
            threshold > 0 && Thresholds.Contains(threshold) && margin < threshold;
        internal int Total, Errors;
        internal readonly int[] Saved = new int[4], Lost = new int[4];
        internal void Record(bool hit, double margin)
        {
            Total++;
            if (!hit) Errors++;
            for (int i = 1; i < Thresholds.Length; i++)
                if (Blocks(Thresholds[i], margin)) {
                    if (hit) Lost[i]++; else Saved[i]++;
                }
        }
        internal string Summary {
            get {
                var text = new StringBuilder("练习 " + Total + " 次 · 原始错选 " + Errors + " 次");
                for (int i = 1; i < Thresholds.Length; i++)
                    text.Append("\n" + Thresholds[i] + "° · 阻止错选 " + Saved[i] + " 次，取消正确选择 " + Lost[i] + " 次");
                return text.ToString();
            }
        }
    }
}

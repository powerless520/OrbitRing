using System;
using System.Linq;
using System.Text;

namespace OrbitRing
{
    internal sealed class GestureTiming
    {
        private readonly Func<double> clock;
        private double? armed, showing;
        private bool enabled;
        internal bool Enabled {
            get => enabled;
            set { enabled = value; armed = showing = null; }
        }
        internal GestureTiming(Func<double> clock = null)
        {
            this.clock = clock ?? (() => System.Diagnostics.Stopwatch.GetTimestamp() * 1000.0 / System.Diagnostics.Stopwatch.Frequency);
        }
        private readonly System.Collections.Generic.Queue<double>[] samples =
            Enumerable.Range(0, 4).Select(_ => new System.Collections.Generic.Queue<double>()).ToArray();
        internal void Arm()
        {
            if (!Enabled) return;
            armed = clock();
            showing = null;
        }
        internal void Trigger(bool direct)
        {
            if (!Enabled || !armed.HasValue || showing.HasValue) return;
            double now = clock();
            Add(0, now - armed.Value);
            if (direct) armed = null;
            else showing = now;
        }
        internal void Rendered()
        {
            if (!Enabled || !armed.HasValue || !showing.HasValue) return;
            double now = clock();
            Add(1, now - showing.Value);
            Add(3, now - armed.Value);
            armed = showing = null;
        }
        internal void Add(int stage, double ms)
        {
            if (!Enabled || ms < 0 || double.IsNaN(ms) || double.IsInfinity(ms)) return;
            if (samples[stage].Count == 256) samples[stage].Dequeue();
            samples[stage].Enqueue(ms);
        }
        internal void Clear() { armed = showing = null; foreach (var group in samples) group.Clear(); }
        internal string Summary {
            get {
                string[] labels = { "按下至触发", "触发至内容呈现", "松键至动作回调", "唤起总耗时（含长按）" };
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

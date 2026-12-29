using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;

namespace OrbitRing
{
    internal enum StepCondition { Completed, Succeeded, Failed, Contains, EqualsText, NotEmpty }

    internal sealed class StepGraph
    {
        internal static readonly string[] Labels = { "执行完毕", "执行成功", "执行失败", "输出包含", "输出等于", "输出非空" };
        private readonly Dictionary<string, (bool ok, string output)> results =
            new Dictionary<string, (bool, string)>();
        internal readonly SortedSet<int> Omitted = new SortedSet<int>();

        private int succeeded, failed;
        internal bool CanDeliver => RustCore.SupportsAutomation
            ? RustCore.Decision(RustCore.ConfigOp.Deliver, succeeded, failed) == 1
            : succeeded > 0 && failed == 0;

        private static bool MissingParent(PluginStep item) => item.after == null &&
            (item.condition != StepCondition.Completed || item.passOutput || item.match != null);

        internal static void Validate(IList<PluginStep> steps)
        {
            var prior = new Dictionary<string, PluginStep>();
            for (int i = 0; i < steps.Count; i++) {
                string at = "第 " + (i + 1) + " 步 · ";
                var item = steps[i];
                if (item == null) throw new InvalidDataException(at + "缺少步骤。");
                if (item.after != null) {
                    if (!prior.TryGetValue(item.after, out var parent))
                        throw new InvalidDataException(at + "上游已删除或移动到后方，请在流程图中重新选择。");
                    if (item.kind == "wait" || parent.kind == "wait" || !Enum.IsDefined(typeof(StepCondition), item.condition))
                        throw new InvalidDataException(at + "等待步骤不能连线。");
                    if ((item.passOutput || (int)item.condition >= (int)StepCondition.Contains) && !parent.ScriptAction)
                        throw new InvalidDataException(at + "只能从脚本读取输出。");
                    if (item.passOutput && !item.ScriptAction) throw new InvalidDataException(at + "只允许向脚本传递输出。");
                    if ((item.condition == StepCondition.Contains || item.condition == StepCondition.EqualsText) &&
                        (string.IsNullOrEmpty(item.match) || item.match.Length > 256 || Plugin.Unsafe(item.match)))
                        throw new InvalidDataException(at + "请在流程图中填写 1–256 字匹配内容。");
                } else if (MissingParent(item))
                    throw new InvalidDataException(at + "缺少上游步骤。");
                if (item.node != null) {
                    if (!Guid.TryParseExact(item.node, "D", out _) || prior.ContainsKey(item.node))
                        throw new InvalidDataException(at + "流程标识无效。");
                    prior.Add(item.node, item);
                }
            }
        }

        internal bool Allows(PluginStep step, int index, out string input)
        {
            input = null;
            if (MissingParent(step)) throw new InvalidDataException("第 " + (index + 1) + " 步缺少上游步骤。");
            if (step.after == null) return true;
            bool run = results.TryGetValue(step.after, out var value);
            if (run && RustCore.SupportsAutomation) {
                run = RustCore.Decision(RustCore.ConfigOp.Matches, (int)step.condition, value.ok,
                    value.output, step.match ?? "") == 1;
            } else if (run) {
                switch (step.condition) {
                    case StepCondition.Completed: break;
                    case StepCondition.Succeeded: run = value.ok; break;
                    case StepCondition.Failed: run = !value.ok; break;
                    case StepCondition.Contains: run = value.ok && !string.IsNullOrEmpty(step.match) && value.output.Contains(step.match); break;
                    case StepCondition.EqualsText: run = value.ok && !string.IsNullOrEmpty(step.match) && value.output == step.match; break;
                    case StepCondition.NotEmpty: run = value.ok && value.output.Length > 0; break;
                    default: throw new InvalidDataException("无效的上游条件。");
                }
            }
            if (!run) Omitted.Add(index + 1);
            else if (step.passOutput) input = value.output;
            return run;
        }

        internal void Record(PluginStep step, bool success, string output)
        {
            if (!success) failed++;
            else if (step.kind != "wait") succeeded++;
            // A failed invocation must not forward an earlier run's output.
            if (step.node != null) results[step.node] = (success, success ? output ?? "" : "");
        }
        internal static string Caption(PluginStep step, IList<PluginStep> steps)
        {
            if (step.after == null) return "";
            var parent = steps.FirstOrDefault(s => s.node == step.after);
            if (parent == null) return "上游已移除";
            return "第 " + (steps.IndexOf(parent) + 1) + " 步" + Labels[(int)step.condition] +
                (string.IsNullOrEmpty(step.match) ? "" : "「" + step.match + "」") + (step.passOutput ? " · 传递 ORBIT_INPUT" : "");
        }
    }
}

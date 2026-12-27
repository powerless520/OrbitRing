using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;
using System.Text.RegularExpressions;

namespace OrbitRing
{
    [DataContract]
    internal sealed class ScriptField
    {
        internal static readonly string[] Types = { "text", "number", "choice", "multi", "file", "folder", "date", "switch", "current", "selection" };
        internal static readonly string[] Labels = { "文本", "数字", "单选", "多选", "文件", "目录", "日期", "开关", "当前文件夹", "选中文件" };
        [DataMember] public string key = "";
        [DataMember] public string label = "";
        [DataMember] public string type = "text";
        [DataMember] public string options = "";
        internal string[] Choices => (options ?? "").Split('|').Select(s => s.Trim()).Where(s => s.Length > 0).Distinct().ToArray();
        internal string Variable => "ORBIT_" + key;
        internal void Validate()
        {
            if (!Regex.IsMatch(key ?? "", @"\A[A-Z][A-Z0-9_]{0,30}\z") || key == "INPUT" ||
                string.IsNullOrWhiteSpace(label) || label.Length > 64 || Plugin.Unsafe(label) ||
                !Types.Contains(type) || (options ?? "").Length > 512 || Plugin.Unsafe(options ?? ""))
                throw new InvalidDataException("参数须有名称和大写英文代号，可含数字与下划线。INPUT 为保留名称。");
            if ((type == "choice" || type == "multi") && (Choices.Length < 2 || Choices.Length > 24))
                throw new InvalidDataException("单选或多选需要 2–24 个选项，用 | 分隔。");
        }
        internal string Check(string value)
        {
            if (string.IsNullOrWhiteSpace(value) || value.Length > 16000 || value.Contains("\0"))
                throw new InvalidDataException("请填写「" + label + "」，值不能超过 16000 字。");
            if (type == "number" && !decimal.TryParse(value, NumberStyles.Float, CultureInfo.InvariantCulture, out _))
                throw new InvalidDataException(label + " 需要数字。");
            if ((type == "folder" || type == "current") && !Directory.Exists(value) ||
                type == "file" && !File.Exists(value)) throw new InvalidDataException(label + " 路径不存在。");
            return value;
        }
    }

    [DataContract]
    internal sealed class ScriptOptions
    {
        [DataMember] public bool python = false;
        [DataMember] public string interpreter = "";
        [DataMember] public List<ScriptField> fields = new List<ScriptField>();
        internal ScriptOptions Clone() => Json.Read<ScriptOptions>(Json.Write(this), Settings.MaxBytes);
        internal void Validate()
        {
            if (fields == null || fields.Count > 12 || fields.Any(f => f == null) ||
                fields.Select(f => f.key).Distinct().Count() != fields.Count)
                throw new InvalidDataException("最多 12 个参数，代号不能重复。");
            foreach (var field in fields) field.Validate();
            if (!string.IsNullOrEmpty(interpreter) && (!python || LocalApp.Canonical(interpreter) == null ||
                !Regex.IsMatch(Path.GetFileName(interpreter), @"^python(?:3(?:\.\d+)?)?\.exe$", RegexOptions.IgnoreCase)))
                throw new InvalidDataException("请选择本机 Python 3 解释器 python.exe。");
        }
        internal static IEnumerable<string> Candidates()
        {
            string installed = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"Programs\Python");
            if (Directory.Exists(installed))
                foreach (string sub in Directory.GetDirectories(installed, "Python3*").OrderByDescending(v => v))
                    yield return Path.Combine(sub, "python.exe");
            foreach (string dir in (Environment.GetEnvironmentVariable("PATH") ?? "").Split(';')) {
                string absolute = dir.Trim().Trim('"');
                if (Regex.IsMatch(absolute, @"^[A-Za-z]:\\") && absolute.IndexOf("WindowsApps", StringComparison.OrdinalIgnoreCase) < 0)
                    yield return absolute.TrimEnd('\\') + @"\python.exe";
            }
        }
        internal string PythonPath => !string.IsNullOrEmpty(interpreter) ? interpreter : Candidates().FirstOrDefault(File.Exists);
    }

    internal static class ScriptJournal
    {
        private static readonly object Gate = new object();
        private static string FileName => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "OrbitRing", "script-runs.log");
        internal static string[] Read()
        {
            lock (Gate) return File.Exists(FileName) ? File.ReadAllLines(FileName, Encoding.UTF8).Take(100).ToArray() : Array.Empty<string>();
        }
        internal static void Clear() { lock (Gate) File.Delete(FileName); }
        internal static void Append(string name, bool python, string status, long ms)
        {
            if (string.IsNullOrEmpty(name)) return;
            try {
                lock (Gate) {
                    var row = DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss") + "  ·  " + (python ? "Python" : "PowerShell") +
                        "  ·  " + status + "  ·  " + ms + " ms  ·  " + name.Replace('\n',' ').Replace('\r',' ');
                    Directory.CreateDirectory(Path.GetDirectoryName(FileName));
                    File.WriteAllLines(FileName, new[] { row }.Concat(Read()).Take(100), Encoding.UTF8);
                }
            } catch (IOException) { } catch (UnauthorizedAccessException) { }
        }
    }
}

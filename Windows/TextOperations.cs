using System;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text;
using System.Text.RegularExpressions;

namespace OrbitRing
{
    internal enum TextOperation { Translate, Search, Upper, Lower, Json, Timestamp }
    internal enum EpochUnit { Auto, Seconds, Milliseconds }

    internal static class TextOperations
    {
        internal static readonly string[] Titles = { "翻译", "搜索", "大写", "小写", "JSON", "时间戳" };
        internal static readonly string[] Languages = { "zh-CN", "en", "ja", "ko", "fr" };
        internal static readonly string[] Engines = { "https://www.google.com/search?q=", "https://www.bing.com/search?q=", "https://www.baidu.com/s?wd=" };
        internal const int MaxBytes = 65536;
        private static readonly CultureInfo Invariant = CultureInfo.InvariantCulture;

        internal static void Validate(string text)
        {
            if (string.IsNullOrWhiteSpace(text)) throw new InvalidDataException("请先输入文字或使用示例。");
            if (Encoding.UTF8.GetByteCount(text) > MaxBytes) throw new InvalidDataException("输入不能超过 64 KB。");
        }

        internal static string Link(string text, TextOperation operation, int option)
        {
            Validate(text);
            string prefix;
            if (operation == TextOperation.Translate)
                prefix = "https://translate.google.com/?op=translate&sl=auto&tl=" + Languages[option] + "&text=";
            else if (operation == TextOperation.Search) prefix = Engines[option];
            else throw new InvalidOperationException();
            const string error = "编码后的链接不能超过 8 KB。";
            if (text.Length > 8192) throw new InvalidDataException(error);
            string url = prefix + Uri.EscapeDataString(text);
            if (url.Length > 8192) throw new InvalidDataException(error);
            return url;
        }

        internal static string Convert(string text, TextOperation operation, int option = 0)
        {
            Validate(text);
            switch (operation) {
                case TextOperation.Upper: return text.ToUpperInvariant();
                case TextOperation.Lower: return text.ToLowerInvariant();
                case TextOperation.Json: return new JsonFormatter(text, option == 1).Format();
                case TextOperation.Timestamp:
                    long ms = Milliseconds(text.Trim(), (EpochUnit)option);
                    var date = DateTimeOffset.FromUnixTimeMilliseconds(ms);
                    const string format = "yyyy-MM-dd HH:mm:ss.fff";
                    return "本地  " + date.ToLocalTime().ToString(format + " zzz", Invariant) +
                        "\nUTC   " + date.UtcDateTime.ToString(format, Invariant) +
                        "\n秒    " + (ms / 1000m).ToString(ms % 1000 == 0 ? "0" : "0.000", Invariant) +
                        "\n毫秒  " + ms.ToString(Invariant);
                default: throw new InvalidOperationException("请确认后再打开网页。");
            }
        }

        internal static long Milliseconds(string value, EpochUnit unit)
        {
            const string error = "请输入 Unix 秒或毫秒、含时区的 ISO 8601，或本地时间 yyyy-MM-dd HH:mm:ss。";
            if (value.Length > 48) throw new InvalidDataException(error);
            if (Regex.IsMatch(value, @"\A[+-]?[0-9]{1,18}(?:\.[0-9]{1,3})?\z")) {
                bool fraction = value.Contains(".");
                if (fraction && unit == EpochUnit.Milliseconds) throw new InvalidDataException(error);
                var number = decimal.Parse(value, Invariant);
                var ms = unit == EpochUnit.Milliseconds || (unit == EpochUnit.Auto && !fraction && Math.Abs(number) >= 100000000000m)
                    ? number : number * 1000;
                if (ms < -62135596800000m || ms > 253402300799999m) throw new InvalidDataException(error);
                return (long)ms;
            }
            if (Regex.IsMatch(value, @"(?:Z|[+-][0-9]{2}:[0-9]{2})\z") &&
                DateTimeOffset.TryParseExact(value, new[] { "yyyy-MM-dd'T'HH:mm:ssK", "yyyy-MM-dd'T'HH:mm:ss.FFFFFFFK" },
                    Invariant, DateTimeStyles.None, out var iso)) return iso.ToUnixTimeMilliseconds();
            if (DateTime.TryParseExact(value, new[] { "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm:ss.fff" },
                Invariant, DateTimeStyles.None, out var local) && !TimeZoneInfo.Local.IsInvalidTime(local))
                return new DateTimeOffset(local).ToUnixTimeMilliseconds();
            throw new InvalidDataException(error);
        }

        // Copy tokens verbatim, including duplicate keys, escapes and integers beyond double precision.
        private sealed class JsonFormatter
        {
            private static readonly Regex Token = new Regex(
                @"\G[ \r\n\t]*(?<token>""(?:[^""\\\x00-\x1f]|\\(?:[""\\/bfnrt]|u[0-9a-fA-F]{4}))*""|-?(?:0|[1-9][0-9]*)(?:\.[0-9]+)?(?:[eE][+-]?[0-9]+)?|true|false|null|[{}\[\],:]|\z)");
            private readonly StringBuilder output = new StringBuilder();
            private readonly string source;
            private readonly bool compact;
            private int position;
            private string current;
            internal JsonFormatter(string text, bool compact) { source = text; this.compact = compact; }
            private static InvalidDataException Error() => new InvalidDataException("JSON 格式错误，请检查引号、逗号和括号。");
            private void Next()
            {
                var match = Token.Match(source, position);
                if (!match.Success) throw Error();
                position += match.Length;
                current = match.Groups["token"].Value;
            }
            private void Copy() { output.Append(current); Next(); }
            private void Indent(int depth) { if (!compact) output.Append('\n').Append(' ', depth * 2); }
            private void Value(int depth)
            {
                if (current == "" || current == "," || current == ":" || current == "]" || current == "}") throw Error();
                if (current != "{" && current != "[") { Copy(); return; }
                if (depth >= 64) throw new InvalidDataException("JSON 最多支持 64 层嵌套。");
                string end = current == "{" ? "}" : "]";
                Copy();
                if (current != end) {
                    while (true) {
                        Indent(depth + 1);
                        if (end == "}") {
                            if (!current.StartsWith("\"", StringComparison.Ordinal)) throw Error();
                            Copy();
                            if (current != ":") throw Error();
                            Copy();
                            if (!compact) output.Append(' ');
                        }
                        Value(depth + 1);
                        if (current == end) break;
                        if (current != ",") throw Error();
                        Copy();
                    }
                    Indent(depth);
                }
                Copy();
            }
            internal string Format()
            {
                Next(); Value(0);
                if (current != "") throw Error();
                return output.ToString();
            }
        }
    }
}

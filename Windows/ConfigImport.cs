using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Text;
using System.Xml;

namespace OrbitRing
{
    // Detached until the user accepts the native preview. Local permissions never travel.
    internal sealed class ImportDraft
    {
        internal static readonly UTF8Encoding Utf8 = new UTF8Encoding(false, true);
        public Scene Scene { get; private set; }
        public Profile Wheel { get; private set; }
        public string[] Unbound => Scene != null
            ? Scene.recipe.Slots.Except(Scene.bindings.Keys).ToArray()
            : Wheel.All.Where(i => i.kind == "unassigned").Select(i => i.Label).ToArray();
        public string Summary => Scene != null
            ? "新增场景 · " + Scene.recipe.steps.Count + " 步 · 待绑定 " + Unbound.Length + " 项"
            : "新增轮盘 · " + Wheel.All.Count() + " 个分区 · 待配置 " + Unbound.Length + " 项";

        private static string ReadFormat(byte[] data)
        {
            // Limit nesting before either serializer can construct a recursive wheel.
            string format = null;
            using (var reader = JsonReaderWriterFactory.CreateJsonReader(data,
                new XmlDictionaryReaderQuotas { MaxDepth = 16, MaxStringContentLength = Archive.Limit })) {
                while (reader.Read()) {
                    if (reader.Depth != 1 || reader.NodeType != XmlNodeType.Element || reader.LocalName != "format") continue;
                    if (format != null || reader.GetAttribute("type") != "string")
                        throw new InvalidDataException("format 必须是唯一的字符串。");
                    format = reader.ReadString();
                }
            }
            return format;
        }

        internal static string SceneName(string name, Settings model, string excludingId = null)
        {
            var existing = model.scenes.Where(s => excludingId == null || s.id != excludingId).Select(s => s.recipe.name);
            if (RustCore.SupportsScenes) {
                var input = Json.Write(new[] { name }.Concat(existing).ToArray());
                return Utf8.GetString(RustCore.Config(RustCore.ConfigOp.SceneName, input));
            }
            var names = new HashSet<string>(existing, StringComparer.OrdinalIgnoreCase);
            string basis = name.Trim(), candidate = basis;
            for (int n = 2; names.Contains(candidate); n++) {
                string suffix = " (" + n + ")";
                int end = basis.Length;
                if (end + suffix.Length > 32)
                    end = StringInfo.ParseCombiningCharacters(basis).Last(i => i + suffix.Length <= 32);
                candidate = basis.Substring(0, end).TrimEnd() + suffix;
            }
            return candidate;
        }

        public static ImportDraft Preview(string source, Settings model = null)
        {
            if (Utf8.GetByteCount(source ?? "") > Archive.Limit) throw new InvalidDataException("配置超过 512 KB。");
            string input = SceneRecipe.Unwrap(source);
            return Parse(input.StartsWith("orbitring:", StringComparison.Ordinal) ? ImportLink.Decode(input) : input, model);
        }

        public static ImportDraft Parse(string source, Settings model = null, bool localFile = false)
        {
            try {
                if (Utf8.GetByteCount(source ?? "") > Archive.Limit) throw new InvalidDataException("配置超过 512 KB。");
                string json = SceneRecipe.Unwrap(source);
                if (json.Length == 0) throw new InvalidDataException("请先粘贴完整的场景或轮盘 JSON。");
                byte[] data = Utf8.GetBytes(json);
                string format = ReadFormat(data);
                if (format == "OrbitRingScene") {
                    var recipe = SceneRecipe.Parse(json);
                    if (model != null) recipe.name = SceneName(recipe.name, model);
                    return new ImportDraft { Scene = new Scene { recipe = recipe } };
                }
                if (format != "OrbitRing")
                    throw new InvalidDataException("format 应为 OrbitRingScene 或 OrbitRing。");
                // File imports keep the legacy migration of machine-specific actions to placeholders.
                if (!localFile) {
                    var raw = Json.Read<Archive>(data, Archive.Limit);
                    raw.profile?.Validate(true);
                    if (raw.profile != null) {
                        int index = 0;
                        foreach (var item in raw.profile.All) {
                            index++;
                            if (!string.IsNullOrEmpty(item.browserID) ||
                                (item.target.Length != 0 && !(item.kind == "website" && Sector.ValidWeb(item.target)) &&
                                 !((item.kind == "folder" || item.kind == "terminal") && Sector.CommonPath(item.target))))
                                throw new InvalidDataException("第 " + index + " 个分区 · 不接受本机路径、绑定或无效目标。");
                        }
                    }
                }
                var wheel = Archive.Import(data);
                if (model != null) wheel.name = ProfileText.UniqueName(wheel.name, model.profiles);
                return new ImportDraft { Wheel = wheel };
            } catch (Exception e) when (e is SerializationException || e is XmlException ||
                e is ArgumentException || e is FormatException || e is OverflowException) {
                throw new InvalidDataException("无法解析配置，请检查 JSON 编码、字段类型和括号。", e);
            }
        }
    }

    internal static class ImportLink
    {
        private const string Prefix = "orbitring://import?data=";
        public const int Limit = 8000;
        private const string TooLong = "链接过长，请改用「粘贴并预览」。";

        private static string Encode(byte[] bytes) =>
            Convert.ToBase64String(bytes).TrimEnd('=').Replace('+', '-').Replace('/', '_');

        public static string Create(string json)
        {
            // Re-encode the validated portable data only. Never forward ignored input fields.
            var draft = ImportDraft.Preview(json);
            byte[] payload = draft.Scene != null ? draft.Scene.recipe.Encoded() : Archive.Export(draft.Wheel);
            return FromPortable(payload);
        }

        public static string ForWheel(Profile profile) => FromPortable(Archive.Export(profile));

        public static string ForScene(SceneRecipe recipe) => FromPortable(recipe.Encoded());

        private static string FromPortable(byte[] payload)
        {
            string link = Prefix + Encode(payload);
            if (link.Length > Limit) throw new InvalidDataException(TooLong);
            return link;
        }

        public static string Decode(string link)
        {
            if (link == null || !link.StartsWith(Prefix, StringComparison.Ordinal))
                throw new InvalidDataException("仅支持 orbitring://import?data= 导入链接。");
            if (link.Length > Limit) throw new InvalidDataException(TooLong);
            string token = link.Substring(Prefix.Length);
            const string invalid = "链接需要唯一且有效的 UTF-8 base64url 参数 data。";
            if (token.Length == 0 || token.Length % 4 == 1 || token.Any(c =>
                !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-' || c == '_')))
                throw new InvalidDataException(invalid);
            try {
                byte[] data = Convert.FromBase64String(token.Replace('-', '+').Replace('_', '/').PadRight((token.Length + 3) / 4 * 4, '='));
                if (Encode(data) != token) throw new InvalidDataException(invalid);
                return ImportDraft.Utf8.GetString(data);
            } catch (Exception e) when (e is FormatException || e is DecoderFallbackException) {
                throw new InvalidDataException(invalid, e);
            }
        }
    }

    internal sealed class ImportHistory
    {
        private readonly Settings model;
        private readonly Action<Settings> persist;
        private Settings previous;
        private byte[] after;
        private ImportDraft approved;
        private byte[] revision;
        private string ticket;
        private DateTime expires;

        public ImportHistory(Settings model, Action<Settings> persist)
        {
            this.model = model;
            this.persist = persist;
        }

        public void Revoke() { approved = null; revision = null; ticket = null; }

        // A later edit can restore the same settings bytes. It must not revive an old approval.
        public void SettingsChanged()
        {
            if (approved == null && previous == null) return;
            byte[] current = Json.Write(model);
            if (approved != null && !revision.SequenceEqual(current)) Revoke();
            if (previous != null && !after.SequenceEqual(current)) { previous = null; after = null; }
        }

        public string Approve(ImportDraft draft)
        {
            approved = draft;
            revision = Json.Write(model);
            expires = DateTime.UtcNow.AddMinutes(5);
            return ticket = Guid.NewGuid().ToString("N");
        }

        public void Apply(string id)
        {
            if (approved == null || id != ticket || DateTime.UtcNow >= expires || !revision.SequenceEqual(Json.Write(model)))
                throw new InvalidDataException("草稿未获批准、已过期或设置已改变，请重新预览。");
            var draft = approved;
            Revoke();
            Commit(draft);
        }

        public void Commit(ImportDraft draft)
        {
            var before = model.Snapshot();
            var next = model.Snapshot();
            if (draft.Scene != null) next.scenes.Add(draft.Scene);
            else {
                next.profiles.Add(draft.Wheel);
                next.current = next.profiles.Count - 1;
            }
            var bytes = Json.Write(next);
            Settings.Load(bytes);
            persist(next);
            previous = before;
            after = bytes;
            if (draft.Scene != null) model.scenes.Add(draft.Scene);
            else { model.profiles.Add(draft.Wheel); model.current = next.current; }
            Revoke();
        }

        public bool CanUndo => previous != null && after.SequenceEqual(Json.Write(model));

        public void Undo()
        {
            if (!CanUndo) throw new InvalidDataException("导入后设置已改变，无法直接撤销。");
            persist(previous);
            model.scenes = previous.scenes;
            model.profiles = previous.profiles;
            model.current = previous.current;
            previous = null;
            after = null;
            Revoke();
        }
    }
}

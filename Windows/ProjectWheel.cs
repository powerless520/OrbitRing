using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;

namespace OrbitRing
{
    // This transient dial is never inserted into Settings.profiles.
    internal sealed class ProjectWheel
    {
        internal readonly LayoutWorkspace Link;
        internal readonly string Name, Command;
        private readonly byte[] source;

        private ProjectWheel(InstalledPlugin entry, WorkflowDraft draft, LayoutWorkspace link)
        {
            Link = link;
            Name = entry.manifest.name;
            Command = draft.Current.name;
            source = Json.Write(entry);
        }

        internal static IEnumerable<ProjectWheel> Choices(IEnumerable<InstalledPlugin> plugins)
        {
            foreach (var entry in plugins.Where(p => p.enabled && !string.IsNullOrEmpty(p.project))) {
                var draft = new WorkflowDraft(entry.manifest, entry);
                for (int i = 0; i < draft.File.commands.Count; i++) {
                    draft.Select(i);
                    var link = LayoutWorkspace.From(draft);
                    if (link != null) yield return new ProjectWheel(entry, draft, link);
                }
            }
        }

        internal bool Current(Settings settings) => settings.plugins.Any(p => p.enabled &&
            Link.reference.StartsWith(p.manifest.id + "/", StringComparison.Ordinal) && source.SequenceEqual(Json.Write(p)));

        internal static bool ValidDocument(string value) => !string.IsNullOrWhiteSpace(value) &&
            value.Length <= 2048 && !value.Any(char.IsWhiteSpace) && Sector.ValidWeb(value);

        internal List<Sector> Items(string document, string terminal) => new List<Sector> {
            new Sector("terminal", "终端", Link.directory) { terminalOverride = terminal },
            ValidDocument(document) ? new Sector("website", "文档", document) : new Sector("unassigned", "待配置"),
            new Sector("plugin", "进入工作区", Link.reference),
            new Sector("folder", "目录", Link.directory),
            new Sector("application", "编辑器", Link.editor)
        };
    }

    internal sealed class ProjectWheelSelection
    {
        [DataContract]
        private sealed class Document
        {
            [DataMember] internal LayoutWorkspace link;
            [DataMember] internal string address;
        }

        internal sealed class Press
        {
            internal ProjectWheel Project;
            internal int Generation;
            internal string Terminal;
            internal Profile Profile;
        }

        private readonly string file;
        private List<Document> documents = new List<Document>();
        private int generation;
        internal ProjectWheel Selected { get; private set; }

        internal ProjectWheelSelection(string directory)
        {
            file = Path.Combine(directory, "project-documents.json");
            if (!File.Exists(file)) return;
            try {
                documents = Json.Read<List<Document>>(File.ReadAllBytes(file), Settings.MaxBytes);
                if (documents == null || documents.Any(d => d?.link == null || !ProjectWheel.ValidDocument(d.address)))
                    throw new InvalidDataException();
            } catch (Exception) {
                documents = new List<Document>();
                file = null;
            }
        }

        internal string Address(ProjectWheel option) => documents.FirstOrDefault(d => d.link.Same(option.Link))?.address ?? "";

        internal void Save(ProjectWheel option, string input)
        {
            if (file == null) throw new InvalidDataException("无法读取本机项目文档配置，已保留原文件。");
            string address = input.Trim();
            if (address != "" && !ProjectWheel.ValidDocument(address))
                throw new InvalidDataException("请填写不含账号、密码或空格的 HTTP 或 HTTPS 网址，或留空清除。");
            var next = documents.Where(d => d.link.reference != option.Link.reference).ToList();
            if (address != "") next.Add(new Document { link = option.Link, address = address });
            byte[] data = Json.Write(next);
            if (data.Length > Settings.MaxBytes) throw new InvalidDataException("项目文档配置过大。");
            Directory.CreateDirectory(Path.GetDirectoryName(file));
            string tmp = file + "." + Guid.NewGuid().ToString("N") + ".tmp";
            try {
                File.WriteAllBytes(tmp, data);
                if (File.Exists(file)) File.Replace(tmp, file, null);
                else File.Move(tmp, file);
            } finally { if (File.Exists(tmp)) File.Delete(tmp); }
            documents = next;
            generation++;
        }

        internal void Select(ProjectWheel choice) { Selected = choice; generation++; }

        private static bool Inherits(Settings settings, string path) => settings.Resolve(path) != null &&
            !settings.rules.Any(r => LocalApp.Comparer.Equals(r.executable, LocalApp.Canonical(path)));

        internal Press Arm(Settings settings, string path)
        {
            if (Selected == null || !Inherits(settings, path)) return null;
            return new Press { Project = Selected, Generation = generation, Terminal = settings.terminalPath,
                Profile = new Profile(Selected.Name, Selected.Items(Address(Selected), settings.terminalPath)) };
        }

        internal bool Valid(Press shot, Settings settings, string path) => shot.Generation == generation &&
            shot.Project == Selected && shot.Terminal == settings.terminalPath && Inherits(settings, path) &&
            shot.Project.Current(settings);
    }
}

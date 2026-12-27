using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.Serialization;
using System.Text;

namespace OrbitRing
{
    [DataContract]
    internal sealed class ScriptDraft
    {
        [DataMember(IsRequired = true)] public string name;
        [DataMember(IsRequired = true)] public string language;
        [DataMember(IsRequired = true)] public string code;
        [DataMember(IsRequired = true)] public List<ScriptField> fields;
        internal LocalScript Make(string category)
        {
            if (fields == null || (language != "python" && language != "powershell"))
                throw new InvalidDataException("请提供 python 或 powershell 脚本及 fields 参数数组。");
            var item = new LocalScript { name = name, category = category, code = code,
                options = new ScriptOptions { python = language == "python", fields = fields } };
            item.Validate();
            return item;
        }
        internal static LocalScript Parse(string text)
        {
            var source = Encoding.UTF8.GetBytes(SceneRecipe.Unwrap(text));
            if (source.Length == 0 || source.Length > Plugin.Limit) throw new InvalidDataException("请粘贴 64 KB 以内的 JSON 草稿。");
            var draft = Json.Read<ScriptDraft>(source, Plugin.Limit);
            if (draft == null) throw new InvalidDataException("无效的脚本草稿。");
            return draft.Make("AI 草稿");
        }

        internal static string Prompt(string task, string language) =>
            "请为 Windows OrbitRing 生成 " + language + " 脚本及参数表单。需求：" + task +
            "\n信息不足时先用选择题确认。最终只返回单个 JSON 对象，格式参考 " +
            "{\"name\":\"文件检查\",\"language\":\"python\",\"code\":\"import os\\nprint(os.environ['ORBIT_DIR'])\",\"fields\":[{\"key\":\"DIR\",\"label\":\"工作目录\",\"type\":\"folder\",\"options\":\"\"}]}。" +
            "\nlanguage 使用 python 或 powershell。代码不超过 16 KB，不使用交互输入。参数最多 12 个，key 为大写英文代号，不使用 INPUT。通过环境变量 ORBIT_代号 读取，禁止拼接执行命令。" +
            "\ntype 支持 text、number、choice、multi、file、folder、date、switch、current（资源管理器当前目录）、selection（选中路径）。单选和多选用 options 的 | 分隔选项，多选及选中路径为 JSON 数组，开关是 1 或 0，日期 yyyy-MM-dd。脚本默认只读，不删除或覆盖文件，不联网，不处理凭证，出错时用非零退出码。";

        internal static IEnumerable<LocalScript> Samples()
        {
            ScriptField Field(string key, string label, string type) => new ScriptField { key = key, label = label, type = type };
            LocalScript Example(string category, string name, bool py, string source, params ScriptField[] args) =>
                new ScriptDraft { name = name, language = py ? "python" : "powershell", code = source,
                    fields = args.ToList() }.Make(category);
            yield return Example("办公", "所选文件清单", false,
                "$items = $env:ORBIT_FILES | ConvertFrom-Json\nforeach ($item in $items) { Get-Item -LiteralPath $item -ErrorAction Stop | Select-Object Name, Length, LastWriteTime }",
                Field("FILES", "选中要统计的文件", "selection"));
            yield return Example("摄影", "素材格式与容量统计", true,
                "import os, collections, pathlib\nsizes = collections.Counter()\nfor f in pathlib.Path(os.environ['ORBIT_DIR']).iterdir():\n    if f.is_file(): sizes[f.suffix.lower() or '无后缀'] += f.stat().st_size\nfor ext, n in sizes.most_common(): print(ext, round(n/1048576, 2), 'MB')",
                Field("DIR", "素材目录", "current"));
            yield return Example("财务", "CSV 列合计", true,
                "import os, csv, decimal\nwith open(os.environ['ORBIT_FILE'], encoding='utf-8-sig', newline='') as f:\n    rows = csv.DictReader(f)\n    col = os.environ['ORBIT_COLUMN']\n    if col not in (rows.fieldnames or []): raise ValueError('找不到指定列')\n    print(sum(decimal.Decimal(row[col].strip()) for row in rows))",
                Field("FILE", "UTF-8 CSV 表格", "file"), Field("COLUMN", "金额列名", "text"));
            yield return Example("教学", "作业缺交名单", true,
                "import os, pathlib\nnames = pathlib.Path(os.environ['ORBIT_LIST']).read_text(encoding='utf-8-sig').splitlines()\nfiles = {f.stem for f in pathlib.Path(os.environ['ORBIT_DIR']).iterdir() if f.is_file()}\nprint('未匹配：', ', '.join(n.strip() for n in names if n.strip() and n.strip() not in files) or '无')",
                Field("LIST", "UTF-8 名单，每行一个姓名", "file"), Field("DIR", "作业目录，文件名应为姓名", "folder"));
            yield return Example("运营", "发布前素材检查", false,
                "$ErrorActionPreference = 'Stop'\n$all = Get-ChildItem -File -LiteralPath $env:ORBIT_DIR\nforeach ($ext in ($env:ORBIT_TYPES | ConvertFrom-Json)) { Write-Output ($ext + ' 文件数 ' + @($all | Where-Object Extension -eq $ext).Count) }",
                Field("DIR", "发布目录", "folder"), new ScriptField { key="TYPES", label="检查格式", type="multi", options=".mp4|.jpg|.png|.srt" });
            yield return Example("开发", "工作目录检查", false,
                "Write-Output $env:ORBIT_DIR", Field("DIR", "当前项目", "current"));
            yield return Example("编排", "显示上游结果", false, "Write-Output $env:ORBIT_INPUT");
        }
    }
}

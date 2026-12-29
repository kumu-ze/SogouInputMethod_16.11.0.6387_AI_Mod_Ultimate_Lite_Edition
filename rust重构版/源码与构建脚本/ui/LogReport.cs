// 分享副本与原始日志分离。只使用当前窗口已加载的文本，不扫描其他文件或导出注册表。
namespace SgSetup {
    using System;
    using System.Collections.Generic;
    using System.IO;
    using System.Text;
    using System.Text.RegularExpressions;

    public sealed class LogReport {
        readonly string original, edition, source, version;
        readonly DateTime created;
        readonly List<LogEntry> entries = new List<LogEntry>();
        internal List<LogEntry> Entries { get { return entries; } }

        public LogReport(string content, string productVersion, string package, string origin) {
            original = content ?? "";
            version = productVersion;
            edition = package;
            source = origin;
            created = DateTime.Now;
            foreach (string line in Regex.Split(original, @"\r\n|\n|\r"))
                if (!String.IsNullOrWhiteSpace(line)) entries.Add(new LogEntry(line));
        }

        public string SuggestedName {
            get {
                string kind = edition == "无组件版" ? "Lite" : "Full";
                return String.Format("Sogou-R4-{0}-{1}-{2:yyyyMMdd-HHmmss}.txt", version, kind, created);
            }
        }

        // 登录名、共享路径和凭据可能出现在系统返回的错误里。仅在导出或复制摘要时处理。
        static string Mask(string value) {
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            if (home.Length > 3)
                value = Regex.Replace(value, Regex.Escape(home) + @"(?=[\\/]|$)", "%USERPROFILE%", RegexOptions.IgnoreCase);
            value = Regex.Replace(value, @"(?i)([a-z]:[\\/](?:users|用户|documents and settings)[\\/])[^\\/""\r\n<>|:：]+", "$1<用户>");
            value = Regex.Replace(value, @"(?i)\\\\(?:\?\\unc\\)?[^\\/\s?]+\\[^\\/""\r\n<>|:：]+", @"\\<主机>\<共享目录>");
            value = Regex.Replace(value, @"(?i)\bS-1-5-21-(?:\d+-){3}\d+\b", "<用户 SID>");
            value = Regex.Replace(value, @"(?i)(\b(?:access_token|token|password|api_key|secret)\s*[=:]\s*)(?:""[^""\r\n]*""|'[^'\r\n]*'|[^\s&;]+)", "$1<隐藏>");
            return Regex.Replace(value, @"(?i)(\bauthorization[ \t]*:[ \t]*)[^\r\n]+", "$1<隐藏>");
        }

        // 只在用户主动请求分享时读取版本号。旧安装日志只能说明当前使用的是哪个查看器。
        static string WindowsVersion() {
            const string key = @"HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\Windows NT\CurrentVersion";
            try {
                string build = Convert.ToString(Microsoft.Win32.Registry.GetValue(key,"CurrentBuildNumber",""));
                string revision = Convert.ToString(Microsoft.Win32.Registry.GetValue(key,"UBR",""));
                if (build.Length > 0) return "Windows x64  " + build + (revision.Length == 0 ? "" : "." + revision);
            } catch (System.Security.SecurityException) {
            } catch (UnauthorizedAccessException) {
            } catch (IOException) { }
            return "Windows x64";
        }

        string Context(string prefix) {
            return new StringBuilder()
                .AppendLine(prefix + "当前向导　搜狗拼音 " + version + " · " + edition + " · R4 · Rust __COREVERSION__")
                .AppendLine(prefix + "向导编号　@SG_WIZARD_ID@")
                .AppendLine(prefix + "当前系统　" + WindowsVersion())
                .AppendLine(prefix + "日志来源　" + source)
                .AppendLine(prefix + "查看时间　" + created.ToString("yyyy-MM-dd HH:mm:ss zzz"))
                .ToString();
        }

        public string Text() {
            return Context("") + Environment.NewLine + "—— 完整窗口记录（分享副本）——" +
                   Environment.NewLine + Mask(original);
        }

        // 附上相关步骤而非自行推断故障原因。没有标记时取最后几行，保留手动补充空间。
        public string Issue() {
            var selected = new SortedSet<int>();
            int lastStep = -1;
            // 从末尾按类型取最多 8 条，优先保留错误，最后恢复原始的时间顺序。
            for (int i = entries.Count-1; i >= 0; i--) {
                if (lastStep < 0 && entries[i].Kind == LogKind.Step) lastStep = i;
                if (entries[i].Kind == LogKind.Error && selected.Count < 8) selected.Add(i);
            }
            for (int i = entries.Count-1; i >= 0 && selected.Count < 8; i--)
                if (entries[i].Kind == LogKind.Notice) selected.Add(i);
            int tail = selected.Count == 0 ? 6 : 2;
            if (lastStep >= 0) selected.Add(lastStep);
            for (int i = Math.Max(0, entries.Count-tail); i < entries.Count; i++) selected.Add(i);

            var text = new StringBuilder();
            text.AppendLine("### 问题现象").AppendLine("（请补充实际表现和预期结果）").AppendLine()
                .AppendLine("### 复现步骤").AppendLine("1. （请补充触发问题的操作）").AppendLine()
                .AppendLine("### 运行环境").Append(Context("- ")).AppendLine()
                .AppendLine("### 相关日志").AppendLine("~~~text");
            foreach (int index in selected) {
                string line = Mask(entries[index].Source).Replace("~~~", "～ ～ ～");
                if (line.Length > 540)
                    line = line.Substring(0, Char.IsHighSurrogate(line[539]) ? 539 : 540) + "…";
                text.AppendLine(line);
            }
            return text.AppendLine("~~~").ToString();
        }

        public void Save(string path) {
            if (!String.Equals(Path.GetExtension(path),".txt",StringComparison.OrdinalIgnoreCase))
                throw new IOException("请使用 .txt 扩展名。");
            // 显式选择另一个文件名，避免把原有诊断日志或其他文件覆盖掉。
            byte[] data = new UTF8Encoding(false).GetBytes(Text());
            using (var file = new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None)) {
                byte[] bom = Encoding.UTF8.GetPreamble();
                file.Write(bom,0,bom.Length);
                file.Write(data,0,data.Length);
            }
        }
    }
}

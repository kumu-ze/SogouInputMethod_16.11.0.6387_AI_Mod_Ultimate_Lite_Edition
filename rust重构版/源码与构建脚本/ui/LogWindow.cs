// 日志界面只接收字符串。过滤结果不回写文件，也不用于判定安装结果。
namespace SgSetup {
    using System;
    using System.Collections.Generic;
    using System.Drawing;
    using System.Text.RegularExpressions;
    using System.Runtime.InteropServices;
    using System.Windows.Forms;

    internal enum LogKind { Detail, Step, Notice, Error, Pass }

    internal sealed class LogEntry {
        static readonly Regex stamp = new Regex(@"^\s*(\d{4}-\d\d-\d\d \d\d:\d\d:\d\d)\s+");
        static readonly Regex step = new Regex(@"^\[(\d+[a-z]?)/(\d+)\]\s*", RegexOptions.IgnoreCase);
        public readonly string Text, Time, Number, Source;
        public readonly LogKind Kind;
        public int Top, Height;

        public LogEntry(string line) {
            Source = line;
            var when = stamp.Match(line);
            Time = when.Success ? when.Groups[1].Value.Substring(5) : "";
            Text = line.Substring(when.Length).Trim();
            var match = step.Match(Text);
            if (match.Success) {
                Kind = LogKind.Step;
                Number = match.Groups[1].Value + " / " + match.Groups[2].Value;
                Text = Text.Substring(match.Length);
            } else if (Regex.IsMatch(Text, @"^(\[提示\]|\[警告\]|提示|警告)")) {
                // 消息本身可能带有“失败”，优先保留向导为非致命提示指定的级别。
                Kind = LogKind.Notice;
                Text = Regex.Replace(Text, @"^(\[提示\]|\[警告\]|提示\s+|警告\s+)\s*", "");
            } else if (Regex.IsMatch(Text, @"^(\[错误\]|错误|×|✗|ERROR\b)|失败|拒绝访问|未通过|(?:安装|修复|卸载|自检|恢复)未完成|操作中止|os error \d+",RegexOptions.IgnoreCase)) {
                Kind = LogKind.Error;
                Text = Regex.Replace(Text, @"^(\[错误\]|错误\s+|×|✗)\s*", "");
            } else if (Regex.IsMatch(Text, @"保留已变更|被占用|未移除|无法核对|未完成")) {
                Kind = LogKind.Notice;
            } else if (Regex.IsMatch(Text, @"^[√✓✔]")) {
                Kind = LogKind.Pass;
                Text = Text.Substring(1).TrimStart();
            }
            if (Text.Length == 0) Text = line.Trim();
        }
    }

    // 共用一个滚动面板，长日志不会为每行创建一个窗口句柄。
    internal sealed class LogFeed : ScrollableControl {
        readonly Font stepFont = new Font("Microsoft YaHei UI", 15, FontStyle.Bold, GraphicsUnit.Pixel);
        readonly Font small = new Font("Microsoft YaHei UI", 12, FontStyle.Regular, GraphicsUnit.Pixel);
        readonly Color accent;
        readonly List<LogEntry> visibleRows = new List<LogEntry>();
        const TextFormatFlags layout = TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding |
            TextFormatFlags.WordBreak | TextFormatFlags.TextBoxControl;
        int lineWidth;
        string empty;

        public LogFeed(Color theme) {
            accent = theme;
            AutoScroll = true;
            BackColor = Color.White;
            DoubleBuffered = true;
            TabStop = true;
            Font = new Font("Microsoft YaHei UI",14,GraphicsUnit.Pixel);
            AccessibleName = "分步日志，切换到原文可选取文本";
            SetStyle(ControlStyles.Selectable | ControlStyles.ResizeRedraw, true);
        }

        public int Filter(List<LogEntry> list, int category, string query) {
            visibleRows.Clear();
            foreach (var item in list) {
                if (category == 1 && item.Kind != LogKind.Notice) continue;
                if (category == 2 && item.Kind != LogKind.Error) continue;
                if (item.Source.IndexOf(query, StringComparison.OrdinalIgnoreCase) < 0) continue;
                visibleRows.Add(item);
            }
            empty = list.Count == 0 ? "暂无安装或维护记录" : query.Length > 0 ? "没有找到匹配的记录" :
                category == 1 ? "没有提示记录" : "没有错误记录";
            AutoScrollPosition = Point.Empty;
            Measure();
            return visibleRows.Count;
        }

        protected override void OnSizeChanged(EventArgs e) {
            base.OnSizeChanged(e);
            if (visibleRows != null) Measure();
        }

        void Measure() {
            // 预留滚动条，无论出现与否均用相同宽度测量与绘制。
            int width = Math.Max(200, Width - SystemInformation.VerticalScrollBarWidth);
            int top = 8;
            lineWidth = width - 110;
            foreach (var row in visibleRows) {
                bool step = row.Kind == LogKind.Step;
                int available = lineWidth - (row.Time.Length > 0 ? 104 : 0);
                Size text = TextRenderer.MeasureText(row.Text, step ? stepFont : Font,
                    new Size(available, Int32.MaxValue), layout);
                row.Top = top;
                row.Height = Math.Max(20,text.Height) + (step ? 24 : 14);
                top += row.Height;
            }
            AutoScrollMinSize = new Size(0, top + 8);
            Invalidate();
        }

        protected override bool IsInputKey(Keys key) {
            if (key == Keys.Up || key == Keys.Down || key == Keys.PageUp || key == Keys.PageDown ||
                key == Keys.Home || key == Keys.End) return true;
            return base.IsInputKey(key);
        }
        protected override void OnKeyDown(KeyEventArgs e) {
            int at = -AutoScrollPosition.Y;
            switch(e.KeyCode) {
                case Keys.Up: at -= 38; break;
                case Keys.Down: at += 38; break;
                case Keys.PageUp: at -= Height - 38; break;
                case Keys.PageDown: at += Height - 38; break;
                case Keys.Home: at = 0; break;
                case Keys.End: at = AutoScrollMinSize.Height; break;
                default: base.OnKeyDown(e); return;
            }
            AutoScrollPosition = new Point(0, Math.Max(0,at));
            e.Handled = true;
        }
        protected override void OnMouseDown(MouseEventArgs e) { base.OnMouseDown(e); Focus(); }
        protected override void OnScroll(ScrollEventArgs se) { base.OnScroll(se); Invalidate(); }

        protected override void OnPaint(PaintEventArgs e) {
            Graphics g = e.Graphics;
            const TextFormatFlags center = TextFormatFlags.NoPrefix | TextFormatFlags.HorizontalCenter |
                TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine;
            if (visibleRows.Count == 0) {
                Draw.Glyph(g,new Rectangle(0,Height/2-45,Width,36),"\uE8A5",accent,30);
                TextRenderer.DrawText(g,empty,Font,new Rectangle(0,Height/2+1,Width,36),
                    Color.FromArgb(80,96,117),center);
                return;
            }
            foreach (var line in visibleRows) {
                int y = line.Top + AutoScrollPosition.Y;
                if (y+line.Height < 0) continue;
                if (y > Height) break;
                bool step = line.Kind == LogKind.Step;
                Color ink = step ? Color.FromArgb(31,44,64) : Color.FromArgb(74,92,113);
                Color mark = accent;
                string badge = line.Number;
                if (line.Kind == LogKind.Error) { mark=Color.FromArgb(177,44,62); badge="错误"; ink=mark; }
                if (line.Kind == LogKind.Notice) { mark=Color.FromArgb(155,86,12); badge="提示"; ink=mark; }
                if (line.Kind == LogKind.Pass) { mark=Color.FromArgb(20,127,101); badge="通过"; }
                int mid = y + line.Height/2;
                if (step && line.Top > 8) {
                    using (var pen = new Pen(Color.FromArgb(235,239,243))) g.DrawLine(pen,15,y,Width-20,y);
                }
                if (!String.IsNullOrEmpty(badge)) {
                    Draw.Box(g, new RectangleF(14,mid-12,59,24),7,Color.FromArgb(23,mark),Color.Transparent);
                    TextRenderer.DrawText(g,badge,small,new Rectangle(14,mid-12,59,24),mark,center);
                } else {
                    Draw.Box(g,new RectangleF(41,mid-2,5,5),2.5f,Color.FromArgb(170,186,199),Color.Transparent);
                }
                int space = lineWidth;
                if (line.Time.Length > 0) {
                    space -= 104;
                    TextRenderer.DrawText(g,line.Time,small,new Rectangle(87+space,mid-12,111,24),
                        Color.FromArgb(99,117,138),center);
                }
                int pad = step ? 12 : 7;
                TextRenderer.DrawText(g,line.Text,step ? stepFont : Font,
                    new Rectangle(87,y+pad,space,line.Height-pad),ink,layout);
            }
        }
        protected override void Dispose(bool disposing) {
            if (disposing) { stepFont.Dispose(); small.Dispose(); }
            base.Dispose(disposing);
        }
    }

    public sealed class LogWindow : Window {
        readonly LogReport report;
        readonly List<LogEntry> entries;
        readonly List<Action> filters = new List<Action>();
        readonly LogFeed feed;
        readonly TextBox raw, search;
        readonly Label count;
        readonly Surface searchFrame;
        readonly Action copy, export;
        readonly Color accent;
        readonly string original;
        int category;

        public LogWindow(string text, string version, string edition, string source, Color theme, Size size) : base(true, true) {
            SuspendLayout();
            Text = "安装与维护日志";
            StartPosition = FormStartPosition.CenterParent;
            MinimumSize = new Size(610,384);
            ClientSize = size;
            accent = theme;
            original = text ?? "";
            report = new LogReport(original, version, edition, source);
            entries = report.Entries;
            int notices = 0, errors = 0;
            foreach (var entry in entries) {
                if (entry.Kind == LogKind.Error) errors++;
                if (entry.Kind == LogKind.Notice) notices++;
            }
            int w = ClientSize.Width, h = ClientSize.Height;
            var icon = new Surface { Radius=13, BackColor=Draw.Tint(theme, 18) };
            icon.SetBounds(25,23,46,46);
            icon.Controls.Add(new Symbol { Dock=DockStyle.Fill, Text="\uE8A5", ForeColor=accent,
                Font=new Font("Segoe UI",23,GraphicsUnit.Pixel),BackColor=Color.Transparent });
            Controls.Add(icon);
            EnableDrag(icon.Controls[0]);
            EnableDrag(LabelAt(84,17,w-232,34,Text,20,true));
            string product = "搜狗拼音 " + version + "   ·   " + edition + "   /   " + source;
            EnableDrag(LabelAt(85,51,w-185,22,product,13,false));
            AddCaptionButtons(this,16,16);
            int x = 24;
            string[] names = { "全部  " + entries.Count, "提示  " + notices, "错误  " + errors, "原文" };
            for (int i = 0; i < names.Length; i++) {
                int index = i;
                int width = i == 3 ? 62 : 88;
                var button = ButtonAt(x,88,width,35,names[i],"filter");
                button.Click += delegate { SelectFilter(index); };
                filters.Add(button);
                x += width + 4;
            }
            searchFrame = new Surface { BackColor=Color.White, Edge=Outlines.Field, Radius=10 };
            searchFrame.SetBounds(x+12,88,w-x-36,35);
            searchFrame.Anchor = AnchorStyles.Left | AnchorStyles.Top | AnchorStyles.Right;
            Controls.Add(searchFrame);
            searchFrame.Controls.Add(new Symbol { Text="\uE721",Bounds=new Rectangle(9,5,24,25),
                ForeColor=Color.FromArgb(102,121,143),Font=new Font("Segoe UI",15,GraphicsUnit.Pixel) });
            search = new TextBox { BorderStyle=BorderStyle.None,Font=new Font("Microsoft YaHei UI",14,GraphicsUnit.Pixel),
                AccessibleName="搜索日志", Name="LogSearch" };
            search.SetBounds(77,8,searchFrame.Width-90,22);
            search.Anchor = AnchorStyles.Left | AnchorStyles.Top | AnchorStyles.Right;
            searchFrame.Controls.Add(search);
            var prompt = new Label { Text="搜索", Font=search.Font, ForeColor=Color.FromArgb(96,116,139),
                BackColor=Color.White, TextAlign=ContentAlignment.MiddleLeft, Bounds=new Rectangle(33,5,40,25) };
            searchFrame.Controls.Add(prompt);
            prompt.Click += delegate { search.Focus(); };
            searchFrame.Click += delegate { search.Focus(); };
            search.Enter += delegate { searchFrame.Edge=theme; searchFrame.Invalidate(); };
            search.Leave += delegate { searchFrame.Edge=Outlines.Field; searchFrame.Invalidate(); };
            search.TextChanged += delegate { RefreshRows(); };

            feed = new LogFeed(theme);
            feed.SetBounds(10,137,w-20,h-215);
            feed.Anchor = AnchorStyles.Left | AnchorStyles.Top | AnchorStyles.Right | AnchorStyles.Bottom;
            Controls.Add(feed);
            raw = new TextBox { Multiline=true, ReadOnly=true, WordWrap=false, BorderStyle=BorderStyle.None,
                ScrollBars=ScrollBars.Both, Font=search.Font, BackColor=Color.White, ForeColor=Color.FromArgb(42,56,74),
                Text=original, Name="LogOriginal", AccessibleName="日志原文", Visible=false };
            raw.SetBounds(25,150,w-50,h-242);
            raw.Anchor = feed.Anchor;
            raw.KeyDown += delegate(object sender, KeyEventArgs e) {
                if (e.KeyData == (Keys.Control | Keys.A)) { raw.SelectAll(); e.SuppressKeyPress=true; }
            };
            Controls.Add(raw);
            count = LabelAt(24,h-65,w-364,26,"",13,true);
            count.Name="LogCount";
            count.Anchor=AnchorStyles.Left|AnchorStyles.Bottom|AnchorStyles.Right;
            var privacy = LabelAt(24,h-39,w-364,22,"导出与摘要会遮盖常见路径，请核对。",12,false);
            privacy.Anchor = count.Anchor;
            copy = ButtonAt(w-329,h-60,163,43,"复制 Issue 摘要","outline");
            copy.Anchor=AnchorStyles.Bottom|AnchorStyles.Right;
            copy.Glyph="\uE8C8";
            copy.Click += delegate {
                try { Clipboard.SetText(report.Issue()); count.Text="已复制 Issue 摘要，请补充复现步骤"; }
                catch (ExternalException) { count.Text="剪贴板忙，请重试"; }
            };
            export = ButtonAt(w-154,h-60,130,43,"导出日志","primary");
            export.Anchor = copy.Anchor;
            export.Glyph="\uE896";
            export.Click += delegate { ExportLog(); };
            copy.Enabled=export.Enabled=entries.Count>0;
            copy.AccessibleDescription = "复制包含环境和关键日志的 Markdown，不会发送到 GitHub";
            export.AccessibleDescription = "导出窗口内的全部日志，忽略筛选，保留原文件";
            SelectFilter(0);
            ResumeLayout(true);
        }

        void ExportLog() {
            using (var picker = new SaveFileDialog()) {
                picker.Title = "导出全部日志（已隐藏常见用户路径）";
                picker.Filter = "文本文件 (*.txt)|*.txt";
                picker.DefaultExt = "txt";
                picker.FileName = report.SuggestedName;
                picker.RestoreDirectory = true;
                picker.OverwritePrompt = false;
                if (picker.ShowDialog(this) != DialogResult.OK) return;
                try {
                    report.Save(picker.FileName);
                    count.Text = "已导出全部 " + entries.Count + " 条记录";
                } catch (Exception error) {
                    MessageBox.Show(this,"未能导出日志，请换一个新文件名或保存位置。\r\n" + error.Message,
                        "导出日志",MessageBoxButtons.OK,MessageBoxIcon.Warning);
                }
            }
        }

        Label LabelAt(int x,int y,int w,int h,string text,int size,bool bold) {
            var label = new Label { Text=text, AutoEllipsis=true, UseMnemonic=false, TextAlign=ContentAlignment.MiddleLeft,
                ForeColor=bold ? Color.FromArgb(27,42,62) : Color.FromArgb(87,105,127),
                Font=new Font("Microsoft YaHei UI",size,bold ? FontStyle.Bold : FontStyle.Regular,GraphicsUnit.Pixel) };
            label.SetBounds(x,y,w,h);
            label.Anchor = AnchorStyles.Top | AnchorStyles.Left | AnchorStyles.Right;
            Controls.Add(label);
            return label;
        }
        Action ButtonAt(int x,int y,int w,int h,string text,string kind) {
            var b = new Action { Text=text, Kind=kind, Accent=accent, BackColor=kind=="primary" ? accent : Color.White,
                ForeColor=kind=="primary" ? Color.White : Color.FromArgb(65,82,104),
                Font=new Font("Microsoft YaHei UI",14,GraphicsUnit.Pixel) };
            b.SetBounds(x,y,w,h);
            Controls.Add(b);
            return b;
        }
        void SelectFilter(int index) {
            category = index;
            for(int i=0;i<filters.Count;i++) {
                filters[i].Active = i==index;
                filters[i].Invalidate();
            }
            raw.Visible = index==3;
            feed.Visible = searchFrame.Visible = index!=3;
            RefreshRows();
            if (index == 3) raw.Focus();
        }
        void RefreshRows() {
            int matches = feed.Filter(entries,category,search.Text.Trim());
            count.Text = category==3 ? "原文未脱敏，复制后请检查" :
                "显示 " + matches + " 条，共 " + entries.Count + " 条";
        }
        protected override bool ProcessDialogKey(Keys keyData) {
            if (keyData == Keys.Escape) { Close(); return true; }
            return base.ProcessDialogKey(keyData);
        }
        protected override void OnKeyDown(KeyEventArgs e) {
            if (e.Control && e.KeyCode == Keys.F) {
                if (category == 3) SelectFilter(0);
                search.Focus(); search.SelectAll(); e.SuppressKeyPress=true;
            }
            base.OnKeyDown(e);
        }
        protected override void OnPaint(PaintEventArgs e) {
            base.OnPaint(e);
            using (var pen=new Pen(Outlines.Divider)) {
                e.Graphics.DrawLine(pen,24,136,Width-24,136);
                e.Graphics.DrawLine(pen,24,Height-77,Width-24,Height-77);
            }
        }
    }
}

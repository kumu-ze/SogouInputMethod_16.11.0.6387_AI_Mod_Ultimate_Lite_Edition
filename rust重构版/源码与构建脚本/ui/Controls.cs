// Built into the PowerShell template. Windows PowerShell 5.1 uses the .NET Framework C# compiler.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace SgSetup {
    // 弹窗与普通控件使用中性边线，选中状态沿用主题色。
    public static class Outlines {
        public static readonly Color Field = Color.FromArgb(215, 223, 233);
        public static readonly Color Divider = Color.FromArgb(230, 235, 241);
    }

    internal static class Draw {
        // 以白色为底色计算实色，子控件重绘时不会叠加透明度。
        public static Color Tint(Color c, int percent) {
            return Color.FromArgb(255 - (255-c.R)*percent/100,
                255 - (255-c.G)*percent/100, 255 - (255-c.B)*percent/100);
        }

        public static GraphicsPath Round(RectangleF r, float radius) {
            GraphicsPath path = new GraphicsPath();
            float d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
            path.AddArc(r.Left, r.Top, d, d, 180, 90);
            path.AddArc(r.Right - d, r.Top, d, d, 270, 90);
            path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
            path.AddArc(r.Left, r.Bottom - d, d, d, 90, 90);
            path.CloseFigure();
            return path;
        }

        public static void Box(Graphics g, RectangleF rect, float radius, Color fill, Color edge) {
            g.SmoothingMode = SmoothingMode.AntiAlias;
            // 把一像素描边的中心对齐到整数坐标，避免右边和下边被裁掉半个像素。
            if (edge.A > 0) {
                rect.X = (float)Math.Floor(rect.X);
                rect.Y = (float)Math.Floor(rect.Y);
            }
            using (var path = Round(rect, radius)) {
                using (var brush = new SolidBrush(fill)) g.FillPath(brush, path);
                if (edge.A > 0) using (var pen = new Pen(edge)) g.DrawPath(pen, path);
            }
        }

        public static void Glyph(Graphics g, Rectangle rect, string glyph, Color ink, int size) {
            // 部分精简版 Windows 缺少文件夹和日志字形，改用固定比例的线条图标。
            if (glyph == "\uE8B7" || glyph == "\uE8A5") {
                var state = g.Save();
                try {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    g.TranslateTransform(rect.X + (rect.Width-size)/2f, rect.Y + (rect.Height-size)/2f);
                    g.ScaleTransform(size/20f, size/20f);
                    using (var pen = new Pen(ink, 1.6f)) {
                        pen.LineJoin = LineJoin.Round;
                        if (glyph == "\uE8B7") {
                            g.DrawPolygon(pen, new Point[] {
                                new Point(1,4), new Point(8,4), new Point(10,6),
                                new Point(19,6), new Point(19,17), new Point(1,17)
                            });
                            g.DrawLine(pen, 1, 9, 19, 9);
                        } else {
                            g.DrawRectangle(pen, 3, 2, 14, 16);
                            g.DrawLine(pen, 6, 7, 14, 7);
                            g.DrawLine(pen, 6, 10, 14, 10);
                            g.DrawLine(pen, 6, 13, 11, 13);
                        }
                    }
                } finally { g.Restore(state); }
                return;
            }
            using (var font = new Font("Segoe MDL2 Assets", size, FontStyle.Regular, GraphicsUnit.Pixel))
                TextRenderer.DrawText(g, glyph, font, rect, ink, TextFormatFlags.NoPadding |
                    TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.SingleLine);
        }
    }

    // 独立图标和按钮使用同一套绘制规则，避免两处的图标大小和基线不一致。
    public sealed class Symbol : Label {
        protected override void OnPaint(PaintEventArgs e) {
            Draw.Glyph(e.Graphics, ClientRectangle, Text, ForeColor, (int)Font.Size);
        }
    }

    public sealed class Surface : Panel {
        public Color Edge { get; set; }
        public int Radius { get; set; }
        public Color Landscape { get; set; }

        public Surface() {
            DoubleBuffered = true;
            Radius = 10;
            Edge = Color.Transparent;
        }

        protected override void OnPaint(PaintEventArgs e) {
            e.Graphics.Clear(Parent.BackColor);
            Draw.Box(e.Graphics, new RectangleF(.5f, .5f, Width - 1, Height - 1), Radius, BackColor, Edge);
            if (!Landscape.IsEmpty) {
                var state = e.Graphics.Save();
                using (var bounds = Draw.Round(ClientRectangle,Radius)) e.Graphics.SetClip(bounds,CombineMode.Intersect);
                Artwork.Landscape(e.Graphics,new Rectangle(Width-155,Height-115,155,115),Landscape);
                e.Graphics.Restore(state);
            }
            base.OnPaint(e);
        }
    }

    public sealed class Action : Button {
        public bool Active { get; set; }
        public string Kind { get; set; }
        public string Subtitle { get; set; }
        public string Glyph { get; set; }
        public Color Accent { get; set; }
        bool over, down;

        public Action() {
            DoubleBuffered = true;
            FlatStyle = FlatStyle.Flat;
            FlatAppearance.BorderSize = 0;
            UseVisualStyleBackColor = false;
            Cursor = Cursors.Hand;
        }

        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); over = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); over = down = false; Invalidate(); }
        protected override void OnMouseDown(MouseEventArgs e) { base.OnMouseDown(e); down = true; Invalidate(); }
        protected override void OnMouseUp(MouseEventArgs e) { base.OnMouseUp(e); down = false; Invalidate(); }
        protected override void OnPaint(PaintEventArgs e) {
            Graphics g = e.Graphics;
            Color paper = Parent.BackColor;
            g.Clear(paper);
            bool tab = Kind == "tab";
            bool link = Kind == "link" || Kind == "quiet";
            Color ink = Enabled ? ForeColor : Color.FromArgb(133, 145, 156);
            if (tab || Kind == "filter") {
                if (Enabled && (Active || over)) {
                    var rect = new RectangleF(1.5f,1.5f,Width-3,Height-3);
                    Color fill = Active ? (tab ? Color.White : Draw.Tint(Accent,10)) : Draw.Tint(Accent,5);
                    if (Active && tab)
                        Draw.Box(g,new RectangleF(1.5f,3,Width-3,Height-3),10,Color.FromArgb(18,37,49,68),Color.Transparent);
                    Draw.Box(g,rect,10,fill,Active && tab ? Outlines.Divider : Color.Transparent);
                    ink = Accent;
                }
            } else {
                Color fill = link ? paper : BackColor;
                Color edge = Kind == "outline" ? Outlines.Field : Color.Transparent;
                if (Enabled && over && Kind != "disabled") {
                    fill = Kind == "primary" ? ControlPaint.Dark(BackColor, down ? .20f : .08f) :
                        Color.FromArgb(down ? 33 : 17, Kind == "danger" ? ForeColor : Accent);
                    if (Kind != "primary" && Kind != "danger") ink = Accent;
                    if (Kind == "outline") edge = Color.FromArgb(126, Accent);
                }
                if (!Enabled && !link) fill = Color.FromArgb(243, 245, 247);
                var rect = new RectangleF(.5f, .5f, Width-1, Height-1);
                if (Kind == "primary" && Enabled) {
                    g.SmoothingMode = SmoothingMode.AntiAlias;
                    using (var path = Draw.Round(rect, Height > 44 ? 15 : 11))
                    using (var brush = new LinearGradientBrush(rect, Draw.Tint(fill, 86),
                            fill, LinearGradientMode.Horizontal)) g.FillPath(brush, path);
                } else {
                    Draw.Box(g, rect, 10, fill, edge);
                }
            }
            if (!String.IsNullOrEmpty(Subtitle)) {
                // 工具和维护入口共用两行布局；禁用时保留说明及帮助入口。
                var tileInk = Kind=="disabled" ? ink : Accent;
                Draw.Box(g,new RectangleF(13, (Height-36)/2f, 36,36),11,
                    Draw.Tint(tileInk,12),Color.Transparent);
                Draw.Glyph(g,new Rectangle(13,0,36,Height),Glyph,tileInk,19);
                var left = TextFormatFlags.NoPrefix | TextFormatFlags.NoPadding | TextFormatFlags.SingleLine |
                    TextFormatFlags.EndEllipsis | TextFormatFlags.VerticalCenter;
                TextRenderer.DrawText(g,Text,Font,new Rectangle(60,Height/2-23,Width-67,23),ink,left);
                using (var detail=new Font("Microsoft YaHei UI",12.5f,GraphicsUnit.Pixel))
                    TextRenderer.DrawText(g,Subtitle,detail,new Rectangle(60,Height/2+2,Width-67,21),
                        Color.FromArgb(91,108,129),left);
                if (Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(g, new Rectangle(5,5,Width-10,Height-10));
                return;
            }
            TextFormatFlags flags = TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix |
                TextFormatFlags.EndEllipsis | TextFormatFlags.NoPadding | TextFormatFlags.SingleLine;
            int w = TextRenderer.MeasureText(g, Text, Font, new Size(1000, Height), flags).Width;
            int icon = (Kind == "primary") ? 18 : (link ? 15 : 17);
            int lead = String.IsNullOrEmpty(Glyph) ? 0 : icon + 8;
            int x = Math.Max(3, (Width - w - lead) / 2);
            bool after = (Kind == "primary");
            if (lead > 0) {
                Draw.Glyph(g, new Rectangle(after ? x+w+8 : x, 0, icon, Height), Glyph, ink, icon);
                if (!after) x += lead;
            }
            TextRenderer.DrawText(g, Text, Font, new Rectangle(x, 0, Width-x-2, Height), ink, flags);
            if (Focused && ShowFocusCues)
                ControlPaint.DrawFocusRectangle(g, new Rectangle(4,4,Width-8,Height-8), ink, BackColor);
        }
    }

    // Show the current step immediately, including after synchronous work on the UI thread.
    public sealed class Meter : Control {
        readonly Timer pulse = new Timer();
        int current, tick;
        ProgressBarStyle style;
        public Color Accent { get; set; }
        public int Maximum { get; set; }
        public int Value {
            get { return current; }
            set { current = Math.Max(0, Math.Min(Maximum, value)); Invalidate(); }
        }
        public ProgressBarStyle Style {
            get { return style; }
            set { style = value; tick = 0; UpdatePulse(); Invalidate(); }
        }
        public Meter() {
            DoubleBuffered = true;
            TabStop = false;
            AccessibleRole = AccessibleRole.ProgressBar;
            Maximum = 100;
            pulse.Interval = 32;
            pulse.Tick += delegate { tick = (tick + 1) % 50; Invalidate(); };
        }
        void UpdatePulse() {
            pulse.Enabled = Visible && IsHandleCreated && style == ProgressBarStyle.Marquee;
        }
        protected override void OnVisibleChanged(EventArgs e) { base.OnVisibleChanged(e); UpdatePulse(); }
        protected override void OnHandleCreated(EventArgs e) { base.OnHandleCreated(e); UpdatePulse(); }
        protected override void Dispose(bool disposing) {
            if (disposing) pulse.Dispose();
            base.Dispose(disposing);
        }
        protected override void OnPaint(PaintEventArgs e) {
            var g = e.Graphics;
            g.Clear(Parent.BackColor);
            float r = Height / 2f;
            Draw.Box(g, ClientRectangle, r, Color.FromArgb(232,238,241), Color.Transparent);
            float x = 0, w = (float)Width * current / Math.Max(1, Maximum);
            if (style == ProgressBarStyle.Marquee) {
                w = Width * .28f;
                x = (Width - w) * (1 - (float)Math.Cos(tick * Math.PI / 25)) / 2;
            }
            if (w > 0) Draw.Box(g, new RectangleF(x, 0, w, Height), r, Accent, Color.Transparent);
        }
    }

    public sealed class Choice : CheckBox {
        public Color Accent { get; set; }
        // 组件选项使用完整的可点击区域，仍保留系统复选框的键盘和读屏行为。
        public string Glyph { get; set; }
        private bool over;
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); over = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); over = false; Invalidate(); }
        public Choice() { DoubleBuffered = true; Cursor = Cursors.Hand; AutoSize = false; }
        protected override void OnPaint(PaintEventArgs e) {
            Graphics g = e.Graphics;
            g.Clear(Parent.BackColor);
            Color ink = Enabled ? ForeColor : Color.FromArgb(131,144,155);
            Color border = Enabled && Checked ? Accent : Color.FromArgb(175,189,198);
            bool tile = !String.IsNullOrEmpty(Glyph);
            if (tile) {
                Color edge = Checked ? Accent : over ? Draw.Tint(Accent,60) : Outlines.Field;
                Draw.Box(g,new RectangleF(.5f,.5f,Width-1,Height-1),13,
                    Checked ? Draw.Tint(Accent,7) : over ? Draw.Tint(Accent,3) : Color.White,edge);
                Color glyphInk = Checked ? Accent : Glyph == "\uE753" ? Color.FromArgb(44,117,198) :
                    Glyph == "\uEDC6" ? Color.FromArgb(122,88,177) : Color.FromArgb(178,101,19);
                Draw.Glyph(g,new Rectangle(14,11,26,26),Glyph,glyphInk,23);
                TextRenderer.DrawText(g,Text,Font,new Rectangle(15,Height-38,Width-20,29),
                    Checked ? Accent : ink,TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix |
                    TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
            }
            int x = tile ? Width-33 : 0, y = tile ? 14 : (Height-17)/2;
            if (Enabled && !Checked && over) border = Accent;
            Draw.Box(g,new RectangleF(x+1.5f,y+.5f,16,16),5,Checked ? border : Color.White,border);
            if (Checked) {
                using (var pen = new Pen(Color.White, 1.9f)) {
                    pen.StartCap=pen.EndCap=LineCap.Round;
                    g.DrawLines(pen,new Point[] { new Point(x+5,y+8),new Point(x+8,y+11),new Point(x+14,y+5) });
                }
            }
            if (!tile) {
                TextRenderer.DrawText(g, Text, Font, new Rectangle(26,0,Width-26,Height),ink,
                    TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
            }
            if (Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(g, ClientRectangle, ink, BackColor);
        }
    }
}

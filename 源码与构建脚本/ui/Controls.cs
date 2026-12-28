// Built into the PowerShell template. Windows PowerShell 5.1 uses the .NET Framework C# compiler.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

namespace SgSetup {
    internal static class Draw {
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
            using (var path = Round(rect, radius)) {
                using (var brush = new SolidBrush(fill)) g.FillPath(brush, path);
                if (edge.A > 0) using (var pen = new Pen(edge)) g.DrawPath(pen, path);
            }
        }

        public static void Glyph(Graphics g, Rectangle rect, string glyph, Color ink, int size) {
            using (var font = new Font("Segoe MDL2 Assets", size, FontStyle.Regular, GraphicsUnit.Pixel))
                TextRenderer.DrawText(g, glyph, font, rect, ink, TextFormatFlags.NoPadding |
                    TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.SingleLine);
        }
    }

    public sealed class Surface : Panel {
        public Color Edge { get; set; }
        public int Radius { get; set; }

        public Surface() {
            DoubleBuffered = true;
            Radius = 10;
            Edge = Color.Transparent;
        }

        protected override void OnPaint(PaintEventArgs e) {
            e.Graphics.Clear(Parent.BackColor);
            Draw.Box(e.Graphics, new RectangleF(.5f, .5f, Width - 1, Height - 1), Radius, BackColor, Edge);
            base.OnPaint(e);
        }
    }

    public sealed class Action : Button {
        public bool Active { get; set; }
        public string Kind { get; set; }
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
            if (tab) {
                ink = (Active || over) ? Accent : ink;
                if (Active) Draw.Box(g, new RectangleF(6, Height - 4, Width - 12, 3), 1.5f, Accent, Color.Transparent);
            } else {
                Color fill = link ? paper : BackColor;
                Color edge = Kind == "outline" ? Color.FromArgb(216, 224, 229) : Color.Transparent;
                if (Enabled && over && Kind != "disabled") {
                    fill = Kind == "primary" ? ControlPaint.Dark(BackColor, down ? .20f : .08f) :
                        Color.FromArgb(down ? 33 : 17, Kind == "danger" ? ForeColor : Accent);
                    if (Kind != "primary" && Kind != "danger") ink = Accent;
                    if (Kind == "outline") edge = Color.FromArgb(126, Accent);
                }
                if (!Enabled && !link) fill = Color.FromArgb(243, 245, 247);
                Draw.Box(g, new RectangleF(.5f, .5f, Width-1, Height-1), Kind == "primary" ? 11 : 8, fill, edge);
            }
            TextFormatFlags flags = TextFormatFlags.VerticalCenter | TextFormatFlags.NoPrefix |
                TextFormatFlags.EndEllipsis | TextFormatFlags.NoPadding | TextFormatFlags.SingleLine;
            int w = TextRenderer.MeasureText(g, Text, Font, new Size(1000, Height), flags).Width;
            int icon = (Kind == "primary") ? 18 : (link ? 14 : 16);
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
        public Choice() { DoubleBuffered = true; Cursor = Cursors.Hand; AutoSize = false; }
        protected override void OnPaint(PaintEventArgs e) {
            Graphics g = e.Graphics;
            g.Clear(Parent.BackColor);
            Color ink = Enabled ? ForeColor : Color.FromArgb(131,144,155);
            Color border = Enabled && Checked ? Accent : Color.FromArgb(175,189,198);
            int y = (Height-17)/2;
            Draw.Box(g, new RectangleF(1.5f,y+.5f,16,16), 4, Checked ? border : Color.White, border);
            if (Checked) {
                using (Pen pen = new Pen(Color.White, 1.8f)) {
                    pen.StartCap = pen.EndCap = LineCap.Round;
                    g.DrawLines(pen,new Point[]{new Point(5,y+8),new Point(8,y+11),new Point(14,y+5)});
                }
            }
            TextRenderer.DrawText(g, Text, Font, new Rectangle(25,0,Width-25,Height),ink,
                TextFormatFlags.NoPadding | TextFormatFlags.NoPrefix | TextFormatFlags.VerticalCenter | TextFormatFlags.SingleLine);
            if (Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(g, ClientRectangle, ink, BackColor);
        }
    }

    public static class Artwork {
        // The original posters have a printed heading and footer. Use the illustration area
        // as a cover image and keep the linked credit in a separate, readable control.
        public static Bitmap Cover(Image src, int width, int height, float anchor, Color baseColor) {
            Bitmap output = new Bitmap(width, height);
            using (var g = Graphics.FromImage(output)) {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                float top = src.Height * .149f;
                float span = src.Height * .676f;
                float crop = Math.Min(src.Width, span * width / height);
                float shown = crop * height / width;
                g.DrawImage(src, new Rectangle(0,0,width,height), (src.Width-crop)*anchor,
                            top + (span-shown)*.25f, crop, shown, GraphicsUnit.Pixel);
                Rectangle fade = new Rectangle(0, height-208, width, 209);
                using (var shade = new LinearGradientBrush(fade, Color.FromArgb(0,baseColor),
                            Color.FromArgb(244,baseColor), LinearGradientMode.Vertical)) g.FillRectangle(shade, fade);
            }
            return output;
        }
    }
}

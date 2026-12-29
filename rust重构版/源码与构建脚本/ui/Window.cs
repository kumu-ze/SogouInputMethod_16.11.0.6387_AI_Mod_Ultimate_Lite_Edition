// 窗口按钮仍是独立的 WinForms Button。拖动、缩放和最大化交给 Windows 处理。
namespace SgSetup {
    using System;
    using System.Drawing;
    using System.Drawing.Drawing2D;
    using System.Runtime.InteropServices;
    using System.Windows.Forms;

    public class Window : Form {
        const int WM_NCHITTEST = 0x84, WM_NCCALCSIZE = 0x83, WM_NCLBUTTONDOWN = 0xA1;
        const int HTCAPTION = 2, HTLEFT = 10, HTRIGHT = 11, HTTOP = 12, HTBOTTOM = 15;
        const int WS_THICKFRAME = 0x40000, WS_SYSMENU = 0x80000;
        const int WS_MINIMIZEBOX = 0x20000, WS_MAXIMIZEBOX = 0x10000;
        readonly bool resizable, minimize;
        readonly ToolTip tips = new ToolTip();
        CaptionButton maximizeButton;
        const int WM_DWMCOMPOSITIONCHANGED = 0x031E;
        const int DWMWA_NCRENDERING_POLICY = 2, DWMNCRP_ENABLED = 2;
        const int DWMWA_WINDOW_CORNER_PREFERENCE = 33, DWMWCP_ROUND = 2;
        const int DWMWA_BORDER_COLOR = 34, DWMWA_COLOR_NONE = -2;

        [StructLayout(LayoutKind.Sequential)]
        struct Margins {
            public int Left, Right, Top, Bottom;
        }

        [DllImport("dwmapi.dll")]
        static extern int DwmSetWindowAttribute(IntPtr hwnd, int attribute, ref int value, int size);
        [DllImport("dwmapi.dll")]
        static extern int DwmExtendFrameIntoClientArea(IntPtr hwnd, ref Margins margins);

        [DllImport("user32.dll")]
        static extern bool ReleaseCapture();
        [DllImport("user32.dll")]
        static extern IntPtr SendMessage(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam);

        public Window(bool allowResize, bool allowMinimize) {
            resizable = allowResize;
            minimize = allowMinimize;
            AutoScaleMode = AutoScaleMode.None;
            BackColor = Color.White;
            DoubleBuffered = true;
            ResizeRedraw = true;
            FormBorderStyle = FormBorderStyle.None;
            MaximizeBox = allowResize;
            MinimizeBox = allowMinimize;
            KeyPreview = true;
            EnableDrag(this);
        }

        protected override void OnHandleCreated(EventArgs e) {
            base.OnHandleCreated(e);
            ApplySystemShadow();
        }

        // 自绘标题栏保留系统合成的外阴影。阴影随窗口移动，不需要额外的透明窗口。
        // Windows 10 会忽略不支持的圆角和边线属性。无桌面合成时保留系统类阴影。
        void ApplySystemShadow() {
            int policy = DWMNCRP_ENABLED;
            if (DwmSetWindowAttribute(Handle, DWMWA_NCRENDERING_POLICY, ref policy, sizeof(int)) < 0) return;
            var margins = new Margins { Bottom = 1 };
            if (DwmExtendFrameIntoClientArea(Handle, ref margins) < 0) return;
            int corners = DWMWCP_ROUND;
            DwmSetWindowAttribute(Handle, DWMWA_WINDOW_CORNER_PREFERENCE, ref corners, sizeof(int));
            int border = DWMWA_COLOR_NONE;
            DwmSetWindowAttribute(Handle, DWMWA_BORDER_COLOR, ref border, sizeof(int));
        }

        protected override CreateParams CreateParams {
            get {
                var p = base.CreateParams;
                // 没有系统标题栏时，仍保留任务栏还原、系统菜单和窗口阴影。
                p.Style |= WS_SYSMENU;
                if (minimize) p.Style |= WS_MINIMIZEBOX;
                if (resizable) p.Style |= WS_THICKFRAME | WS_MAXIMIZEBOX;
                p.ClassStyle |= 0x20000; // CS_DROPSHADOW
                return p;
            }
        }

        public void EnableDrag(Control area) {
            area.MouseDown += delegate(object sender, MouseEventArgs e) {
                if (e.Button != MouseButtons.Left) return;
                if (e.Clicks == 2 && resizable) { ToggleSize(); return; }
                ReleaseCapture();
                Point p = ((Control)sender).PointToScreen(e.Location);
                SendMessage(Handle, WM_NCLBUTTONDOWN, (IntPtr)HTCAPTION,
                            (IntPtr)((p.X & 0xffff) | (p.Y << 16)));
            };
        }

        protected override void WndProc(ref Message m) {
            if (m.Msg == WM_NCCALCSIZE && resizable) {
                m.Result = IntPtr.Zero;
                return;
            }
            if (m.Msg == WM_NCHITTEST && resizable && WindowState == FormWindowState.Normal) {
                // 支持位于主屏左方或上方的屏幕，消息的两个坐标均为有符号短整数。
                long xy = m.LParam.ToInt64();
                Point p = PointToClient(new Point(unchecked((short)xy), unchecked((short)(xy >> 16))));
                int side = p.X < 6 ? 1 : p.X >= Width - 6 ? 2 : 0;
                int edge = p.Y < 6 ? HTTOP + side : p.Y >= Height - 6 ? HTBOTTOM + side :
                    side == 1 ? HTLEFT : side == 2 ? HTRIGHT : 0;
                if (edge != 0) { m.Result = (IntPtr)edge; return; }
            }
            base.WndProc(ref m);
            if (m.Msg == WM_DWMCOMPOSITIONCHANGED && IsHandleCreated) ApplySystemShadow();
        }

        public void AddCaptionButtons(Control parent, int right, int top) {
            int x = parent.ClientSize.Width - right;
            AddCaptionButton(parent, x -= 36, top, "关闭", delegate { Close(); });
            if (resizable)
                maximizeButton = AddCaptionButton(parent, x -= 36, top, "最大化", delegate { ToggleSize(); });
            if (minimize)
                AddCaptionButton(parent, x - 36, top, "最小化", delegate { WindowState = FormWindowState.Minimized; });
        }

        CaptionButton AddCaptionButton(Control parent, int x, int y, string label, EventHandler click) {
            var button = new CaptionButton();
            button.AccessibleName = label;
            button.SetBounds(x, y, 34, 34);
            button.Anchor = AnchorStyles.Right | AnchorStyles.Top;
            button.Click += click;
            tips.SetToolTip(button, label);
            parent.Controls.Add(button);
            return button;
        }

        void ToggleSize() {
            if (WindowState == FormWindowState.Maximized) {
                WindowState = FormWindowState.Normal;
            } else {
                MaximizedBounds = Screen.FromControl(this).WorkingArea;
                WindowState = FormWindowState.Maximized;
            }
        }

        protected override void OnResize(EventArgs e) {
            base.OnResize(e);
            if (maximizeButton == null) return;
            string label = WindowState == FormWindowState.Maximized ? "还原" : "最大化";
            maximizeButton.AccessibleName = label;
            tips.SetToolTip(maximizeButton, label);
            maximizeButton.Invalidate();
        }

        protected override void Dispose(bool disposing) {
            if (disposing) tips.Dispose();
            base.Dispose(disposing);
        }
    }

    internal sealed class CaptionButton : Button {
        bool hot;
        public CaptionButton() {
            DoubleBuffered = true;
            FlatStyle = FlatStyle.Flat;
            FlatAppearance.BorderSize = 0;
            TabIndex = 100;
        }
        protected override void OnMouseEnter(EventArgs e) { base.OnMouseEnter(e); hot = true; Invalidate(); }
        protected override void OnMouseLeave(EventArgs e) { base.OnMouseLeave(e); hot = false; Invalidate(); }
        protected override void OnPaint(PaintEventArgs e) {
            Graphics g = e.Graphics;
            g.Clear(Parent.BackColor);
            bool close = AccessibleName == "关闭";
            if (hot) Draw.Box(g, new RectangleF(1,1,32,32), 10,
                close ? Color.FromArgb(206,55,71) : Color.FromArgb(235,239,244), Color.Transparent);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var pen = new Pen(hot && close ? Color.White : Color.FromArgb(77,90,107), 1.45f)) {
                pen.StartCap = pen.EndCap = LineCap.Round;
                switch (AccessibleName) {
                    case "最小化": g.DrawLine(pen,11,17,23,17); break;
                    case "最大化": g.DrawRectangle(pen,11.5f,11.5f,11,11); break;
                    case "还原":
                        g.DrawRectangle(pen,11,14,9,9);
                        g.DrawLines(pen, new Point[] {new Point(14,12),new Point(14,11),
                            new Point(23,11),new Point(23,20),new Point(22,20)});
                        break;
                    default: g.DrawLine(pen,12,12,22,22); g.DrawLine(pen,22,12,12,22); break;
                }
            }
            if (Focused && ShowFocusCues) ControlPaint.DrawFocusRectangle(g, new Rectangle(3,3,28,28));
        }
    }
}

// 季节插画只在窗口创建时绘制一次。保留原图比例，署名仍由可访问的链接控件显示。
namespace SgSetup {
    using System;
    using System.Drawing;
    using System.Drawing.Drawing2D;
    using System.Drawing.Text;
    using System.Windows.Forms;

    public static class Artwork {
        static void Snowflake(Graphics g, float x, float y, float radius, Color color) {
            var state = g.Save();
            g.TranslateTransform(x,y);
            g.ScaleTransform(radius / 12, radius / 12);
            using (var line = new Pen(color, 1.4f)) {
                line.StartCap = line.EndCap = LineCap.Round;
                for (int i=0; i<6; i++) {
                    g.DrawLine(line,0,0,0,-12);
                    g.DrawLine(line,0,-7,-3.5f,-10);
                    g.DrawLine(line,0,-7,3.5f,-10);
                    g.RotateTransform(60);
                }
            }
            g.Restore(state);
        }

        internal static void Spark(Graphics g, float x, float y, float scale, Color color) {
            using (var path = new GraphicsPath())
            using (var brush = new SolidBrush(color)) {
                var state = g.Save();
                g.TranslateTransform(x,y);
                g.ScaleTransform(scale,scale);
                for (int i=0;i<4;i++) {
                    path.AddBezier(0,-1,.13f,-.22f,.22f,-.13f,1,0);
                    using (var turn = new Matrix()) {
                        turn.Rotate(-90);
                        path.Transform(turn);
                    }
                }
                g.FillPath(brush,path);
                g.Restore(state);
            }
        }

        static void Pine(Graphics g,float x,float bottom,float size,Color tone) {
            var state = g.Save();
            g.TranslateTransform(x,bottom);
            g.ScaleTransform(size/60,size/60);
            using (var b = new SolidBrush(tone)) {
                g.FillPolygon(b,new Point[] {
                    new Point(0,-60),new Point(10,-38),new Point(5,-40),
                    new Point(15,-23),new Point(8,-26),new Point(19,-6),
                    new Point(2,-9),new Point(2,0),new Point(-2,0),new Point(-2,-9),
                    new Point(-19,-6),new Point(-8,-26),new Point(-15,-23),
                    new Point(-5,-40),new Point(-10,-38)
                });
            }
            g.Restore(state);
        }

        static void Centered(Graphics g, string text, Font font, float x, float y, float tracking) {
            using (var align = new StringFormat(StringFormat.GenericTypographic)) {
                align.Alignment = align.LineAlignment = StringAlignment.Center;
                float at = x - (text.Length-1)*tracking/2;
                foreach (var c in text) {
                    g.DrawString(c.ToString(),font,Brushes.White,at,y,align);
                    at += tracking;
                }
            }
        }

        // 原海报的上下边缘已有标题和祝词。按每幅插画的主体位置裁取中段。
        public static Bitmap Cover(Image src, int width, int height, float anchor, Color accent, Color paper) {
            const int gap = 14;
            if (width < 80) return new Bitmap(1,1);
            int w = width-gap, h = height-gap*2;
            var page = new Bitmap(width,height);
            using (var print = new Bitmap(w,h))
            using (var g = Graphics.FromImage(print))
            using (var output = Graphics.FromImage(page)) {
                g.InterpolationMode = InterpolationMode.HighQualityBicubic;
                g.SmoothingMode = SmoothingMode.AntiAlias;
                g.PixelOffsetMode = PixelOffsetMode.HighQuality;
                g.TextRenderingHint = TextRenderingHint.AntiAliasGridFit;
                float top = src.Height*.149f, span = src.Height*.676f;
                float crop = Math.Min(src.Width,span*w/h), shown = crop*h/w;
                g.DrawImage(src,new Rectangle(0,0,w,h),(src.Width-crop)*anchor,
                    top+(span-shown)*.24f,crop,shown,GraphicsUnit.Pixel);

                var dusk = Color.FromArgb(21+accent.R/9,29+accent.G/10,49+accent.B/10);
                var fade = new Rectangle(0,h-283,w,284);
                using (var shade = new LinearGradientBrush(fade,Color.FromArgb(0,dusk),Color.FromArgb(250,dusk),90f)) {
                    shade.Blend = new Blend {
                        Positions = new float[] { 0,.15f,.62f,1 }, Factors = new float[] { 0,.04f,.81f,1 }
                    };
                    g.FillRectangle(shade,fade);
                }
                // 雪松仅沿海报的两角排列，避开中间题字与画师署名。
                Color mist = Color.FromArgb(43,204,228,250);
                Pine(g,8,h+33,137,mist); Pine(g,43,h+22,91,mist);
                Pine(g,w-32,h+22,100,mist); Pine(g,w+3,h+26,162,mist);
                Pine(g,w-67,h+16,66,mist);
                Color light=Color.FromArgb(215,255,255,255);
                using (var pen=new Pen(Color.FromArgb(136,Color.White),1)) {
                    g.DrawLine(pen,w/2-77,h-160,w/2-18,h-160);
                    g.DrawLine(pen,w/2+18,h-160,w/2+77,h-160);
                }
                Snowflake(g,w/2,h-160,11,light);
                Spark(g,w/2-84,h-160,4,light);
                Spark(g,w/2+84,h-160,4,light);
                Spark(g,33,h-186,4,light); Spark(g,w-47,h-208,6,light);
                using (var title = new Font("Microsoft YaHei UI",32,FontStyle.Bold,GraphicsUnit.Pixel))
                using (var english = new Font("Segoe UI",11,FontStyle.Bold,GraphicsUnit.Pixel)) {
                    Centered(g,"冬日限定",title,w/2,h-123,40);
                    Centered(g,"WINTER EDITION",english,w/2,h-91,11);
                }
                output.Clear(paper);
                output.SmoothingMode=SmoothingMode.AntiAlias;
                using (var frame = Draw.Round(new RectangleF(gap, gap, w, h),22))
                using (var brush=new TextureBrush(print)) {
                    brush.TranslateTransform(gap,gap);
                    output.FillPath(brush,frame);
                }
            }
            return page;
        }

        // 无组件版的小景与封面使用同一组图形，随四种包型的主题色变化。
        internal static void Landscape(Graphics g, Rectangle rect, Color ink) {
            var state = g.Save();
            g.TranslateTransform(rect.X,rect.Y);
            g.SmoothingMode = SmoothingMode.AntiAlias;
            using (var snow = new SolidBrush(Draw.Tint(ink,17)))
            using (var ridge = new SolidBrush(Draw.Tint(ink,30))) {
                g.FillEllipse(Brushes.White,71,15,42,42);
                g.FillEllipse(snow,2,65,190,88);
                Pine(g,27,83,31,Draw.Tint(ink,34));
                Pine(g,53,78,54,Draw.Tint(ink,56));
                Pine(g,76,84,42,Draw.Tint(ink,42));
                g.FillEllipse(ridge,42,77,191,75);
                Pine(g,111,89,67,Draw.Tint(ink,81));
                Pine(g,134,88,43,Draw.Tint(ink,65));
                g.FillEllipse(Brushes.White,-16,93,184,58);
            }
            Snowflake(g,20,33,8,Draw.Tint(ink,52));
            Spark(g,143,24,5,ink); Spark(g,67,12,3,ink);
            g.Restore(state);
        }
    }

    // 主标题旁的键帽。字体与面板一致，避免依赖外部图标文件。
    public sealed class Keycap : Control {
        public Keycap() { DoubleBuffered=true; TabStop=false; }
        protected override void OnPaint(PaintEventArgs e) {
            var g=e.Graphics;
            g.Clear(Parent.BackColor);
            g.SmoothingMode=SmoothingMode.AntiAlias;
            Draw.Box(g,new RectangleF(2,5,Width-5,Height-6),16,Draw.Tint(ForeColor,27),Color.Transparent);
            using (var path=Draw.Round(new RectangleF(1,1,Width-3,Height-6),16))
            using (var gradient=new LinearGradientBrush(ClientRectangle,Draw.Tint(ForeColor,74),ForeColor,65f))
                g.FillPath(gradient,path);
            using (var font=new Font("Microsoft YaHei UI",27,FontStyle.Bold,GraphicsUnit.Pixel)) {
                g.TextRenderingHint=TextRenderingHint.AntiAliasGridFit;
                using (var align=new StringFormat {Alignment=StringAlignment.Center,LineAlignment=StringAlignment.Center})
                    g.DrawString("拼",font,Brushes.White,Width/2-1,Height/2-3,align);
            }
            Artwork.Spark(g,Width-12,11,4.5f,Color.White);
        }
    }
}

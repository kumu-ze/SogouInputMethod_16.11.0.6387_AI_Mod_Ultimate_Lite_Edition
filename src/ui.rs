use crate::{TITLE, wide};
use anyhow::{Result, ensure};
use std::{
    ptr::{null, null_mut},
    sync::atomic::{AtomicBool, AtomicUsize, Ordering},
};
use windows_sys::Win32::{
    Foundation::*,
    Graphics::Gdi::*,
    System::LibraryLoader::GetModuleHandleW,
    UI::{HiDpi::GetDpiForSystem, WindowsAndMessaging::*},
};

const W: i32 = 784;
const H: i32 = 468;
const S: i32 = 3;
const INK: u32 = 0x17243d;
const DIM: u32 = 0x586983;
const BLUE: u32 = 0x3757ce;
const WHITE: u32 = 0xffffff;
const BG: u32 = 0xf8fafe;
fn rgb(x: u32) -> u32 {
    (x & 255) << 16 | (x & 65280) | (x >> 16)
}
fn rect(x: i32, y: i32, w: i32, h: i32) -> RECT {
    RECT {
        left: x * S,
        top: y * S,
        right: (x + w) * S,
        bottom: (y + h) * S,
    }
}
struct Art(HDC);
impl Art {
    fn shape(&self, x: i32, y: i32, w: i32, h: i32, r: i32, c: u32) {
        unsafe {
            let old = SelectObject(self.0, GetStockObject(DC_BRUSH));
            SetDCBrushColor(self.0, rgb(c));
            let pen = SelectObject(self.0, GetStockObject(NULL_PEN));
            RoundRect(
                self.0,
                x * S,
                y * S,
                (x + w) * S + 1,
                (y + h) * S + 1,
                2 * r * S,
                2 * r * S,
            );
            SelectObject(self.0, old);
            SelectObject(self.0, pen);
        }
    }
    fn lines(&self, points: &[(i32, i32)], c: u32, thick: i32) {
        let pts: Vec<_> = points
            .iter()
            .map(|(x, y)| POINT { x: x * S, y: y * S })
            .collect();
        unsafe {
            let pen = CreatePen(PS_SOLID, thick * S, rgb(c));
            let old = SelectObject(self.0, pen);
            Polyline(self.0, pts.as_ptr(), pts.len() as i32);
            SelectObject(self.0, old);
            DeleteObject(pen);
        }
    }
    fn fill(&self, pts: &[POINT], color: u32) {
        unsafe {
            let b = SelectObject(self.0, GetStockObject(DC_BRUSH));
            SetDCBrushColor(self.0, rgb(color));
            let p = SelectObject(self.0, GetStockObject(NULL_PEN));
            Polygon(self.0, pts.as_ptr(), pts.len() as i32);
            SelectObject(self.0, p);
            SelectObject(self.0, b);
        }
    }
    fn text(&self, area: RECT, text: &str, size: i32, bold: bool, color: u32, flags: u32) {
        unsafe {
            let font = CreateFontW(
                -size * S,
                0,
                0,
                0,
                if bold { 700 } else { 400 },
                0,
                0,
                0,
                1,
                0,
                0,
                4,
                0,
                wide(if text.is_ascii() {
                    "Segoe UI"
                } else {
                    "Microsoft YaHei UI"
                })
                .as_ptr(),
            );
            let old = SelectObject(self.0, font);
            SetBkMode(self.0, TRANSPARENT as i32);
            SetTextColor(self.0, rgb(color));
            let mut area = area;
            DrawTextW(
                self.0,
                wide(text).as_ptr(),
                -1,
                &mut area,
                flags | DT_NOPREFIX,
            );
            SelectObject(self.0, old);
            DeleteObject(font);
        }
    }
    fn label(&self, x: i32, y: i32, w: i32, s: &str, sz: i32, bold: bool, c: u32) {
        self.text(
            rect(x, y, w, sz + 12),
            s,
            sz,
            bold,
            c,
            DT_SINGLELINE | DT_VCENTER,
        );
    }
    fn center(&self, x: i32, y: i32, w: i32, h: i32, s: &str, sz: i32, c: u32) {
        self.text(
            rect(x, y, w, h),
            s,
            sz,
            true,
            c,
            DT_CENTER | DT_VCENTER | DT_SINGLELINE,
        );
    }
    fn scene(&self) {
        let stops = [
            (0, [34., 47., 104.]),
            (130, [74., 93., 175.]),
            (225, [155., 155., 220.]),
            (313, [254., 198., 169.]),
            (468, [255., 215., 180.]),
        ];
        for pair in stops.windows(2) {
            let [(y0, a), (y1, b)] = [pair[0], pair[1]];
            for y in y0..y1 {
                let t = (y - y0) as f64 / (y1 - y0) as f64;
                let c = |i: usize| (a[i] * (1. - t) + b[i] * t) as u32;
                self.shape(0, y, 268, 1, 0, (c(0) << 16) | (c(1) << 8) | c(2));
            }
        }
        for i in 0..49 {
            let x = 7 + ((i * 137 + 37 * i * i) % 251);
            let y = 9 + (i * 71) % 216;
            self.shape(
                x,
                y,
                1 + (i % 4 == 0) as i32,
                1 + (i % 4 == 0) as i32,
                1,
                0xbec9ff,
            );
        }
        for (x, y) in [(221, 61), (59, 179), (124, 217), (193, 141)] {
            self.lines(&[(x - 3, y), (x + 3, y)], WHITE, 1);
            self.lines(&[(x, y - 4), (x, y + 4)], WHITE, 1);
        }
        self.shape(32, 34, 35, 35, 10, 0xf4f5ff);
        self.center(32, 32, 35, 36, "拼", 20, BLUE);
        self.label(78, 37, 168, "搜狗拼音", 19, true, WHITE);
        self.label(32, 91, 216, "离线版", 34, true, WHITE);
        self.label(34, 143, 200, "Windows   /   x64", 14, false, 0xe9edff);
        self.shape(144, 215, 78, 78, 39, 0xffeed5);
        // Layered ridges with a distant lake and reflected light.
        for (k, (base, amp, phase, col)) in [
            (288., 23., 1.2, 0xae9bc9),
            (310., 20., 2.3, 0x817fc0),
            (328., 17., 3.1, 0x525fa2),
            (353., 21., 0.2, 0x354684),
            (389., 36., 0.9, 0x202e61),
        ]
        .into_iter()
        .enumerate()
        {
            let mut points = vec![POINT { x: 0, y: H * S }];
            for x in 0..=268 {
                let f = x as f64;
                let ridge = base
                    + amp
                        * ((f * 0.023 + phase).sin()
                            + 0.24 * (0.063 * f + phase * 3.).sin()
                            + 0.12 * (0.139 * f).sin());
                let y = if k >= 3 { ridge + 0.14 * f } else { ridge };
                points.push(POINT {
                    x: x * S,
                    y: (y * S as f64) as i32,
                });
            }
            points.push(POINT {
                x: 268 * S,
                y: H * S,
            });
            self.fill(&points, col);
            if k == 2 {
                self.shape(0, 340, 268, 128, 0, 0x9b9fd5);
                for i in 0..16 {
                    self.shape(151 + ((i * 23) % 48), 342 + i * 3, 30 - i, 1, 1, 0xffd6bf);
                }
            }
        }
        for (x, y, d) in [(44, 241, 8), (66, 228, 6), (80, 246, 4)] {
            self.lines(
                &[
                    (x - d, y - 3),
                    (x - 2, y - 2),
                    (x, y + 1),
                    (x + 3, y - 3),
                    (x + d, y - 5),
                ],
                0x414b87,
                1,
            );
        }
        self.label(
            31,
            417,
            220,
            "第三方实验版   /   0.2.1",
            13,
            false,
            0xd9e4ff,
        );
    }
}

struct Page {
    head: String,
    body: String,
    buttons: Vec<(i32, String)>,
    focus: usize,
    hot: Option<usize>,
    progress: bool,
    answer: Option<i32>,
}
static PCT: AtomicUsize = AtomicUsize::new(0);
static DONE: AtomicBool = AtomicBool::new(false);
pub fn progress(n: usize) {
    PCT.store(n.min(100), Ordering::Relaxed)
}
impl Page {
    fn top(&self) -> i32 {
        if self.buttons.len() > 2 { 139 } else { 165 }
    }
    fn gap(&self) -> i32 {
        if self.buttons.len() > 2 { 76 } else { 100 }
    }
    fn hit(&self, x: i32, y: i32) -> Option<usize> {
        if self.progress {
            return None;
        }
        if (654..748).contains(&x) && (400..444).contains(&y) {
            return Some(self.buttons.len());
        }
        if !(308..744).contains(&x) || y < self.top() {
            return None;
        }
        let n = (y - self.top()) / self.gap();
        if (y - self.top()) % self.gap() >= self.gap() - 12 || n >= self.buttons.len() as i32 {
            return None;
        }
        Some(n as usize)
    }
    fn draw(&self, a: &Art) {
        a.scene();
        a.shape(268, 0, W - 268, H, 0, BG);
        let x = 308;
        a.label(
            x,
            28,
            440,
            if self.progress {
                "正在处理"
            } else {
                "安装与维护"
            },
            13,
            true,
            BLUE,
        );
        a.label(x, 57, 450, &self.head, 25, true, INK);
        a.text(
            rect(x, 101, 436, if self.buttons.len() == 3 { 36 } else { 62 }),
            &self.body,
            14,
            false,
            DIM,
            DT_WORDBREAK,
        );
        if self.progress {
            let n = PCT.load(Ordering::Relaxed);
            a.label(x, 215, 240, "处理进度", 16, true, INK);
            a.center(669, 211, 75, 35, &format!("{n}%"), 18, BLUE);
            a.shape(x, 259, 436, 8, 4, 0xdfe6f4);
            a.shape(x, 259, 4 + 432 * n as i32 / 100, 8, 4, BLUE);
            a.label(
                x,
                289,
                436,
                "请耐心等待，完成前请勿关闭安装器。",
                14,
                false,
                DIM,
            );
            return;
        }
        for (i, (_, caption)) in self.buttons.iter().enumerate() {
            let y = self.top() + i as i32 * self.gap();
            let h = self.gap() - 12;
            let active = self.hot.unwrap_or(self.focus) == i;
            let danger = caption.starts_with("卸载");
            let accent = if danger { 0xb24243 } else { BLUE };
            a.shape(x, y, 436, h, 13, if active { accent } else { 0xd6deed });
            a.shape(
                x + 1,
                y + 1,
                434,
                h - 2,
                12,
                if active && !danger { 0xf0f4ff } else { WHITE },
            );
            let b = y + h / 2;
            a.shape(
                x + 16,
                b - 21,
                42,
                42,
                12,
                if danger {
                    0xffeeee
                } else if active {
                    BLUE
                } else {
                    0xeaf0fe
                },
            );
            let fg = if active && !danger { WHITE } else { accent };
            let mid = x + 37;
            if caption.contains("16.11") || caption.contains("11.0") {
                a.center(
                    x + 16,
                    b - 21,
                    42,
                    42,
                    if caption.contains("16.11") {
                        "16"
                    } else {
                        "11"
                    },
                    18,
                    fg,
                );
            } else if caption.starts_with("校验") || caption.starts_with("检查") {
                a.lines(
                    &[
                        (mid - 10, b - 8),
                        (mid, b - 12),
                        (mid + 10, b - 8),
                        (mid + 9, b + 3),
                        (mid + 6, b + 8),
                        (mid, b + 12),
                        (mid - 6, b + 8),
                        (mid - 9, b + 3),
                        (mid - 10, b - 8),
                    ],
                    fg,
                    2,
                );
                a.lines(&[(mid - 5, b), (mid - 1, b + 4), (mid + 5, b - 3)], fg, 2);
            } else if danger {
                a.lines(&[(mid - 9, b), (mid + 9, b)], fg, 2);
            } else {
                a.lines(&[(mid, b - 11), (mid, b + 3)], fg, 2);
                a.lines(&[(mid - 6, b - 2), (mid, b + 4), (mid + 6, b - 2)], fg, 2);
                a.lines(
                    &[
                        (mid - 10, b + 5),
                        (mid - 10, b + 10),
                        (mid + 10, b + 10),
                        (mid + 10, b + 5),
                    ],
                    fg,
                    2,
                );
            }
            let (name, desc) = caption.split_once('\n').unwrap_or((caption, ""));
            a.label(
                x + 73,
                b - 26,
                332,
                name,
                17,
                true,
                if danger { accent } else { INK },
            );
            a.label(x + 73, b + 1, 335, desc, 13, false, DIM);
            a.lines(
                &[(x + 408, b - 5), (x + 413, b), (x + 408, b + 5)],
                if active { accent } else { 0x92a1bc },
                2,
            );
        }
        a.shape(308, 388, 436, 1, 0, 0xdde4f0);
        a.label(x, 410, 328, "个人词库和皮肤将保留", 13, false, DIM);
        let focus = self.hot.unwrap_or(self.focus) == self.buttons.len();
        a.shape(656, 405, 88, 36, 9, if focus { BLUE } else { 0xe9eef7 });
        a.center(
            656,
            405,
            88,
            36,
            "取消",
            14,
            if focus { WHITE } else { DIM },
        );
    }
}
impl Page {
    fn render(&self, dc: HDC, w: i32, h: i32) {
        unsafe {
            let buf = CreateCompatibleDC(dc);
            let bitmap = CreateCompatibleBitmap(dc, W * S, H * S);
            let old = SelectObject(buf, bitmap);
            self.draw(&Art(buf));
            SetStretchBltMode(dc, HALFTONE);
            SetBrushOrgEx(dc, 0, 0, null_mut());
            StretchBlt(dc, 0, 0, w, h, buf, 0, 0, W * S, H * S, SRCCOPY);
            SelectObject(buf, old);
            DeleteObject(bitmap);
            DeleteDC(buf);
        }
    }
    fn select(&mut self, i: usize) {
        self.answer = Some(self.buttons.get(i).map_or(2, |b| b.0))
    }
}
unsafe extern "system" fn dispatch(hwnd: HWND, msg: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    unsafe {
        let p = GetWindowLongPtrW(hwnd, GWLP_USERDATA) as *mut Page;
        if p.is_null() {
            return DefWindowProcW(hwnd, msg, w, l);
        }
        let mut r = RECT::default();
        GetClientRect(hwnd, &mut r);
        match msg {
            WM_ERASEBKGND => return 1,
            WM_PAINT => {
                let mut ps = PAINTSTRUCT::default();
                let dc = BeginPaint(hwnd, &mut ps);
                (*p).render(dc, r.right, r.bottom);
                EndPaint(hwnd, &ps);
                return 0;
            }
            WM_CLOSE => {
                if !(*p).progress {
                    (*p).answer = Some(2)
                }
                return 0;
            }
            WM_TIMER => {
                if DONE.load(Ordering::Acquire) {
                    (*p).answer = Some(1)
                } else {
                    InvalidateRect(hwnd, null(), 0);
                }
                return 0;
            }
            WM_MOUSEMOVE | WM_LBUTTONUP if !(*p).progress => {
                let x = l as i16 as i32 * W / r.right.max(1);
                let y = (l >> 16) as i16 as i32 * H / r.bottom.max(1);
                let hit = (*p).hit(x, y);
                SetCursor(LoadCursorW(
                    null_mut(),
                    if hit.is_some() { IDC_HAND } else { IDC_ARROW },
                ));
                if (*p).hot != hit {
                    (*p).hot = hit;
                    InvalidateRect(hwnd, null(), 0);
                }
                if msg == WM_LBUTTONUP {
                    if let Some(i) = hit {
                        (*p).select(i);
                    }
                }
                return 0;
            }
            WM_KEYDOWN if !(*p).progress => {
                let len = (*p).buttons.len() + 1;
                (*p).hot = None;
                match w {
                    27 => (*p).answer = Some(2),
                    13 | 32 => {
                        let i = (*p).focus;
                        (*p).select(i)
                    }
                    9 | 39 | 40 => (*p).focus = ((*p).focus + 1) % len,
                    37 | 38 => (*p).focus = ((*p).focus + len - 1) % len,
                    _ => {}
                }
                InvalidateRect(hwnd, null(), 0);
                return 0;
            }
            _ => {}
        }
        DefWindowProcW(hwnd, msg, w, l)
    }
}
fn page(head: &str, body: &str, items: &[(i32, &str)], busy: bool) -> Result<i32> {
    let mut page = Box::new(Page {
        head: head.into(),
        body: body.into(),
        buttons: items.iter().map(|(id, s)| (*id, s.to_string())).collect(),
        focus: 0,
        hot: None,
        answer: None,
        progress: busy,
    });
    unsafe {
        let class = wide("SogouLite.Setup.Window");
        let instance = GetModuleHandleW(null());
        let wc = WNDCLASSW {
            lpfnWndProc: Some(dispatch),
            lpszClassName: class.as_ptr(),
            hInstance: instance,
            hCursor: LoadCursorW(null_mut(), IDC_ARROW),
            ..Default::default()
        };
        RegisterClassW(&wc);
        let dpi = GetDpiForSystem() as i32;
        let width = (W * dpi / 96)
            .min(GetSystemMetrics(SM_CXSCREEN) - 42)
            .min((GetSystemMetrics(SM_CYSCREEN) - 96) * W / H);
        let style = WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX;
        let mut rect = RECT {
            left: 0,
            top: 0,
            right: width,
            bottom: width * H / W,
        };
        AdjustWindowRect(&mut rect, style, 0);
        let (width, height) = (rect.right - rect.left, rect.bottom - rect.top);
        let hwnd = CreateWindowExW(
            0,
            class.as_ptr(),
            wide(TITLE).as_ptr(),
            style,
            (GetSystemMetrics(SM_CXSCREEN) - width) / 2,
            (GetSystemMetrics(SM_CYSCREEN) - height) / 2,
            width,
            height,
            null_mut(),
            null_mut(),
            instance,
            null(),
        );
        ensure!(!hwnd.is_null(), "无法打开安装器");
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, (&mut *page as *mut Page) as isize);
        if busy {
            SetTimer(hwnd, 1, 160, None);
        }
        ShowWindow(hwnd, SW_SHOWNORMAL);
        let mut msg = MSG::default();
        while page.answer.is_none() && GetMessageW(&mut msg, null_mut(), 0, 0) > 0 {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
        DestroyWindow(hwnd);
        Ok(page.answer.unwrap_or(2))
    }
}
pub fn choose(head: &str, body: &str, items: &[(i32, &str)]) -> Result<i32> {
    page(head, body, items, false)
}
pub fn during<T>(title: &str, description: &str, work: impl FnOnce() -> Result<T>) -> Result<T> {
    DONE.store(false, Ordering::Release);
    progress(1);
    std::thread::scope(|scope| {
        let view = scope.spawn(|| page(title, description, &[], true));
        let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(work));
        if matches!(result, Ok(Ok(_))) {
            progress(100);
        }
        DONE.store(true, Ordering::Release);
        let _ = view.join();
        match result {
            Ok(out) => out,
            Err(payload) => std::panic::resume_unwind(payload),
        }
    })
}

#[test]
fn preview() -> Result<()> {
    let home = Page {
        head: "搜狗拼音离线版".into(),
        body: "内含 16.11 和 11.0 两款无组件版。\n安装与维护需要管理员权限，校验安装包无需提权。"
            .into(),
        buttons: vec![
            (
                101,
                "安装与维护\n安装、检查、修复或卸载本工具管理的版本".into(),
            ),
            (102, "校验安装包\n逐个核对两版内置文件，不修改系统".into()),
        ],
        focus: 0,
        hot: None,
        answer: None,
        progress: false,
    };
    assert_eq!(home.hit(348, 185), Some(0));
    assert_eq!(home.hit(200, 180), None);
    let Some(path) = std::env::var_os("SG_PREVIEW") else {
        return Ok(());
    };
    unsafe {
        let mut b = BITMAPINFO::default();
        b.bmiHeader.biSize = std::mem::size_of::<BITMAPINFOHEADER>() as u32;
        b.bmiHeader.biWidth = W;
        b.bmiHeader.biHeight = -H;
        b.bmiHeader.biPlanes = 1;
        b.bmiHeader.biBitCount = 32;
        let dc = CreateCompatibleDC(null_mut());
        let mut ptr = null_mut();
        let dib = CreateDIBSection(dc, &b, DIB_RGB_COLORS, &mut ptr, null_mut(), 0);
        ensure!(!ptr.is_null(), "preview bitmap");
        let old = SelectObject(dc, dib);
        home.render(dc, W, H);
        GdiFlush();
        let pixels = std::slice::from_raw_parts(ptr.cast::<u8>(), (W * H * 4) as usize);
        let mut bytes = Vec::new();
        for px in pixels.chunks_exact(4) {
            bytes.extend_from_slice(&[px[2], px[1], px[0]])
        }
        SelectObject(dc, old);
        DeleteObject(dib);
        DeleteDC(dc);
        let mut enc = png::Encoder::new(std::fs::File::create(path)?, W as u32, H as u32);
        enc.set_color(png::ColorType::Rgb);
        enc.write_header()?.write_image_data(&bytes)?;
    }
    Ok(())
}

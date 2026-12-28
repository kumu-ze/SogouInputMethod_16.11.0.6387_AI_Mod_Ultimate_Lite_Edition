use crate::{package::Version, win::wide};
use anyhow::{Context, Result, ensure};
use std::{
    path::Path,
    ptr::{null, null_mut},
};
use windows_sys::Win32::{
    Foundation::{ERROR_FILE_NOT_FOUND, ERROR_PATH_NOT_FOUND},
    System::Registry::*,
};

const ID: &str = "{E7EA138E-69F8-11D7-A6EA-00065B844310}";
const PROFILE: &str = "{E7EA138F-69F8-11D7-A6EA-00065B844311}";
const CATEGORIES: [&str; 9] = [
    "{046B8C80-1647-40F7-9B21-B93B81AABC1B}",
    "{13A016DF-560B-46CD-947A-4C3AF1E0E35D}",
    "{25504FB4-7BAB-4BC1-9C69-CF81890F0EF5}",
    "{34745C63-B2F0-4784-8B67-5E12C8701A31}",
    "{364215D9-75BC-11D7-A6EF-00065B84435C}",
    "{364215DA-75BC-11D7-A6EF-00065B84435C}",
    "{49D2F9CE-1F5E-11D7-A6D3-00065B84435C}",
    "{49D2F9CF-1F5E-11D7-A6D3-00065B84435C}",
    "{CCF05DD7-4A87-11D7-A6E2-00065B84435C}",
];

#[derive(Debug, Clone)]
pub struct Reg {
    pub path: String,
    pub field: Option<(String, u32, Vec<u8>)>,
}
impl Reg {
    fn key(path: &str) -> Self {
        Self {
            path: path.into(),
            field: None,
        }
    }
    fn value(path: &str, name: &str, ty: u32, bytes: Vec<u8>) -> Self {
        Self {
            path: path.into(),
            field: Some((name.into(), ty, bytes)),
        }
    }
    fn text(path: &str, name: &str, text: &str) -> Self {
        Self::value(
            path,
            name,
            REG_SZ,
            wide(text).into_iter().flat_map(u16::to_le_bytes).collect(),
        )
    }
    fn dword(path: &str, name: &str, value: u32) -> Self {
        Self::value(path, name, REG_DWORD, value.to_le_bytes().to_vec())
    }
    pub fn label(&self) -> String {
        format!(
            "HKLM\\{} {}",
            self.path,
            self.field.as_ref().map_or("[key]", |f| &f.0)
        )
    }
}
pub fn entries(v: Version, app: &Path, windows: &Path) -> Vec<Reg> {
    let mut out = vec![];
    let p = r"SOFTWARE\WOW6432Node\SogouInput";
    out.push(Reg::key(p));
    out.push(Reg::text(p, "", &app.to_string_lossy()));
    out.push(Reg::text(p, "Version", v.name()));
    out.push(Reg::text(p, "StartMenuFolder", "搜狗输入法"));
    out.push(Reg::dword(p, "EnableSogouEudc", 1));
    out.push(Reg::dword(p, "ImeHint", 0));
    if v == Version::V16 {
        for field in ["MIVersion", "CSVersion", "HQBOVersion"] {
            out.push(Reg::text(p, field, v.name()))
        }
        out.push(Reg::text(p, "VersionType", "Final"));
    }
    for (classes, arch) in [
        (r"SOFTWARE\Classes", "System32"),
        (r"SOFTWARE\Classes\WOW6432Node", "SysWOW64"),
    ] {
        let key = format!(r"{classes}\CLSID\{ID}");
        let server = format!(r"{key}\InProcServer32");
        out.push(Reg::key(&key));
        out.push(Reg::text(&key, "", "搜狗拼音输入法"));
        out.push(Reg::key(&server));
        out.push(Reg::text(
            &server,
            "",
            &windows.join(arch).join("SogouTSF.ime").to_string_lossy(),
        ));
        out.push(Reg::text(&server, "ThreadingModel", "Apartment"));
    }
    let tip = format!(r"SOFTWARE\Microsoft\CTF\TIP\{ID}");
    out.push(Reg::key(&tip));
    for path in ["Category", r"Category\Category", r"Category\Item"] {
        out.push(Reg::key(&format!(r"{tip}\{path}")));
    }
    out.push(Reg::key(&format!(r"{tip}\Category\Item\{ID}")));
    for cat in CATEGORIES {
        let k = format!(r"{tip}\Category\Category\{cat}");
        out.push(Reg::key(&k));
        out.push(Reg::key(&format!(r"{k}\{ID}")));
        out.push(Reg::key(&format!(r"{tip}\Category\Item\{ID}\{cat}")));
    }
    let profile = format!(r"{tip}\LanguageProfile\0x00000804\{PROFILE}");
    out.push(Reg::key(&format!(r"{tip}\LanguageProfile")));
    out.push(Reg::key(&format!(r"{tip}\LanguageProfile\0x00000804")));
    out.push(Reg::key(&profile));
    out.push(Reg::text(&profile, "Description", "搜狗拼音输入法"));
    out.push(Reg::text(
        &profile,
        "IconFile",
        &windows.join(r"System32\SogouTSF.ime").to_string_lossy(),
    ));
    out.push(Reg::dword(&profile, "IconIndex", 0));
    out.push(Reg::dword(&profile, "Enable", 1));
    out
}
struct Key(HKEY);
impl Drop for Key {
    fn drop(&mut self) {
        unsafe {
            RegCloseKey(self.0);
        }
    }
}
fn check(e: u32) -> Result<()> {
    if e != 0 {
        return Err(std::io::Error::from_raw_os_error(e as i32).into());
    }
    Ok(())
}
fn missing(e: u32) -> bool {
    matches!(e, ERROR_FILE_NOT_FOUND | ERROR_PATH_NOT_FOUND)
}
fn open(path: &str, access: u32) -> Result<Option<Key>> {
    let mut key = null_mut();
    let e = unsafe {
        RegOpenKeyExW(
            HKEY_LOCAL_MACHINE,
            wide(path).as_ptr(),
            0,
            access | KEY_WOW64_64KEY,
            &mut key,
        )
    };
    if missing(e) {
        return Ok(None);
    }
    check(e)?;
    Ok(Some(Key(key)))
}
pub fn exists(path: &str) -> Result<bool> {
    Ok(open(path, KEY_READ)?.is_some())
}
// Old installers can leave a replacement queued across a reboot. Never edit
// the shared Windows queue or let an older task overwrite a new installation.
pub fn check_pending() -> Result<()> {
    let key = open(
        r"SYSTEM\CurrentControlSet\Control\Session Manager",
        KEY_READ,
    )?
    .context("无法核对系统重启队列")?;
    for name in [
        "PendingFileRenameOperations",
        "PendingFileRenameOperations2",
    ] {
        let mut ty = 0;
        let mut buf = vec![0u16; 512 * 1024];
        let mut size = (buf.len() * 2) as u32;
        let rc = unsafe {
            RegQueryValueExW(
                key.0,
                wide(name).as_ptr(),
                null(),
                &mut ty,
                buf.as_mut_ptr().cast(),
                &mut size,
            )
        };
        if missing(rc) {
            continue;
        }
        check(rc)?;
        ensure!(ty == REG_MULTI_SZ && size % 2 == 0, "重启队列格式异常");
        ensure!(
            !pending_conflict(&buf[..size as usize / 2]),
            "发现搜狗相关的待重启文件操作，请先重启并核对原版本"
        );
    }
    Ok(())
}
fn pending_conflict(data: &[u16]) -> bool {
    let text = String::from_utf16_lossy(data).to_ascii_lowercase();
    [
        "sogoupy.ime",
        "sogoutsf.ime",
        r"\ime\sogoupy\",
        r"\sogouinput\",
        r"\sgaiinstall\pending\",
    ]
    .iter()
    .any(|s| text.contains(s))
}
#[test]
fn detect_legacy_reboot() {
    assert!(pending_conflict(&wide(
        "\\??\\C:\\other\0!\\??\\C:\\Windows\\SysWOW64\\SogouTSF.ime"
    )));
    assert!(!pending_conflict(&wide("\\??\\C:\\other.tmp\0\0")));
}
impl Reg {
    pub fn present(&self) -> Result<bool> {
        let Some(key) = open(&self.path, KEY_READ)? else {
            return Ok(false);
        };
        if let Some((name, kind, want)) = &self.field {
            let mut ty = 0;
            let mut bytes = vec![0; want.len()];
            let mut n = bytes.len() as u32;
            let e = unsafe {
                RegQueryValueExW(
                    key.0,
                    wide(name).as_ptr(),
                    null(),
                    &mut ty,
                    bytes.as_mut_ptr(),
                    &mut n,
                )
            };
            if missing(e) {
                return Ok(false);
            }
            check(e)?;
            ensure!(
                ty == *kind && n as usize == want.len() && bytes == *want,
                "注册值与清单不符，保留原值"
            );
        }
        Ok(true)
    }

    pub fn change(&self, on: bool) -> Result<()> {
        unsafe {
            if let Some((name, ty, bytes)) = &self.field {
                let key = open(&self.path, KEY_SET_VALUE)?.context("未找到注册表父键")?;
                if on {
                    check(RegSetValueExW(
                        key.0,
                        wide(name).as_ptr(),
                        0,
                        *ty,
                        bytes.as_ptr(),
                        bytes.len() as u32,
                    ))
                } else {
                    check(RegDeleteValueW(key.0, wide(name).as_ptr()))
                }
            } else if on {
                let mut key = null_mut();
                let mut disposition = 0;
                check(RegCreateKeyExW(
                    HKEY_LOCAL_MACHINE,
                    wide(&self.path).as_ptr(),
                    0,
                    null(),
                    0,
                    KEY_READ | KEY_WOW64_64KEY,
                    null(),
                    &mut key,
                    &mut disposition,
                ))?;
                let _key = Key(key);
                ensure!(disposition == REG_CREATED_NEW_KEY, "注册项已出现");
                Ok(())
            } else {
                let key = open(&self.path, KEY_READ)?.context("注册项不存在")?;
                let (mut sub, mut values) = (0, 0);
                check(RegQueryInfoKeyW(
                    key.0,
                    null_mut(),
                    null_mut(),
                    null(),
                    &mut sub,
                    null_mut(),
                    null_mut(),
                    &mut values,
                    null_mut(),
                    null_mut(),
                    null_mut(),
                    null_mut(),
                ))?;
                ensure!(sub == 0 && values == 0, "注册项中还有其他内容，拒绝删除");
                drop(key);
                check(RegDeleteKeyExW(
                    HKEY_LOCAL_MACHINE,
                    wide(&self.path).as_ptr(),
                    KEY_WOW64_64KEY,
                    0,
                ))
            }
        }
    }
}

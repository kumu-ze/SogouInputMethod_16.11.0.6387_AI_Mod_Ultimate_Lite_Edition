//! Typed registry values. Key creation and product-specific lists remain in apply_reg.ps1.
use crate::journal::Journal;
use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use std::{io, ptr};
use windows_sys::Win32::{
    Foundation::{ERROR_FILE_NOT_FOUND, ERROR_SUCCESS},
    System::Registry::*,
};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "Type", content = "Value")]
pub enum Data {
    String(String),
    ExpandString(String),
    DWord(i32),
}

impl Data {
    fn bytes(&self) -> Result<(u32, Vec<u8>)> {
        match self {
            Self::String(s) | Self::ExpandString(s) => {
                ensure!(!s.contains('\0'), "注册表字符串包含空字符");
                let bytes = s
                    .encode_utf16()
                    .chain([0])
                    .flat_map(u16::to_le_bytes)
                    .collect();
                Ok((
                    if matches!(self, Self::String(_)) {
                        REG_SZ
                    } else {
                        REG_EXPAND_SZ
                    },
                    bytes,
                ))
            }
            Self::DWord(n) => Ok((REG_DWORD, n.to_le_bytes().to_vec())),
        }
    }
    fn decode(ty: u32, bytes: &[u8]) -> Result<Self> {
        match ty {
            REG_DWORD => Ok(Self::DWord(i32::from_le_bytes(bytes.try_into()?))),
            REG_SZ | REG_EXPAND_SZ => {
                ensure!(bytes.len().is_multiple_of(2), "注册值长度无效");
                let mut chars: Vec<_> = bytes
                    .chunks_exact(2)
                    .map(|c| u16::from_le_bytes([c[0], c[1]]))
                    .collect();
                ensure!(
                    chars.pop() == Some(0) && !chars.contains(&0),
                    "注册值异常，保留原值"
                );
                let s = String::from_utf16(&chars)?;
                Ok(if ty == REG_SZ {
                    Self::String(s)
                } else {
                    Self::ExpandString(s)
                })
            }
            _ => bail!("注册值类型异常，保留原值"),
        }
    }
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "PascalCase")]
pub struct Change {
    kind: String,
    path: String,
    name: String,
    before: Option<Data>,
    after: Data,
}

pub trait Backend {
    fn read(&self, path: &str, name: &str) -> Result<Option<Data>>;
    fn write(&self, path: &str, name: &str, value: Option<&Data>) -> Result<()>;
}

pub fn set(
    reg: &impl Backend,
    tx: &mut Journal,
    path: String,
    name: String,
    after: Data,
) -> Result<()> {
    let before = reg.read(&path, &name)?;
    if before.as_ref() == Some(&after) {
        return Ok(());
    }
    let row = Change {
        kind: "Value".into(),
        path,
        name,
        before,
        after,
    };
    tx.record(&row)?;
    update(reg, &row, row.before.as_ref(), Some(&row.after))
}

fn update(
    reg: &impl Backend,
    c: &Change,
    expected: Option<&Data>,
    desired: Option<&Data>,
) -> Result<()> {
    ensure!(
        reg.read(&c.path, &c.name)?.as_ref() == expected,
        "注册值已经变化 {} {}",
        c.path,
        c.name
    );
    reg.write(&c.path, &c.name, desired)
        .with_context(|| format!("写入注册值失败 {} {}", c.path, c.name))?;
    ensure!(
        reg.read(&c.path, &c.name)?.as_ref() == desired,
        "注册值回读不一致 {} {}",
        c.path,
        c.name
    );
    Ok(())
}
pub fn undo(reg: &impl Backend, c: Change) -> Result<()> {
    ensure!(c.kind == "Value", "注册记录无效");
    if reg.read(&c.path, &c.name)? == c.before {
        return Ok(());
    }
    update(reg, &c, Some(&c.after), c.before.as_ref())
}

pub fn route(path: &str) -> Result<(HKEY, String, u32)> {
    ensure!(
        !path.contains(['\0', '/']) && path.split('\\').all(|c| !matches!(c, "" | "." | "..")),
        "无效注册表路径"
    );
    let p = path.to_ascii_lowercase();
    if let Some(sub) = p.strip_prefix("registry::hkey_current_user\\") {
        ensure!(
            matches!(
                sub,
                r"software\classes\sogoucelldict\shell\open\command"
                    | r"software\classes\sogouskinfile\shell\open\command"
            ),
            "未登记的用户关联项"
        );
        return Ok((HKEY_CURRENT_USER, sub.into(), KEY_WOW64_64KEY));
    }
    let sub = p
        .strip_prefix("registry::hkey_local_machine\\")
        .context("不支持的注册表根键")?;
    let (path, view) =
        if let Some(suffix) = sub.strip_prefix("software\\classes\\wow6432node\\clsid\\") {
            (
                format!("software\\classes\\clsid\\{suffix}"),
                KEY_WOW64_32KEY,
            )
        } else {
            (sub.into(), KEY_WOW64_64KEY)
        };
    let allowed = [
        r"software\wow6432node\sogouinput",
        r"software\wow6432node\microsoft\windows\currentversion\uninstall\sogou input",
        r"software\microsoft\ctf\tip\{e7ea138e-69f8-11d7-a6ea-00065b844310}",
        r"software\classes\clsid\{e7ea138e-69f8-11d7-a6ea-00065b844310}",
        r"software\classes\.ssf",
        r"software\classes\.scel",
        r"software\classes\sogoucelldict",
        r"software\classes\sogouskinfile",
    ];
    ensure!(
        allowed.iter().any(|base| path == *base
            || path
                .strip_prefix(base)
                .is_some_and(|suffix| suffix.starts_with('\\'))),
        "不在 R4 注册表清单内 {path}"
    );
    Ok((HKEY_LOCAL_MACHINE, path, view))
}
pub struct Windows;
pub(crate) struct Key(HKEY);
impl Drop for Key {
    fn drop(&mut self) {
        unsafe {
            RegCloseKey(self.0);
        }
    }
}
fn checked(status: u32) -> Result<()> {
    if status != ERROR_SUCCESS {
        return Err(io::Error::from_raw_os_error(status as i32).into());
    }
    Ok(())
}
fn wide(s: &str) -> Result<Vec<u16>> {
    ensure!(!s.contains('\0'), "注册值名称无效");
    Ok(s.encode_utf16().chain([0]).collect())
}
impl Key {
    // 仅供卸载模块使用。相对路径与视图都来自代码中的固定表，不接收外部键名。
    pub(crate) fn machine(path: &str, view: u32, mode: u32) -> Result<Option<Self>> {
        let mut raw = ptr::null_mut();
        let status = unsafe {
            RegOpenKeyExW(
                HKEY_LOCAL_MACHINE,
                wide(path)?.as_ptr(),
                0,
                view | mode,
                &mut raw,
            )
        };
        if status == ERROR_FILE_NOT_FOUND {
            return Ok(None);
        }
        checked(status).with_context(|| format!("无法核对登记 {path}"))?;
        Ok(Some(Key(raw)))
    }

    pub(crate) fn remove_child(&self, name: &str) -> Result<()> {
        ensure!(!name.is_empty() && !name.contains('\\'), "无效的子项名");
        checked(unsafe { RegDeleteTreeW(self.0, wide(name)?.as_ptr()) })
            .with_context(|| format!("注销失败 {name}"))
    }

    fn open(path: &str, mode: u32) -> Result<Self> {
        let (base, sub, view) = route(path)?;
        let mut raw = ptr::null_mut();
        checked(unsafe { RegOpenKeyExW(base, wide(&sub)?.as_ptr(), 0, view | mode, &mut raw) })
            .with_context(|| format!("无法打开注册表项 {path}"))?;
        Ok(Key(raw))
    }
}

impl Key {
    pub(crate) fn value(&self, name: &str) -> Result<Option<Data>> {
        let key = self;
        let n = wide(name)?;
        let (mut ty, mut len) = (0, 0);
        let code = unsafe {
            RegQueryValueExW(
                key.0,
                n.as_ptr(),
                ptr::null(),
                &mut ty,
                ptr::null_mut(),
                &mut len,
            )
        };
        if code == ERROR_FILE_NOT_FOUND {
            return Ok(None);
        }
        checked(code)?;
        ensure!((1..=1_048_576).contains(&len), "注册值长度异常");
        let mut data = vec![0u8; len as usize];
        checked(unsafe {
            RegQueryValueExW(
                key.0,
                n.as_ptr(),
                ptr::null(),
                &mut ty,
                data.as_mut_ptr(),
                &mut len,
            )
        })?;
        Ok(Some(Data::decode(ty, &data[..len as usize])?))
    }
}
impl Backend for Windows {
    fn read(&self, path: &str, name: &str) -> Result<Option<Data>> {
        Key::open(path, KEY_QUERY_VALUE)?.value(name)
    }
    fn write(&self, path: &str, name: &str, value: Option<&Data>) -> Result<()> {
        let key = Key::open(path, KEY_SET_VALUE)?;
        let n = wide(name)?;
        if let Some(v) = value {
            let (ty, bytes) = v.bytes()?;
            checked(unsafe {
                RegSetValueExW(
                    key.0,
                    n.as_ptr(),
                    0,
                    ty,
                    bytes.as_ptr(),
                    bytes.len().try_into()?,
                )
            })
        } else {
            checked(unsafe { RegDeleteValueW(key.0, n.as_ptr()) })
        }
    }
}

pub fn check(data: &Data) -> Result<Data> {
    let (ty, bytes) = data.bytes()?;
    Data::decode(ty, &bytes)
}

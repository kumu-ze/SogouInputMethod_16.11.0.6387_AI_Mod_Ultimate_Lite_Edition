use crate::journal::Journal;
use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{
    collections::HashSet,
    fs::{self, File, OpenOptions},
    io::{self, Write},
    os::windows::{
        ffi::OsStrExt,
        fs::{MetadataExt, OpenOptionsExt},
    },
    path::{Path, PathBuf},
    ptr,
};
use windows_sys::Win32::{
    Foundation::GENERIC_READ, Storage::FileSystem::*, System::Com::CoCreateGuid,
};

pub fn id() -> Result<String> {
    let mut g = windows_sys::core::GUID::from_u128(0);
    // SAFETY: the result points to a private GUID and no COM apartment is required.
    ensure!(unsafe { CoCreateGuid(&mut g) } >= 0, "无法生成事务编号");
    Ok(format!(
        "{:08x}{:04x}{:04x}{:016x}",
        g.data1,
        g.data2,
        g.data3,
        u64::from_be_bytes(g.data4)
    ))
}
pub fn is_id(s: &str) -> bool {
    s.len() == 32 && s.bytes().all(|b| b.is_ascii_hexdigit())
}
fn wide(p: &Path) -> Vec<u16> {
    p.as_os_str().encode_wide().chain([0]).collect()
}

// Reject aliases before Windows normalizes the name. The old R4 contract accepts
// absolute local drive paths only. Existing ancestors must not be reparse points.
pub fn plain(path: &Path) -> Result<()> {
    let s = path.to_str().context("路径编码无效")?;
    let b = s.as_bytes();
    ensure!(
        b.len() > 3
            && b[0].is_ascii_alphabetic()
            && &b[1..3] == b":\\"
            && !s[3..].contains([':', '/', '*', '?', '[', ']', '"', '<', '>', '|'])
            && !s.chars().any(char::is_control),
        "无效文件路径 {s}"
    );
    for name in s[3..].split('\\') {
        let base = name
            .split('.')
            .next()
            .unwrap()
            .trim_end()
            .to_ascii_uppercase();
        ensure!(
            !name.is_empty()
                && !name.ends_with(['.', ' '])
                && !matches!(
                    base.as_str(),
                    "CON" | "PRN" | "AUX" | "NUL" | "CONIN$" | "CONOUT$"
                )
                && !((base.starts_with("COM") || base.starts_with("LPT"))
                    && base.len() == 4
                    && base.as_bytes()[3].is_ascii_digit()),
            "无效文件路径 {s}"
        );
    }
    for p in path.ancestors() {
        match fs::symlink_metadata(p) {
            Ok(m) => ensure!(
                m.file_attributes() & FILE_ATTRIBUTE_REPARSE_POINT == 0,
                "路径包含链接，已停止 {}",
                p.display()
            ),
            Err(err) if err.kind() == io::ErrorKind::NotFound => (),
            Err(e) => return Err(e.into()),
        }
    }
    Ok(())
}

pub(crate) fn hash(file: &mut File) -> Result<String> {
    let mut sha = Sha256::new();
    io::copy(file, &mut sha)?;
    Ok(format!("{:X}", sha.finalize()))
}
pub fn fingerprint(bytes: &[u8]) -> String {
    format!("{:X}", Sha256::digest(bytes))
}

fn read_file(p: &Path) -> io::Result<File> {
    OpenOptions::new()
        .read(true)
        .share_mode(FILE_SHARE_READ)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(p)
}
pub fn digest(p: &Path) -> Result<String> {
    plain(p)?;
    match read_file(p) {
        Ok(mut f) => hash(&mut f).with_context(|| format!("无法校验 {}", p.display())),
        Err(e) if e.kind() == io::ErrorKind::NotFound => Ok(String::new()),
        Err(e) => Err(e).with_context(|| format!("无法读取 {}", p.display())),
    }
}
fn create(p: &Path, write: impl FnOnce(&mut File) -> Result<()>) -> Result<()> {
    plain(p)?;
    let mut f = OpenOptions::new()
        .write(true)
        .create_new(true)
        .share_mode(0)
        .open(p)?;
    let result = write(&mut f).and_then(|_| Ok(f.sync_all()?));
    drop(f);
    if result.is_err() {
        let _ = fs::remove_file(p);
    }
    result
}
pub fn publish_new(src: &Path, dst: &Path) -> Result<()> {
    plain(src)?;
    plain(dst)?;
    // No overwrite: active.json, numbered records and new program files must not collide.
    let result = unsafe {
        MoveFileExW(
            wide(src).as_ptr(),
            wide(dst).as_ptr(),
            MOVEFILE_WRITE_THROUGH,
        )
    };
    if result == 0 {
        return Err(io::Error::last_os_error())
            .with_context(|| format!("无法写入 {}", dst.display()));
    }
    Ok(())
}
pub fn save_new(dst: &Path, data: &[u8]) -> Result<()> {
    let temp = dst.with_file_name(format!("{}.tmp", id()?));
    create(&temp, |f| Ok(f.write_all(data)?))?;
    let result = publish_new(&temp, dst);
    if result.is_err() {
        let _ = fs::remove_file(temp);
    }
    result
}
fn copy_checked(src: &Path, dst: &Path, expected: &str) -> Result<()> {
    plain(src)?;
    ensure!(!expected.is_empty(), "缺少文件摘要");
    let mut input = read_file(src)?;
    create(dst, |output| {
        io::copy(&mut input, output)?;
        Ok(())
    })?;
    ensure!(digest(dst)? == expected, "文件校验失败 {}", src.display());
    Ok(())
}

#[derive(Deserialize, Serialize, Debug, Clone)]
#[serde(rename_all = "PascalCase")]
pub struct Pair {
    pub src: PathBuf,
    pub dst: PathBuf,
}

#[derive(Deserialize, Serialize, Debug, Clone)]
#[serde(rename_all = "PascalCase")]
pub struct Change {
    pub kind: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub src: Option<PathBuf>,
    pub dst: PathBuf,
    pub before: String,
    pub after: String,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub save: Option<String>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub placeholder: bool,
}

pub fn plan(folder: &Path, pairs: Vec<Pair>) -> Result<Vec<Change>> {
    let mut seen = HashSet::new();
    let mut out = vec![];
    for Pair { src, dst } in pairs {
        ensure!(
            seen.insert(dst.to_string_lossy().to_uppercase()),
            "重复目标 {}",
            dst.display()
        );
        let after = digest(&src)?;
        ensure!(!after.is_empty(), "缺少安装文件 {}", src.display());
        let before = digest(&dst)?;
        if before == after {
            continue;
        }
        let save = format!("{}.bak", id()?);
        if !before.is_empty() {
            copy_checked(&dst, &folder.join(&save), &before)?;
        }
        out.push(Change {
            kind: "File".into(),
            src: Some(src),
            dst,
            before,
            after,
            save: Some(save),
            placeholder: false,
        });
    }
    Ok(out)
}
pub fn verify(pairs: &[Pair]) -> Result<()> {
    for pair in pairs {
        let hash = digest(&pair.src)?;
        ensure!(
            !hash.is_empty() && hash == digest(&pair.dst)?,
            "缺少文件或内容不符 {}",
            pair.dst.display()
        );
    }
    Ok(())
}

fn replace(src: &Path, dst: &Path, before: &str, after: &str) -> Result<()> {
    plain(dst)?;
    fs::create_dir_all(dst.parent().context("缺少父目录")?)?;
    let tmp = dst.with_file_name(format!(".sg-{}.tmp", id()?));
    copy_checked(src, &tmp, after)?;
    let result = (|| {
        ensure!(digest(dst)? == before, "文件已发生变化 {}", dst.display());
        if before.is_empty() {
            publish_new(&tmp, dst)?;
        } else {
            // Keep the actual replaced bytes until a second check catches concurrent changes.
            let old = tmp.with_extension("old");
            ensure!(digest(&old)?.is_empty(), "临时备份位置已占用");
            let ok = unsafe {
                ReplaceFileW(
                    wide(dst).as_ptr(),
                    wide(&tmp).as_ptr(),
                    wide(&old).as_ptr(),
                    0,
                    ptr::null(),
                    ptr::null(),
                )
            };
            if ok == 0 {
                return Err(io::Error::last_os_error())
                    .with_context(|| format!("替换失败 {}", dst.display()));
            }
            ensure!(
                digest(&old)? == before,
                "替换时发生并发修改，请核对 {}",
                old.display()
            );
            fs::remove_file(old)?;
        }
        ensure!(digest(dst)? == after, "写入后校验失败 {}", dst.display());
        Ok(())
    })();
    if result.is_err() {
        let _ = fs::remove_file(tmp);
    }
    result
}

fn backup(folder: &Path, c: &Change) -> Result<PathBuf> {
    let name = c.save.as_ref().context("缺少备份编号")?;
    ensure!(name.strip_suffix(".bak").is_some_and(is_id), "备份编号无效");
    let p = folder.join(name);
    ensure!(digest(&p)? == c.before, "备份校验失败 {}", c.dst.display());
    Ok(p)
}
pub fn install(tx: &mut Journal, changes: &[Change]) -> Result<()> {
    for c in changes {
        ensure!(
            c.kind == "File" && !c.placeholder && !c.after.is_empty() && c.after != c.before,
            "文件计划异常"
        );
        let src = c.src.as_ref().context("缺少安装文件")?;
        if !c.before.is_empty() {
            backup(&tx.folder, c)?;
        }
        ensure!(digest(src)? == c.after, "来源文件已变化 {}", src.display());
        ensure!(
            digest(&c.dst)? == c.before,
            "文件已发生变化 {}",
            c.dst.display()
        );
        tx.record(c)?;
        replace(src, &c.dst, &c.before, &c.after)?;
    }
    Ok(())
}
pub fn undo(folder: &Path, c: &Change) -> Result<()> {
    let dst = &c.dst;
    let now = digest(dst)?;
    if now == c.before {
        return Ok(());
    }
    ensure!(
        !c.after.is_empty() && now == c.after,
        "文件被其他程序修改，保留现场 {}",
        dst.display()
    );
    if !c.before.is_empty() {
        return replace(&backup(folder, c)?, dst, &now, &c.before);
    }
    if c.placeholder {
        ensure!(now == fingerprint(&[]), "占位文件已变化");
        let mut permissions = fs::metadata(dst)?.permissions();
        permissions.set_readonly(false);
        fs::set_permissions(dst, permissions)?;
    }
    remove_verified(dst, &now)
}

// 核对与删除共用一个句柄，避免哈希通过后再按文件名打开另一个文件。
pub(crate) fn remove_verified(dst: &Path, expected: &str) -> Result<()> {
    plain(dst)?;
    let mut file = OpenOptions::new()
        .access_mode(GENERIC_READ | DELETE)
        .share_mode(FILE_SHARE_READ)
        .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
        .open(dst)?;
    ensure!(
        hash(&mut file)? == expected,
        "文件发生变化，保留现场 {}",
        dst.display()
    );
    use std::os::windows::io::AsRawHandle;
    // 只有本项目的空占位文件需要移除只读标记，不改写用户文件属性。
    if file.metadata()?.permissions().readonly() && expected == fingerprint(&[]) {
        let info = FILE_DISPOSITION_INFO_EX {
            Flags: FILE_DISPOSITION_FLAG_DELETE
                | FILE_DISPOSITION_FLAG_IGNORE_READONLY_ATTRIBUTE
                | FILE_DISPOSITION_FLAG_FORCE_IMAGE_SECTION_CHECK,
        };
        // SAFETY: file 在调用期间持有 DELETE 权限，结构体和长度匹配。
        if unsafe {
            SetFileInformationByHandle(
                file.as_raw_handle(),
                FileDispositionInfoEx,
                (&info as *const FILE_DISPOSITION_INFO_EX).cast(),
                std::mem::size_of_val(&info) as u32,
            )
        } == 0
        {
            return Err(io::Error::last_os_error()).context("移除只读占位文件失败");
        }
        return Ok(());
    }
    let disposition = FILE_DISPOSITION_INFO { DeleteFile: true };
    if unsafe {
        SetFileInformationByHandle(
            file.as_raw_handle(),
            FileDispositionInfo,
            (&disposition as *const FILE_DISPOSITION_INFO).cast(),
            std::mem::size_of_val(&disposition) as u32,
        )
    } == 0
    {
        bail!(
            "移除文件失败 {} {}",
            dst.display(),
            io::Error::last_os_error()
        );
    }
    Ok(())
}

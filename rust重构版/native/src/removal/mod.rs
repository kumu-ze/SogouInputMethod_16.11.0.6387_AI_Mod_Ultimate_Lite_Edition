//! 两个入口共用同一份卸载规则。先注销，后删除。占用只影响清理，不重装输入法。
mod registration;
#[cfg(test)]
mod tests;

use crate::files;
use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize};
use std::{
    collections::{BTreeMap, HashSet},
    fs::{self, OpenOptions},
    io::Read,
    os::windows::fs::OpenOptionsExt,
    path::PathBuf,
};
use windows_sys::Win32::{
    Storage::FileSystem::{FILE_FLAG_OPEN_REPARSE_POINT, FILE_SHARE_READ},
    System::SystemInformation::GetSystemWindowsDirectoryW,
};

#[derive(Deserialize)]
struct Catalog {
    program: BTreeMap<String, String>,
    system: BTreeMap<String, String>,
    legacy: Vec<String>,
}

fn catalog(version: &str) -> Result<Catalog> {
    let mut all: BTreeMap<String, Catalog> = serde_json::from_str(include_str!("catalog.json"))?;
    all.remove(version).context("没有匹配的 R4 卸载清单")
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "PascalCase", deny_unknown_fields)]
struct Record {
    version: String,
    location: PathBuf,
    items: Vec<Entry>,
}

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "PascalCase", deny_unknown_fields)]
struct Entry {
    name: String,
    hash: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "PascalCase", deny_unknown_fields)]
pub struct Target {
    directory: PathBuf,
    version: String,
}

// 生产入口不能指定 Windows 目录或传入自定义系统文件列表。
fn windows_dir() -> Result<PathBuf> {
    let mut buf = [0u16; 32768];
    // SAFETY: 传入的长度以 UTF-16 字符计，返回长度在读取前核对。
    let n = unsafe { GetSystemWindowsDirectoryW(buf.as_mut_ptr(), buf.len() as u32) } as usize;
    ensure!(n > 0 && n < buf.len(), "无法定位 Windows 目录");
    Ok(String::from_utf16(&buf[..n])?.into())
}

pub struct Removal {
    target: Target,
    windows: PathBuf,
    manifest: PathBuf,
    digest: String,
    files: BTreeMap<PathBuf, String>,
}

#[derive(Serialize, Default)]
#[serde(rename_all = "PascalCase")]
pub struct Preview {
    digest: String,
    ready: Vec<PathBuf>,
    busy: Vec<PathBuf>,
    changed: Vec<PathBuf>,
}

#[derive(Serialize)]
#[serde(rename_all = "PascalCase")]
pub struct Plan {
    preview: Preview,
    token: String,
}

#[derive(Serialize, Default)]
#[serde(rename_all = "PascalCase")]
pub struct Outcome {
    removed: usize,
    pending: Vec<PathBuf>,
    kept: Vec<PathBuf>,
    complete: bool,
}

impl Target {
    pub fn inspect(self) -> Result<Removal> {
        let catalog = catalog(&self.version)?;
        self.load(windows_dir()?, &catalog)
    }

    fn load(self, windows: PathBuf, catalog: &Catalog) -> Result<Removal> {
        let dir = &self.directory;
        files::plain(dir)?;
        let path = dir.to_str().context("安装路径无效")?;
        ensure!(
            dir.file_name()
                .is_some_and(|n| n.eq_ignore_ascii_case("SogouInput"))
                && !path
                    .to_ascii_lowercase()
                    .starts_with(&format!("{}\\", windows.display()).to_ascii_lowercase()),
            "只允许卸载专用的 SogouInput 目录"
        );
        let manifest = dir.join("SGAI-files.json");
        files::plain(&manifest)?;
        let mut bytes = Vec::new();
        OpenOptions::new()
            .read(true)
            .share_mode(FILE_SHARE_READ)
            .custom_flags(FILE_FLAG_OPEN_REPARSE_POINT)
            .open(&manifest)
            .context("没有找到文件清单或无法打开")?
            .take(1_048_577)
            .read_to_end(&mut bytes)?;
        ensure!(bytes.len() <= 1_048_576, "卸载清单过大");
        let record: Record =
            serde_json::from_slice(bytes.strip_prefix(b"\xef\xbb\xbf").unwrap_or(&bytes))
                .context("卸载清单格式不正确")?;
        ensure!(
            record.version == self.version
                && record
                    .location
                    .as_os_str()
                    .eq_ignore_ascii_case(dir.as_os_str()),
            "清单与安装位置或版本不符"
        );
        let mut seen = HashSet::new();
        let mut files = BTreeMap::new();
        let mut old_script = false;
        for item in record.items {
            let name = &item.name;
            let hash = item.hash.to_ascii_uppercase();
            ensure!(
                hash.len() == 64
                    && hash.bytes().all(|b| b.is_ascii_hexdigit())
                    && seen.insert(name.to_ascii_lowercase()),
                "卸载清单摘要无效或项目重复"
            );
            // 可变的只有构建时生成的维护文件和安装时生成的快捷方式。
            // 其他路径必须精确匹配发布档，不能靠伪造清单扩大删除范围。
            match name.as_str() {
                "uninstall.ps1" => old_script = catalog.legacy.contains(&hash),
                "undo_install.ps1" | "sg-r4-core.exe" | "皮肤目录（C盘皮肤列表）.lnk" => {
                    ()
                }
                _ => ensure!(
                    catalog.program.get(name) == Some(&hash),
                    "文件不在本版清单内或摘要不符 {name}"
                ),
            }
            if name.to_ascii_lowercase().ends_with(".scel") {
                continue;
            }
            let dst = dir.join(name);
            files::plain(&dst)?;
            files.insert(dst, hash);
        }
        for name in [
            "apply_reg.ps1",
            "uninstall.ps1",
            &format!(r"{}\SGTool.exe", self.version),
            &format!(r"{}\Resource.dll", self.version),
        ] {
            ensure!(
                files.contains_key(&dir.join(name)),
                "无法核对本版清单，缺少 {name}"
            );
        }
        ensure!(
            old_script || files.contains_key(&dir.join("sg-r4-core.exe")),
            "无法核对卸载脚本版本"
        );
        for (name, hash) in &catalog.system {
            let dst = windows.join(name);
            files::plain(&dst)?;
            files.insert(dst, hash.clone());
        }
        Ok(Removal {
            target: self,
            windows,
            manifest,
            digest: files::fingerprint(&bytes),
            files,
        })
    }
}

impl Removal {
    pub fn plan(&self) -> Result<Plan> {
        let mut preview = Preview {
            digest: self.digest.clone(),
            ..Preview::default()
        };
        for (path, hash) in &self.files {
            files::plain(path)?;
            match files::digest(path) {
                Ok(value) if value.is_empty() => (),
                Ok(value) if &value == hash => preview.ready.push(path.clone()),
                Ok(_) => preview.changed.push(path.clone()),
                Err(_) => preview.busy.push(path.clone()),
            }
        }
        // 令牌绑定本次预览的清单和每个文件的状态。确认后重新扫描，不接收用户提供的删除列表。
        let token = files::fingerprint(&serde_json::to_vec(&preview)?);
        Ok(Plan { preview, token })
    }

    fn unchanged(&self, digest: &str) -> Result<()> {
        ensure!(
            self.digest == digest && files::digest(&self.manifest)? == digest,
            "确认期间清单已变化，请重新检测"
        );
        Ok(())
    }

    pub fn check_registered(&self) -> Result<()> {
        registration::check_registered(&registration::Windows, &self.target, &self.windows)
    }

    pub fn detach(&self, digest: &str) -> Result<()> {
        self.unchanged(digest)?;
        registration::detach(&registration::Windows, &self.target, &self.windows)
    }

    pub fn remove(&self, digest: &str, token: Option<&str>) -> Result<Outcome> {
        self.clean(digest, token, || {
            registration::check_detached(&registration::Windows)
        })
    }

    fn clean(
        &self,
        digest: &str,
        token: Option<&str>,
        detached: impl Fn() -> Result<()>,
    ) -> Result<Outcome> {
        detached()?;
        self.unchanged(digest)?;
        let plan = self.plan()?;
        if let Some(confirmed) = token {
            ensure!(
                plan.token == confirmed,
                "确认期间待移除文件已变化，请重新检测"
            );
        }
        detached()?;
        self.unchanged(digest)?;
        let mut out = Outcome::default();
        for path in &plan.preview.ready {
            // 文件可能被 IME 映射。按句柄重新核对，失败时不强行结束应用，也不安排重启删除。
            if files::remove_verified(path, &self.files[path]).is_ok() {
                out.removed += 1;
            }
        }
        // 执行后重新读取文件系统。不能仅根据删除 API 的返回值宣布成功。
        let after = self.plan()?.preview;
        out.pending = after.busy;
        out.pending.extend(after.ready);
        out.kept = after.changed;
        if out.pending.is_empty() {
            detached()?;
            self.unchanged(digest)?;
            files::remove_verified(&self.manifest, digest)
                .context("未能移除清单，请稍后继续卸载")?;
            out.complete = true;
        }
        self.remove_empty_folders();
        Ok(out)
    }

    fn remove_empty_folders(&self) {
        let root = &self.target.directory;
        let mut parents = HashSet::new();
        for path in self.files.keys().filter(|path| path.starts_with(root)) {
            for dir in path
                .ancestors()
                .skip(1)
                .take_while(|dir| dir.starts_with(root))
            {
                parents.insert(dir);
            }
        }
        let mut dirs: Vec<_> = parents.into_iter().collect();
        dirs.sort_by_key(|dir| std::cmp::Reverse(dir.components().count()));
        for dir in dirs {
            if files::plain(dir).is_ok() {
                // 不递归。词库、皮肤、日志或未知文件存在时保留该目录。
                let _ = fs::remove_dir(dir);
            }
        }
    }
}

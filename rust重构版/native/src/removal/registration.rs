//! 固定的六个卸载项。先核对两种位数、路径和版本，最后才移除产品与卸载入口。
use super::Target;
use crate::registry::{Data, Key};
use anyhow::{Context, Result, bail, ensure};
use std::path::Path;
use windows_sys::Win32::{Storage::FileSystem::DELETE, System::Registry::*};

const APP: &str = r"SOFTWARE\SogouInput";
const UNINSTALL: &str = r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Sogou Input";
const TIP: &str = r"SOFTWARE\Microsoft\CTF\TIP\{E7EA138E-69F8-11D7-A6EA-00065B844310}";
const COM: &str = r"SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}";
const SERVER: &str =
    r"SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32";
const VIEWS: [u32; 2] = [KEY_WOW64_64KEY, KEY_WOW64_32KEY];

pub(super) trait Registration {
    fn exists(&self, path: &str, view: u32) -> Result<bool>;
    fn text(&self, path: &str, view: u32, name: &str) -> Result<String>;
    fn delete(&self, path: &str, view: u32) -> Result<()>;
}

pub(super) struct Windows;
impl Registration for Windows {
    fn exists(&self, path: &str, view: u32) -> Result<bool> {
        Ok(Key::machine(path, view, KEY_QUERY_VALUE)?.is_some())
    }

    fn text(&self, path: &str, view: u32, name: &str) -> Result<String> {
        let key = Key::machine(path, view, KEY_QUERY_VALUE)?.context("缺少输入法登记")?;
        match key.value(name)? {
            Some(Data::String(text)) => Ok(text),
            _ => bail!("缺少可核对的登记值 {path} {name}"),
        }
    }

    fn delete(&self, path: &str, view: u32) -> Result<()> {
        let (base, name) = path.rsplit_once('\\').context("无效的登记路径")?;
        let mode = KEY_QUERY_VALUE | KEY_ENUMERATE_SUB_KEYS | KEY_SET_VALUE | DELETE;
        Key::machine(base, view, mode)?
            .context("登记已变化")?
            .remove_child(name)
    }
}

pub(super) fn check_detached(reg: &impl Registration) -> Result<()> {
    for view in VIEWS {
        for key in [APP, UNINSTALL, TIP, COM] {
            ensure!(!reg.exists(key, view)?, "仍有输入法登记，已保留文件 {key}");
        }
    }
    Ok(())
}

pub(super) fn check_registered(
    reg: &impl Registration,
    target: &Target,
    windows: &Path,
) -> Result<()> {
    let view = KEY_WOW64_32KEY;
    let dir = target.directory.to_str().context("安装目录编码无效")?;
    let cmd = reg
        .text(UNINSTALL, view, "UninstallString")?
        .to_ascii_lowercase();
    let script = format!(r"{dir}\uninstall.ps1").to_ascii_lowercase();
    ensure!(
        !reg.exists(APP, KEY_WOW64_64KEY)? && !reg.exists(UNINSTALL, KEY_WOW64_64KEY)?,
        "存在其他位数的安装登记，请先核对"
    );
    ensure!(
        reg.text(APP, view, "Version")? == target.version
            && reg
                .text(APP, view, "")?
                .trim_end_matches('\\')
                .eq_ignore_ascii_case(dir)
            && reg
                .text(UNINSTALL, view, "InstallLocation")?
                .trim_end_matches('\\')
                .eq_ignore_ascii_case(dir)
            && (cmd.ends_with(&format!("\"{script}\"")) || cmd.ends_with(&format!(" {script}"))),
        "本机登记的版本或卸载路径已变化"
    );
    for (view, folder) in VIEWS.into_iter().zip(["System32", "SysWOW64"]) {
        if reg.exists(COM, view)? {
            let expected = windows.join(folder).join("SogouTSF.ime");
            ensure!(
                reg.text(SERVER, view, "")?
                    .eq_ignore_ascii_case(&expected.to_string_lossy()),
                "输入服务指向其他文件，保留登记 {folder}"
            );
        }
    }
    Ok(())
}

pub(super) fn detach(reg: &impl Registration, target: &Target, windows: &Path) -> Result<()> {
    check_registered(reg, target, windows)?;
    for path in [TIP, COM] {
        for view in VIEWS {
            // 某些系统的两种视图共享同一项，第一遍后可能已不存在。
            if reg.exists(path, view)? {
                reg.delete(path, view)?;
            }
        }
    }
    reg.delete(APP, KEY_WOW64_32KEY)?;
    reg.delete(UNINSTALL, KEY_WOW64_32KEY)?;
    check_detached(reg)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::cell::RefCell;
    use std::collections::HashSet;

    #[derive(Default)]
    struct Mock {
        removed: RefCell<HashSet<(String, u32)>>,
        conflict: bool,
    }
    impl Registration for Mock {
        fn exists(&self, path: &str, view: u32) -> Result<bool> {
            Ok((view == KEY_WOW64_32KEY || matches!(path, COM | TIP))
                && !self.removed.borrow().contains(&(path.into(), view)))
        }
        fn text(&self, path: &str, view: u32, name: &str) -> Result<String> {
            Ok(match (path, name) {
                (APP, "Version") => "16.11.0.6387",
                (UNINSTALL, "UninstallString") => {
                    r#"powershell -File "C:\SogouInput\uninstall.ps1""#
                }
                (SERVER, _) if view == KEY_WOW64_64KEY => r"C:\Windows\System32\SogouTSF.ime",
                (SERVER, _) if self.conflict => r"C:\other.ime",
                (SERVER, _) => r"C:\Windows\SysWOW64\SogouTSF.ime",
                _ => r"C:\SogouInput",
            }
            .into())
        }
        fn delete(&self, path: &str, view: u32) -> Result<()> {
            assert!(self.removed.borrow_mut().insert((path.into(), view)));
            Ok(())
        }
    }
    #[test]
    fn both_views_checked_before_any_removal() -> Result<()> {
        let mut mock = Mock {
            conflict: true,
            ..Mock::default()
        };
        let target = Target {
            version: "16.11.0.6387".into(),
            directory: r"C:\SogouInput".into(),
        };
        let windows = Path::new(r"C:\Windows");
        assert!(detach(&mock, &target, windows).is_err());
        assert!(mock.removed.borrow().is_empty());
        assert!(check_detached(&mock).is_err());
        mock.conflict = false;
        detach(&mock, &target, windows)?;
        assert_eq!(mock.removed.borrow().len(), 6);
        check_detached(&mock)
    }
}

use crate::{
    package::{Asset, Version, digest},
    registry::{self, Reg},
    transaction::{Resources, plain, publish},
    win::{Firewall, Paths, Profile, Rule},
};
use anyhow::{Context, Result, ensure};
use std::{fs, path::PathBuf};

#[derive(Debug, Clone)]
pub enum Action {
    Block(Rule),
    File(PathBuf, Asset),
    Register(Reg),
    Activate,
}
impl Action {
    pub fn label(&self) -> String {
        match self {
            Self::File(path, asset) => format!("{} {}", asset.hash, path.display()),
            Self::Register(r) => r.label(),
            Self::Block(r) => format!("{} {}", r.id, r.path),
            Self::Activate => "启用当前用户的搜狗 TSF 配置".into(),
        }
    }
}

pub fn actions(paths: &Paths, v: Version, assets: Vec<Asset>) -> Vec<Action> {
    let mut steps = vec![];
    let mut files = vec![];
    for asset in assets {
        let path = if let Some(name) = asset.path.strip_prefix("ProgramFiles/") {
            paths.app.join(name)
        } else {
            paths.system.join(&asset.path)
        };
        let path: PathBuf = path.components().collect();
        if asset.path.to_ascii_lowercase().ends_with(".exe") {
            for inbound in [false, true] {
                steps.push(Action::Block(Rule {
                    id: format!(
                        "SogouLite.Rust.v1.{}.{}",
                        if inbound { "in" } else { "out" },
                        &digest(asset.path.as_bytes())[..24]
                    ),
                    path: path.to_string_lossy().into_owned(),
                    inbound,
                }));
            }
        }
        files.push(Action::File(path, asset));
    }
    steps.extend(files);
    steps.extend(
        registry::entries(v, &paths.app, &paths.system)
            .into_iter()
            .map(Action::Register),
    );
    steps.push(Action::Activate);
    steps
}

pub fn file_present(path: &std::path::Path, asset: &Asset) -> Result<bool> {
    if !plain(path)? {
        return Ok(false);
    }
    let m = fs::metadata(path)?;
    ensure!(
        m.is_file()
            && m.len() == asset.bytes.len() as u64
            && digest(&fs::read(path)?) == asset.hash,
        "文件内容已改变，停止操作并保留文件 {}",
        path.display()
    );
    Ok(true)
}
pub fn file_change(path: &std::path::Path, asset: &Asset, on: bool) -> Result<()> {
    if on {
        publish(path, &asset.bytes, false)
    } else {
        ensure!(file_present(path, asset)?, "目标消失");
        fs::remove_file(path)
            .with_context(|| format!("删除失败，请检查文件占用或权限。{}", path.display()))?;
        Ok(())
    }
}

pub struct Plan {
    steps: Vec<Action>,
    fw: Firewall,
    profile: Profile,
    on: bool,
}

// Uninstall order is the reverse of actions(). Keep the product record,
// program files, IME files and firewall rules together for the cleanup phase.
fn detach_boundary(steps: &[Action]) -> Result<usize> {
    ensure!(
        matches!(steps.first(), Some(Action::Activate)),
        "缺少停用步骤"
    );
    let mut saw_tip = false;
    let mut saw_server = false;
    for (i, step) in steps.iter().enumerate().skip(1) {
        let Action::Register(reg) = step else { break };
        if reg.path == r"SOFTWARE\WOW6432Node\SogouInput" {
            ensure!(saw_tip && saw_server, "输入服务登记计划不完整");
            return Ok(i);
        }
        if reg.path.starts_with(r"SOFTWARE\Microsoft\CTF\TIP\") {
            saw_tip = true;
        } else if reg.path.starts_with(r"SOFTWARE\Classes\CLSID\")
            || reg.path.starts_with(r"SOFTWARE\Classes\WOW6432Node\CLSID\")
        {
            saw_server = true;
        } else {
            anyhow::bail!("停用计划包含非输入服务项")
        }
    }
    anyhow::bail!("未找到产品登记步骤")
}

impl Plan {
    pub fn detach_boundary(&self) -> Result<usize> {
        ensure!(!self.on, "计划不是卸载");
        detach_boundary(&self.steps)
    }
    pub fn new(paths: &Paths, v: Version, on: bool) -> Result<Self> {
        let mut steps = actions(paths, v, v.load()?);
        if !on {
            steps.reverse()
        }
        Ok(Self {
            steps,
            fw: Firewall::new()?,
            profile: Profile::new()?,
            on,
        })
    }
    pub fn preflight(&self, paths: &Paths, fresh: bool) -> Result<()> {
        if self.on {
            self.fw.check()?;
        }
        registry::check_pending()?;
        if fresh {
            for key in [
                r"SOFTWARE\SogouInput",
                r"SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Sogou Input",
                r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\Sogou Input",
                r"SYSTEM\CurrentControlSet\Services\SogouSvc",
            ] {
                ensure!(!registry::exists(key)?, "发现已有搜狗记录，停止安装 {key}");
            }
            for dir in [
                &paths.app,
                &paths.system.join(r"System32\IME\SogouPY"),
                &paths.system.join(r"SysWOW64\IME\SogouPY"),
            ] {
                ensure!(!plain(dir)?, "已有搜狗目录，拒绝覆盖 {}", dir.display());
            }
        }
        for i in 0..self.count() {
            let exists = self.present(i).with_context(|| self.describe(i))?;
            ensure!(
                !fresh || !exists,
                "已有同名项目，拒绝覆盖 {}",
                self.describe(i)
            );
        }
        Ok(())
    }
    pub fn clean_empty(&self, paths: &Paths) {
        for step in &self.steps {
            if let Action::File(p, _) = step {
                for d in p.ancestors().skip(1) {
                    if !(d.starts_with(&paths.app)
                        || d.starts_with(paths.system.join(r"System32\IME\SogouPY"))
                        || d.starts_with(paths.system.join(r"SysWOW64\IME\SogouPY")))
                    {
                        break;
                    }
                    if plain(d).is_ok_and(|x| x) {
                        let _ = fs::remove_dir(d);
                    }
                }
            }
        }
    }
}

#[test]
fn detach_excludes_product_files_and_firewall() -> Result<()> {
    let paths = Paths {
        app: r"C:\Program Files (x86)\SogouInput".into(),
        system: r"C:\Windows".into(),
        state: r"C:\Program Files\SogouLite.Rust".into(),
    };
    for version in [Version::V11, Version::V16] {
        let mut steps = actions(
            &paths,
            version,
            vec![Asset {
                path: "ProgramFiles/test.exe".into(),
                hash: digest(b"a"),
                bytes: vec![b'a'].into(),
            }],
        );
        assert!(detach_boundary(&steps).is_err());
        steps.reverse();
        let n = detach_boundary(&steps)?;
        assert!(
            steps[1..n]
                .iter()
                .all(|a| matches!(a,Action::Register(r) if !r.path.ends_with("SogouInput")))
        );
        assert_eq!(steps[..n].iter().filter(|a|matches!(a,Action::Register(r) if r.path.ends_with("InProcServer32") && r.field.is_none())).count(),2);
        assert!(steps[n..].iter().all(
            |a| matches!(a,Action::Register(r) if r.path.ends_with("SogouInput"))
                || matches!(a, Action::Block(_) | Action::File(..))
        ));
    }
    Ok(())
}
impl Resources for Plan {
    fn count(&self) -> usize {
        self.steps.len()
    }
    fn describe(&self, i: usize) -> String {
        self.steps[i].label()
    }
    fn adding(&self, _: usize) -> bool {
        self.on
    }
    fn present(&self, i: usize) -> Result<bool> {
        match &self.steps[i] {
            Action::File(p, a) => file_present(p, a),
            Action::Block(rule) => rule.present(&self.fw),
            Action::Register(r) => r.present(),
            Action::Activate => self.profile.present(),
        }
    }
    fn change(&mut self, i: usize, on: bool) -> Result<()> {
        if on && matches!(self.steps[i], Action::Activate) {
            self.fw.check()?;
            for n in 0..self.count() {
                if !matches!(self.steps[n], Action::Activate) {
                    ensure!(self.present(n)?, "启用前核对失败 {}", self.describe(n));
                }
            }
        }
        match &self.steps[i] {
            Action::File(p, a) => file_change(p, a, on),
            Action::Block(rule) => rule.change(&self.fw, on),
            Action::Register(r) => r.change(on),
            Action::Activate => self.profile.change(on),
        }
    }
    fn verify(&self) -> Result<()> {
        if self.on {
            self.fw.check()?;
            self.profile.verify_enabled()?;
        }
        for i in 0..self.count() {
            ensure!(
                self.present(i).with_context(|| self.describe(i))? == self.on,
                "最终核对失败 {}",
                self.describe(i)
            );
        }
        Ok(())
    }
}

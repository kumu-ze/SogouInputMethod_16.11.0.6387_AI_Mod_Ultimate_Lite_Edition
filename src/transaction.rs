use crate::package::{Version, digest};
use anyhow::{Context, Result, bail, ensure};
use serde::{Deserialize, Serialize};
use std::{
    fs::{self, File},
    io::Write,
    os::windows::fs::MetadataExt,
    path::{Path, PathBuf},
};
use windows_sys::Win32::Storage::FileSystem::{
    MOVEFILE_REPLACE_EXISTING, MOVEFILE_WRITE_THROUGH, MoveFileExW,
};

pub fn plain(path: &Path) -> Result<bool> {
    ensure!(path.is_absolute(), "需要绝对路径");
    for p in path.ancestors() {
        match fs::symlink_metadata(p) {
            Ok(m) => ensure!(
                m.file_attributes() & 0x400 == 0,
                "遇到重解析点，已停止 {}",
                p.display()
            ),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => continue,
            Err(e) => return Err(e.into()),
        }
    }
    Ok(path.try_exists()?)
}

fn rename(src: &Path, dst: &Path, replace: bool) -> Result<()> {
    use std::os::windows::ffi::OsStrExt;
    let wide = |p: &Path| p.as_os_str().encode_wide().chain([0]).collect::<Vec<_>>();
    let flags = MOVEFILE_WRITE_THROUGH
        | if replace {
            MOVEFILE_REPLACE_EXISTING
        } else {
            0
        };
    if unsafe { MoveFileExW(wide(src).as_ptr(), wide(dst).as_ptr(), flags) } == 0 {
        return Err(std::io::Error::last_os_error().into());
    }
    Ok(())
}

pub fn publish(path: &Path, bytes: &[u8], replace: bool) -> Result<()> {
    let parent = path.parent().context("缺少父目录")?;
    plain(path)?;
    fs::create_dir_all(parent)?;
    plain(parent)?;
    let tmp = parent.join(format!(
        ".sg-{}-{}.tmp",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)?
            .as_nanos()
    ));
    let mut file = File::create_new(&tmp)?;
    let outcome = (|| {
        file.write_all(bytes)?;
        file.sync_all()?;
        drop(file);
        ensure!(
            digest(&fs::read(&tmp)?) == digest(bytes),
            "暂存文件校验失败"
        );
        rename(&tmp, path, replace)
    })();
    if outcome.is_err() {
        let _ = fs::remove_file(&tmp);
    }
    outcome
}

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct State {
    pub owner: String,
    pub installed: Option<Version>,
    pub pending: Option<Journal>,
}
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(deny_unknown_fields)]
pub struct Journal {
    pub target: Option<Version>,
    // Stable indices into a plan rebuilt from the executable. Never store commands or paths.
    pub layout: String,
    pub started: Vec<usize>,
}
impl State {
    pub fn new(owner: String) -> Self {
        Self {
            owner,
            installed: None,
            pending: None,
        }
    }
}
pub struct Store(pub PathBuf);
impl Store {
    fn file(&self) -> PathBuf {
        self.0.join("state-v1.json")
    }
    pub fn lock(&self) -> Result<File> {
        let path = self.0.join("setup.lock");
        plain(&path)?;
        fs::create_dir_all(&self.0)?;
        plain(&path)?;
        let file = File::options()
            .create(true)
            .truncate(false)
            .read(true)
            .write(true)
            .open(path)?;
        file.try_lock().context("另一个安装器正在工作")?;
        Ok(file)
    }
    pub fn read(&self, owner: &str) -> Result<State> {
        let path = self.file();
        if !plain(&path)? {
            return Ok(State::new(owner.into()));
        }
        let data: State =
            serde_json::from_slice(&fs::read(path)?).context("安装记录损坏，不会覆盖")?;
        ensure!(
            data.owner == owner || (data.installed.is_none() && data.pending.is_none()),
            "请使用原安装账户操作"
        );
        Ok(State {
            owner: owner.into(),
            ..data
        })
    }
    fn save(&self, state: &State) -> Result<()> {
        publish(&self.file(), &serde_json::to_vec(state)?, true)
    }
}

pub trait Resources {
    fn count(&self) -> usize;
    fn describe(&self, i: usize) -> String;
    fn adding(&self, i: usize) -> bool;
    // Returns an error on a foreign or modified object. Such objects are never overwritten.
    fn present(&self, i: usize) -> Result<bool>;
    fn change(&mut self, i: usize, present: bool) -> Result<()>;
    fn verify(&self) -> Result<()>;
    fn layout(&self) -> String {
        let mut lines = String::new();
        for i in 0..self.count() {
            lines.push_str(&format!("{} {}\n", self.adding(i), self.describe(i)))
        }
        digest(lines.as_bytes())
    }
}

fn set(plan: &mut impl Resources, i: usize, on: bool) -> Result<()> {
    if plan.present(i)? != on {
        plan.change(i, on)?;
    }
    ensure!(plan.present(i)? == on, "写入后回读不一致");
    Ok(())
}

pub fn recover(store: &Store, state: &mut State, plan: &mut impl Resources) -> Result<()> {
    let j = state.pending.as_ref().context("没有待恢复的事务")?;
    ensure!(
        j.layout == plan.layout()
            && j.started.iter().all(|i| *i < plan.count())
            && j.started.windows(2).all(|p| p[0] < p[1]),
        "恢复记录不匹配，请使用原安装器"
    );
    while let Some(i) = state.pending.as_ref().unwrap().started.last().copied() {
        let undo = !plan.adding(i);
        set(plan, i, undo).with_context(|| {
            format!(
                "恢复未完成，已保留日志。关闭占用程序后重试。{}",
                plan.describe(i)
            )
        })?;
        state.pending.as_mut().unwrap().started.pop();
        store.save(state)?;
    }
    state.pending = None;
    store.save(state)
}

pub fn execute(
    store: &Store,
    state: &mut State,
    target: Option<Version>,
    plan: &mut impl Resources,
) -> Result<usize> {
    execute_range(store, state, target, plan, Phase::Complete)
}

// Both uninstall phases retain the full 0.2 action list and layout hash. An
// interrupted phase is therefore recoverable by the existing journal reader.
enum Phase {
    Detach(usize),
    Cleanup(usize),
    Complete,
}

pub fn uninstall(
    store: &Store,
    state: &mut State,
    plan: &mut impl Resources,
    boundary: usize,
) -> Result<usize> {
    ensure!(
        state.installed.is_some()
            && boundary > 0
            && boundary < plan.count()
            && (0..plan.count()).all(|i| !plan.adding(i)),
        "卸载步骤或本机安装记录异常"
    );
    let detached = execute_range(store, state, None, plan, Phase::Detach(boundary))?;
    // On sharing violations only undo cleanup. Restoring COM/TIP here would
    // cause the same modules to load into Explorer on next sign-in.
    let cleanup = execute_range(store, state, None, plan, Phase::Cleanup(boundary));
    match cleanup {
        Ok(n) => Ok(detached + n),
        Err(e) if state.pending.is_some() => Err(e.context(
            "已完成停用步骤。清理尚未恢复，请保留安装记录，重新打开本工具恢复中断。"
        )),
        Err(e) => Err(e.context(
            "已完成停用步骤，卸载尚未完成。请保存工作并重启 Windows，重新打开 0.2.1，选择「安装与维护」→「卸载」。若要恢复使用，请选「修复缺失项目」。"
        )),
    }
}

fn execute_range(
    store: &Store,
    state: &mut State,
    target: Option<Version>,
    plan: &mut impl Resources,
    phase: Phase,
) -> Result<usize> {
    ensure!(state.pending.is_none(), "请先恢复上次中断的事务");
    ensure!(
        state.installed.is_none() || target.is_none() || state.installed == target,
        "不允许直接覆盖其他版本"
    );
    let range = match phase {
        Phase::Detach(end) => 0..end,
        Phase::Cleanup(start) => start..plan.count(),
        Phase::Complete => 0..plan.count(),
    };
    let repair = state.installed == target;
    state.pending = Some(Journal {
        target,
        layout: plan.layout(),
        started: vec![],
    });
    let outcome = (|| -> Result<usize> {
        store.save(state)?;
        for i in range.clone() {
            crate::ui::progress(10 + 80 * i / plan.count());
            let on = plan.adding(i);
            let present = plan.present(i).with_context(|| plan.describe(i))?;
            if present == on {
                if !on || repair {
                    continue;
                }
                bail!("发现未登记的同名项目，停止覆盖 {}", plan.describe(i))
            }
            state.pending.as_mut().unwrap().started.push(i);
            // Persist intent before each change. Both absent and already restored
            // states are valid when replaying after a process crash.
            store.save(state)?;
            set(plan, i, on).with_context(|| plan.describe(i))?;
        }
        if matches!(phase, Phase::Detach(_)) {
            for i in range {
                ensure!(!plan.present(i)?, "停用未生效 {}", plan.describe(i));
            }
        } else {
            crate::ui::progress(92);
            plan.verify()?;
        }
        let count = state.pending.as_ref().unwrap().started.len();
        let committed = State {
            owner: state.owner.clone(),
            installed: if matches!(phase, Phase::Detach(_)) {
                state.installed
            } else {
                target
            },
            pending: None,
        };
        store.save(&committed)?;
        *state = committed;
        Ok(count)
    })();
    if let Err(err) = outcome {
        if let Err(rollback) = recover(store, state, plan) {
            bail!("{err:#}\n{rollback:#}")
        }
        let msg = if matches!(phase, Phase::Cleanup(_)) {
            "本轮清理已撤回。"
        } else {
            "操作中止，本次更改已撤回。"
        };
        return Err(err.context(msg));
    }
    outcome
}

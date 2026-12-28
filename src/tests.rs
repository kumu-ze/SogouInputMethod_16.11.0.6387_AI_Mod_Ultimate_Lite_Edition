use super::*;
use crate::{
    package::{Asset, digest},
    plan::*,
    transaction::*,
};
use std::{
    fs,
    path::{Path, PathBuf},
};
use tempfile::TempDir;

struct Sim {
    root: PathBuf,
    count: usize,
    on: bool,
    fail: Option<usize>,
    crash: Option<usize>,
    stuck: Option<usize>,
    fail_verify: bool,
}
impl Sim {
    fn new(dir: &TempDir) -> Self {
        Self {
            root: dir.path().into(),
            count: 9,
            on: true,
            fail: None,
            crash: None,
            stuck: None,
            fail_verify: false,
        }
    }
    fn entry(&self, i: usize) -> (PathBuf, Asset) {
        let slot = if self.on { i } else { self.count - 1 - i };
        let path = format!("owned/{slot}.dat");
        let data = path.as_bytes().to_vec();
        (
            self.root.join(&path),
            Asset {
                path,
                hash: digest(&data),
                bytes: data.into(),
            },
        )
    }
    fn all(&self, want: bool) {
        for i in 0..self.count {
            assert_eq!(self.present(i).unwrap(), want)
        }
    }
}
impl Resources for Sim {
    fn count(&self) -> usize {
        self.count
    }
    fn describe(&self, i: usize) -> String {
        self.entry(i).1.path
    }
    fn adding(&self, _: usize) -> bool {
        self.on
    }
    fn present(&self, i: usize) -> Result<bool> {
        let (p, a) = self.entry(i);
        file_present(&p, &a)
    }
    fn change(&mut self, i: usize, on: bool) -> Result<()> {
        if self.fail == Some(i) && on == self.on {
            anyhow::bail!("locked")
        }
        if self.stuck == Some(i) && on != self.on {
            anyhow::bail!("busy during rollback")
        }
        let (p, a) = self.entry(i);
        file_change(&p, &a, on)?;
        if self.crash == Some(i) {
            panic!("interrupt after write")
        }
        Ok(())
    }
    fn verify(&self) -> Result<()> {
        ensure!(!self.fail_verify, "final check failed");
        self.all(self.on);
        Ok(())
    }
}
fn fixture() -> (TempDir, Store, State, Sim) {
    let dir = TempDir::new().unwrap();
    let store = Store(dir.path().join("store"));
    let s = State::new("test".into());
    let sim = Sim::new(&dir);
    (dir, store, s, sim)
}
#[test]
fn different_version_requires_uninstall() {
    let (_d, store, mut state, mut sim) = fixture();
    execute(&store, &mut state, Some(V11), &mut sim).unwrap();
    assert!(execute(&store, &mut state, Some(V16), &mut sim).is_err());
    sim.all(true);
    assert_eq!(store.read("test").unwrap().installed, Some(V11));
}
#[test]
fn every_install_boundary_rolls_back() {
    let (_d, store, mut s, mut sim) = fixture();
    for i in 0..sim.count {
        sim.fail = Some(i);
        assert!(execute(&store, &mut s, Some(V16), &mut sim).is_err());
        sim.all(false);
        assert_eq!(store.read("test").unwrap(), State::new("test".into()));
    }
}
#[test]
fn failed_final_check_and_rollback_retry() {
    let (_d, store, mut s, mut sim) = fixture();
    sim.fail_verify = true;
    sim.stuck = Some(2);
    assert!(execute(&store, &mut s, Some(V16), &mut sim).is_err());
    let mut state = store.read("test").unwrap();
    assert_eq!(state.pending.as_ref().unwrap().started, vec![0, 1, 2]);
    sim.stuck = None;
    recover(&store, &mut state, &mut sim).unwrap();
    sim.all(false);
}
#[test]
fn interrupted_process_recovers_from_disk() {
    let (_d, store, mut s, mut sim) = fixture();
    sim.crash = Some(4);
    let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        execute(&store, &mut s, Some(V11), &mut sim)
    }));
    assert!(result.is_err());
    sim.crash = None;
    let mut reloaded = store.read("test").unwrap();
    assert!(store.read("other-account").is_err());
    recover(&store, &mut reloaded, &mut sim).unwrap();
    sim.all(false);
}
#[test]
fn repair_and_failed_uninstall_preserve_owned_and_unknown_files() {
    let (d, store, mut s, mut sim) = fixture();
    let user = d.path().join("custom.scel");
    fs::write(&user, b"mine").unwrap();
    execute(&store, &mut s, Some(V11), &mut sim).unwrap();
    fs::remove_file(sim.entry(3).0).unwrap();
    assert_eq!(execute(&store, &mut s, Some(V11), &mut sim).unwrap(), 1);
    sim.on = false;
    for i in 0..sim.count {
        sim.fail = Some(i);
        assert!(execute(&store, &mut s, None, &mut sim).is_err());
        sim.all(true);
        assert_eq!(store.read("test").unwrap().installed, Some(V11));
    }
    sim.fail = None;
    execute(&store, &mut s, None, &mut sim).unwrap();
    sim.all(false);
    assert_eq!(fs::read(user).unwrap(), b"mine");
}

#[test]
fn staged_uninstall_preserves_only_completed_phase_after_failure() {
    let boundary = 3;
    for fail in 0..9 {
        let (d, store, mut s, mut sim) = fixture();
        let skin = d.path().join("mine.ssf");
        fs::write(&skin, b"personal").unwrap();
        execute(&store, &mut s, Some(V16), &mut sim).unwrap();
        sim.on = false;
        sim.fail = Some(fail);
        assert!(uninstall(&store, &mut s, &mut sim, boundary).is_err());
        s = store.read("test").unwrap();
        assert_eq!(s.installed, Some(V16));
        assert!(s.pending.is_none());
        for i in 0..sim.count() {
            assert_eq!(sim.present(i).unwrap(), fail < boundary || i >= boundary);
        }
        sim.fail = None;
        uninstall(&store, &mut s, &mut sim, boundary).unwrap();
        sim.all(false);
        assert_eq!(store.read("test").unwrap().installed, None);
        assert_eq!(fs::read(&skin).unwrap(), b"personal");
    }
}

#[test]
fn interrupted_uninstall_recovers_with_original_indices() {
    for stop in [1, 5] {
        let (_d, store, mut s, mut sim) = fixture();
        execute(&store, &mut s, Some(V11), &mut sim).unwrap();
        sim.on = false;
        sim.crash = Some(stop);
        let interrupted = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            uninstall(&store, &mut s, &mut sim, 3)
        }));
        assert!(interrupted.is_err());
        let mut saved = store.read("test").unwrap();
        let journal = saved.pending.as_ref().unwrap();
        assert_eq!(journal.layout, sim.layout());
        assert_eq!(journal.target, None);
        sim.crash = None;
        recover(&store, &mut saved, &mut sim).unwrap();
        for i in 0..sim.count() {
            assert_eq!(sim.present(i).unwrap(), stop < 3 || i >= 3);
        }
        sim.on = true;
        execute(&store, &mut saved, Some(V11), &mut sim).unwrap();
        sim.all(true);
    }
}

#[test]
fn windows_file_lock_allows_retry_after_release() {
    use std::os::windows::fs::OpenOptionsExt;
    let (_d, store, mut s, mut sim) = fixture();
    execute(&store, &mut s, Some(V16), &mut sim).unwrap();
    sim.on = false;
    let file = fs::OpenOptions::new()
        .read(true)
        .share_mode(1)
        .open(sim.entry(6).0)
        .unwrap();
    let err = uninstall(&store, &mut s, &mut sim, 3).unwrap_err();
    assert!(format!("{err:#}").contains("重启 Windows"));
    assert_eq!(store.read("test").unwrap().installed, Some(V16));
    for i in 0..sim.count() {
        assert_eq!(sim.present(i).unwrap(), i >= 3);
    }
    drop(file);
    uninstall(&store, &mut s, &mut sim, 3).unwrap();
    sim.all(false);
}
#[test]
fn modified_file_never_removed() {
    let (_d, store, mut s, mut sim) = fixture();
    execute(&store, &mut s, Some(V11), &mut sim).unwrap();
    let f = sim.entry(1).0;
    fs::write(&f, b"not ours").unwrap();
    sim.on = false;
    assert!(execute(&store, &mut s, None, &mut sim).is_err());
    assert_eq!(fs::read(&f).unwrap(), b"not ours");
    assert!(sim.present(0).unwrap());
}
#[test]
fn rejects_invalid_journal_and_concurrent_operation() {
    let (_d, store, mut s, mut sim) = fixture();
    let _guard = store.lock().unwrap();
    assert!(store.lock().is_err());
    s.pending = Some(Journal {
        target: Some(V16),
        started: vec![1, 0],
        layout: sim.layout(),
    });
    assert!(recover(&store, &mut s, &mut sim).is_err());
    fs::write(store.0.join("state-v1.json"), b"truncated").unwrap();
    assert!(store.read("test").is_err());
}
#[test]
fn fresh_install_does_not_claim_matching_unowned_files() {
    let (_d, store, mut s, mut sim) = fixture();
    sim.change(3, true).unwrap();
    assert!(execute(&store, &mut s, Some(V11), &mut sim).is_err());
    assert!(sim.present(3).unwrap());
    assert!(!sim.present(0).unwrap());
}
#[test]
#[cfg_attr(not(feature = "bundled"), ignore = "requires offline payloads")]
fn both_real_images_are_ordered_and_roundtrip_in_temp() {
    for (v, n) in [(V11, 82), (V16, 122)] {
        let root = TempDir::new().unwrap();
        let paths = Paths {
            app: root.path().join("app"),
            system: root.path().join("win"),
            state: root.path().join("state"),
        };
        let assets = v.load().unwrap();
        assert_eq!(assets.len(), n);
        let exe_count = assets.iter().filter(|a| a.path.ends_with(".exe")).count();
        let plan = actions(&paths, v, assets);
        let mut stage = 0;
        let mut blocks = 0;
        let mut servers = 0;
        let mut ime_count = 0;
        for item in &plan {
            match item {
                Action::Block(_) => {
                    assert_eq!(stage, 0);
                    blocks += 1;
                }
                Action::File(p, a) => {
                    assert!(stage <= 1);
                    stage = 1;
                    assert!(p.starts_with(root.path()));
                    assert!(!a.path.ends_with(".ps1"));
                    if p.starts_with(&paths.system)
                        && p.extension() == Some(std::ffi::OsStr::new("ime"))
                    {
                        ime_count += 1
                    }
                    file_change(p, a, true).unwrap();
                    assert!(file_present(p, a).unwrap());
                }
                Action::Register(r) => {
                    assert!(stage == 1 || stage == 2);
                    stage = 2;
                    if r.path.ends_with("InProcServer32")
                        && r.field.as_ref().is_some_and(|v| v.0.is_empty())
                    {
                        servers += 1;
                    }
                }
                Action::Activate => {
                    assert_eq!(stage, 2);
                    stage = 3;
                }
            }
        }
        assert_eq!(
            (stage, blocks, servers, ime_count),
            (3, exe_count * 2, 2, 4)
        );
        let skin = paths.app.join(Path::new("mine.ssf"));
        fs::write(&skin, b"skin").unwrap();
        for item in plan.iter().rev() {
            if let Action::File(p, a) = item {
                file_change(p, a, false).unwrap();
                assert!(!p.exists());
            }
        }
        assert_eq!(fs::read(skin).unwrap(), b"skin");
    }
}

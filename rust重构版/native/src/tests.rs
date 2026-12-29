//! Test files stay in unique temporary directories. The registry backend is always simulated.
use super::*;
use crate::registry::{Backend, Data};
use files::{Pair, plain};
use std::{cell::RefCell, fs, path::Path};
use tempfile::{TempDir, tempdir};

#[derive(Default)]
struct FakeRegistry {
    value: RefCell<Option<Data>>,
    drop_writes: bool,
}
impl Backend for FakeRegistry {
    fn read(&self, _: &str, _: &str) -> Result<Option<Data>> {
        Ok(self.value.borrow().clone())
    }
    fn write(&self, _: &str, _: &str, data: Option<&Data>) -> Result<()> {
        if !self.drop_writes {
            *self.value.borrow_mut() = data.cloned();
        }
        Ok(())
    }
}
fn header(dir: &Path) -> Header {
    Header {
        id: files::id().unwrap(),
        target: dir.join("中文程序目录").join("SogouInput"),
        sid: "S-1-5-99".into(),
        version: "16.11.0.6387".into(),
    }
}
fn start() -> Result<(TempDir, Journal)> {
    let dir = tempdir()?;
    let tx = Journal::begin(dir.path(), header(dir.path()))?;
    Ok((dir, tx))
}
fn pair(dir: &Path) -> Result<Pair> {
    let p = Pair {
        src: dir.join("新 文件"),
        dst: dir.join("旧 文件"),
    };
    fs::write(&p.src, "新")?;
    fs::write(&p.dst, "旧")?;
    Ok(p)
}

#[test]
fn reject_relative_stream_device_and_alias_paths() {
    for bad in [
        r"C:\a\..\b",
        r"\a",
        r"C:\a:ads",
        r"C:\con.txt",
        r"C:\foo.\bar",
        r"C:\abc\COM1",
        r"C:\x\\a",
        r"\\server\share\a",
        r"C:/Program Files/a",
    ] {
        assert!(plain(Path::new(bad)).is_err(), "{bad}");
    }
}
#[test]
fn changed_source_or_target_before_apply() -> Result<()> {
    for edited_source in [true, false] {
        let (dir, mut tx) = start()?;
        let p = pair(dir.path())?;
        let plan = files::plan(&tx.folder, vec![p.clone()])?;
        fs::write(if edited_source { &p.src } else { &p.dst }, "第三方修改")?;
        assert!(files::install(&mut tx, &plan).is_err());
        assert!(tx.records()?.is_empty());
        assert_eq!(
            fs::read_to_string(&p.dst)?,
            if edited_source {
                "旧"
            } else {
                "第三方修改"
            }
        );
    }
    Ok(())
}
#[test]
fn damaged_backup_does_not_replace_an_installed_file() -> Result<()> {
    let (dir, mut tx) = start()?;
    let p = pair(dir.path())?;
    let plan = files::plan(&tx.folder, vec![p.clone()])?;
    files::install(&mut tx, &plan)?;
    fs::write(tx.folder.join(plan[0].save.as_ref().unwrap()), "invalid")?;
    assert!(tx.undo(1, &FakeRegistry::default()).is_err());
    assert_eq!(fs::read_to_string(p.dst)?, "新");
    assert_eq!(tx.records()?, [1]);
    assert!(tx.finish(false).is_err());
    Ok(())
}
#[test]
fn previous_r4_file_journal_recovers_without_source_tree() -> Result<()> {
    let dir = tempdir()?;
    let info = header(dir.path());
    let batch = dir.path().join(&info.id);
    fs::create_dir(&batch)?;
    let dst = dir.path().join("旧版测试");
    fs::write(&dst, "new")?;
    let save = "abbccddeeff00112abbccddeeff00112.bak";
    fs::write(batch.join(save), "old")?;
    // Same schema emitted by the PowerShell R4 safety branch, including missing Src.
    fs::write(dir.path().join("active.json"), serde_json::to_vec(&info)?)?;
    fs::write(
        batch.join("000001.json"),
        serde_json::to_vec(&json!({
            "Kind":"File","Before":files::fingerprint(b"old"),"After":files::fingerprint(b"new"),
            "Save":save,"Dst":dst
        }))?,
    )?;
    let tx = Journal::open(dir.path(), info, 0)?;
    tx.undo(1, &FakeRegistry::default())?;
    tx.finish(false)?;
    assert_eq!(fs::read_to_string(dst)?, "old");
    assert!(batch.join("000001.json.reverted").exists() && batch.join("reverted.json").exists());
    Ok(())
}
#[test]
fn stale_header_and_missing_record_block_recovery() -> Result<()> {
    let (dir, mut tx) = start()?;
    tx.record(&json!({"Kind":"Key"}))?;
    tx.record(&json!({"Kind":"Key"}))?;
    let mut prior: Header = serde_json::from_slice(&fs::read(dir.path().join("active.json"))?)?;
    prior.sid = "S-1-5-777".into();
    assert!(Journal::open(dir.path(), prior, 0).is_err());
    fs::remove_file(tx.folder.join("000001.json"))?;
    assert!(tx.records().is_err());
    assert!(tx.finish(true).is_err());
    Ok(())
}
#[test]
fn changed_host_record_cannot_be_acknowledged() -> Result<()> {
    let (_dir, mut tx) = start()?;
    tx.record(&json!({"Kind":"Migration","Backup":"fixture"}))?;
    let reply = tx.undo(1, &FakeRegistry::default())?;
    fs::write(tx.folder.join("000001.json"), "{}")?;
    assert!(tx.ack(1, reply["Token"].as_str().unwrap()).is_err());
    assert_eq!(tx.records()?, [1]);
    Ok(())
}
#[test]
fn typed_values_roundtrip_and_restore_new_or_existing() -> Result<()> {
    for v in [
        Data::DWord(-1),
        Data::String("".into()),
        Data::ExpandString(r"%SystemRoot%\中文".into()),
    ] {
        assert_eq!(registry::check(&v)?, v);
        for old in [None, Some(Data::String("previous".into()))] {
            let (_dir, mut tx) = start()?;
            let reg = FakeRegistry {
                value: RefCell::new(old.clone()),
                ..Default::default()
            };
            registry::set(&reg, &mut tx, "Fake".into(), String::new(), v.clone())?;
            assert_eq!(reg.value.borrow().as_ref(), Some(&v));
            tx.undo(1, &reg)?;
            assert_eq!(*reg.value.borrow(), old);
            tx.finish(false)?;
        }
    }
    Ok(())
}
#[test]
fn registry_readback_failure_replays_as_noop() -> Result<()> {
    let (_dir, mut tx) = start()?;
    let reg = FakeRegistry {
        drop_writes: true,
        ..Default::default()
    };
    assert!(registry::set(&reg, &mut tx, "Fake".into(), "Name".into(), Data::DWord(42)).is_err());
    assert_eq!(tx.records()?, [1]);
    tx.undo(1, &reg)?;
    assert!(reg.value.borrow().is_none());
    Ok(())
}
#[test]
fn registry_foreign_edit_survives_rollback() -> Result<()> {
    let (_dir, mut tx) = start()?;
    let reg = FakeRegistry::default();
    registry::set(&reg, &mut tx, "Fake".into(), "Name".into(), Data::DWord(42))?;
    *reg.value.borrow_mut() = Some(Data::DWord(99));
    assert!(tx.undo(1, &reg).is_err());
    assert_eq!(*reg.value.borrow(), Some(Data::DWord(99)));
    Ok(())
}
#[test]
fn unexpected_input_has_no_effect() {
    for input in [
        b"".as_slice(),
        br#"{"Action":{"Op":"Other"}}"#,
        br#"{"Action":{"Op":"Version"},"Root":"","Count":0,"Extra":3}"#,
    ] {
        assert!(dispatch(input).get("Error").is_some());
    }
}

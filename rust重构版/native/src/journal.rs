//! Preserve R4's active.json, NNNNNN.json, .bak and .reverted layout.
//! Only the transaction coordinator decides when it is safe to retire active.json.
use crate::{files, registry};
use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::{
    collections::BTreeMap,
    fs,
    path::{Path, PathBuf},
};

#[derive(Clone, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "PascalCase", deny_unknown_fields)]
pub struct Header {
    pub id: String,
    pub target: PathBuf,
    pub version: String,
    pub sid: String,
}
impl Header {
    fn validate(&self) -> Result<()> {
        ensure!(
            files::is_id(&self.id)
                && matches!(self.version.as_str(), "11.0.0.4909" | "16.11.0.6387")
                && self.sid.starts_with("S-1-"),
            "安装记录格式异常"
        );
        files::plain(&self.target)?;
        ensure!(
            self.target
                .file_name()
                .and_then(|s| s.to_str())
                .is_some_and(|s| s.eq_ignore_ascii_case("SogouInput")),
            "请使用 SogouInput 专用目录。"
        );
        Ok(())
    }
}

#[derive(Debug)]
pub struct Journal {
    pub folder: PathBuf,
    active: PathBuf,
    info: Header,
    pub count: u32,
}

impl Journal {
    pub fn begin(root: &Path, info: Header) -> Result<Self> {
        files::plain(root)?;
        info.validate()?;
        fs::create_dir_all(root)?;
        let folder = root.join(&info.id);
        let active = root.join("active.json");
        files::plain(&active)?;
        ensure!(!active.try_exists()?, "发现未完成的安装，请先恢复中断。");
        fs::create_dir(&folder)?;
        files::save_new(&active, &serde_json::to_vec(&info)?)?;
        Ok(Self {
            folder,
            active,
            info,
            count: 0,
        })
    }
    pub fn open(root: &Path, info: Header, count: u32) -> Result<Self> {
        info.validate()?;
        let tx = Self {
            folder: root.join(&info.id),
            active: root.join("active.json"),
            info,
            count,
        };
        tx.check()?;
        Ok(tx)
    }
    fn check(&self) -> Result<()> {
        files::plain(&self.active)?;
        files::plain(&self.folder)?;
        ensure!(self.folder.is_dir(), "恢复目录缺失，请保留现场");
        let header: Header = serde_json::from_slice(&fs::read(&self.active)?)?;
        ensure!(self.info == header, "事务或安装账户已变化");
        Ok(())
    }
    fn path(&self, seq: u32) -> Result<PathBuf> {
        ensure!((1..=999999).contains(&seq), "无效的记录编号");
        Ok(self.folder.join(format!("{seq:06}.json")))
    }
    pub fn record(&mut self, value: &impl Serialize) -> Result<()> {
        self.check()?;
        let next = self.count.checked_add(1).context("记录编号越界")?;
        files::save_new(&self.path(next)?, &serde_json::to_vec(value)?)?;
        self.count = next;
        Ok(())
    }
    // Validate the entire sequence (including already undone records) before replay.
    pub fn records(&self) -> Result<Vec<u32>> {
        self.check()?;
        let mut records = BTreeMap::new();
        for f in fs::read_dir(&self.folder)? {
            let f = f?;
            let name = f.file_name();
            let name = name.to_string_lossy();
            let undone = name.ends_with(".reverted");
            let Some(num) = name.trim_end_matches(".reverted").strip_suffix(".json") else {
                continue;
            };
            ensure!(
                num.len() == 6 && num.bytes().all(|b| b.is_ascii_digit()),
                "恢复记录编号无效"
            );
            let n = num.parse::<u32>()?;
            ensure!(records.insert(n, undone).is_none(), "重复的恢复记录");
            files::plain(&f.path())?;
        }
        ensure!(
            records.keys().copied().eq(1..=records.len() as u32),
            "恢复记录不连续，已保留现场"
        );
        Ok(records
            .into_iter()
            .rev()
            .filter_map(|(n, retired)| (!retired).then_some(n))
            .collect())
    }
    pub fn undo(&self, seq: u32, reg: &impl registry::Backend) -> Result<Value> {
        self.check()?;
        let path = self.path(seq)?;
        files::plain(&path)?;
        let data = fs::read(&path)?;
        let row: Value = serde_json::from_slice(&data)?;
        let token = files::fingerprint(&data);
        match row.get("Kind").and_then(Value::as_str) {
            Some("File") => files::undo(&self.folder, &serde_json::from_value(row)?)?,
            Some("Value") => registry::undo(reg, serde_json::from_value(row)?)?,
            // The R4 host owns firewall rules, empty keys, flags and migration metadata.
            Some("Key" | "Rules" | "Migration" | "ReadOnly") => {
                return Ok(json!({"Host":row,"Token":token}));
            }
            _ => anyhow::bail!("不认识的恢复记录。"),
        }
        self.ack(seq, &token)?;
        Ok(Value::Null)
    }
    pub fn ack(&self, seq: u32, token: &str) -> Result<()> {
        self.check()?;
        let file = self.path(seq)?;
        ensure!(
            !token.is_empty() && files::digest(&file)? == token,
            "恢复记录已变化，已停止"
        );
        files::publish_new(&file, &file.with_extension("json.reverted"))
    }
    pub fn finish(&self, commit: bool) -> Result<()> {
        let remaining = self.records()?;
        if commit {
            ensure!(
                remaining.len() == self.count as usize,
                "提交时日志条数不匹配"
            );
        } else {
            ensure!(remaining.is_empty(), "仍有未恢复的更改，保留现场");
        }
        let name = if commit {
            "committed.json"
        } else {
            "reverted.json"
        };
        files::publish_new(&self.active, &self.folder.join(name))
    }
}

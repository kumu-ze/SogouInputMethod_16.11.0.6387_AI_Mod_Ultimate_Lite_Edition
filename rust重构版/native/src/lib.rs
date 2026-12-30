//! Native file and registry transactions for the R4 Windows installer.
#![deny(unsafe_op_in_unsafe_fn)]
#[cfg(not(all(windows, target_arch = "x86_64")))]
compile_error!("R4 requires x64 Windows");

mod files;
mod journal;
mod registry;
mod removal;
#[cfg(test)]
mod tests;

use anyhow::{Context, Result, ensure};
use journal::{Header, Journal};
use serde::Deserialize;
use serde_json::{Value, json};
use std::path::PathBuf;

#[derive(Deserialize)]
#[serde(tag = "Op", rename_all_fields = "PascalCase", deny_unknown_fields)]
enum Action {
    Version,
    PlanRemoval {
        target: removal::Target,
        registered: bool,
    },
    Detach {
        target: removal::Target,
        digest: String,
    },
    RemoveFiles {
        target: removal::Target,
        digest: String,
        token: Option<String>,
    },
    Begin,
    Record {
        data: Value,
    },
    Plan {
        items: Vec<files::Pair>,
    },
    Install {
        items: Vec<files::Change>,
    },
    Verify {
        items: Vec<files::Pair>,
    },
    SetValue {
        path: String,
        name: String,
        data: registry::Data,
    },
    CheckValue {
        path: String,
        data: registry::Data,
    },
    Records,
    Undo {
        seq: u32,
    },
    Acknowledge {
        seq: u32,
        token: String,
    },
    Finish {
        commit: bool,
    },
}

#[derive(Deserialize)]
#[serde(rename_all = "PascalCase", deny_unknown_fields)]
struct Request {
    action: Action,
    root: PathBuf,
    info: Option<Header>,
    count: u32,
}

fn run(req: Request, tx: &mut Option<Journal>) -> Result<Value> {
    let Request {
        root,
        info,
        count,
        action,
    } = req;
    match action {
        Action::Version => return Ok(json!(env!("CARGO_PKG_VERSION"))),
        Action::PlanRemoval { target, registered } => {
            let work = target.inspect()?;
            if registered {
                work.check_registered()?;
            }
            return Ok(serde_json::to_value(work.plan()?)?);
        }
        Action::Detach { target, digest } => {
            target.inspect()?.detach(&digest)?;
            return Ok(Value::Null);
        }
        Action::RemoveFiles {
            target,
            digest,
            token,
        } => {
            let outcome = target.inspect()?.remove(&digest, token.as_deref())?;
            return Ok(serde_json::to_value(outcome)?);
        }
        Action::Verify { items } => {
            files::verify(&items)?;
            return Ok(Value::Null);
        }
        Action::CheckValue { path, data } => {
            let (_, _, view) = registry::route(&path)?;
            return Ok(json!({"View":view,"Data":registry::check(&data)?}));
        }
        Action::Begin => {
            *tx = Some(Journal::begin(&root, info.context("缺少安装信息")?)?);
            return Ok(Value::Null);
        }
        _ => (),
    }
    let journal = tx.insert(Journal::open(&root, info.context("缺少安装信息")?, count)?);
    match action {
        Action::Plan { items } => {
            return Ok(serde_json::to_value(files::plan(&journal.folder, items)?)?);
        }
        Action::Record { data } => {
            ensure!(
                matches!(
                    data.get("Kind").and_then(Value::as_str),
                    Some("File" | "ReadOnly" | "Key" | "Rules" | "Migration")
                ),
                "未知操作类型"
            );
            journal.record(&data)?
        }
        Action::Install { items } => files::install(journal, &items)?,
        Action::SetValue { path, name, data } => {
            registry::set(&registry::Windows, journal, path, name, data)?
        }
        Action::Records => return Ok(json!(journal.records()?)),
        Action::Undo { seq } => return journal.undo(seq, &registry::Windows),
        Action::Acknowledge { seq, token } => journal.ack(seq, &token)?,
        Action::Finish { commit } => journal.finish(commit)?,
        _ => unreachable!(),
    }
    Ok(Value::Null)
}

pub fn dispatch(bytes: &[u8]) -> Value {
    let mut tx = None;
    let result = serde_json::from_slice(bytes)
        .context("无效的 R4 请求")
        .and_then(|r| run(r, &mut tx));
    // Report the durable sequence also on errors, e.g. a sharing violation during ReplaceFile.
    let count = tx.map(|t| t.count);
    match result {
        Ok(value) => json!({"Result":value,"Count":count}),
        Err(e) => json!({"Error":format!("{e:#}"),"Count":count}),
    }
}

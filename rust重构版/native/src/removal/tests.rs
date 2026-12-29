//! 真实文件锁与真实 Rust 删除调用。所有路径来自独立临时目录，绝不接触系统 IME。
use super::*;
use anyhow::bail;
use std::path::Path;
use tempfile::TempDir;

struct Fixture {
    _base: TempDir,
    dir: PathBuf,
    windows: PathBuf,
    catalog: Catalog,
    record: Record,
}

impl Fixture {
    fn new(version: &str) -> Result<Self> {
        let base = tempfile::tempdir()?;
        let dir = base.path().join("SogouInput");
        let windows = base.path().join("Windows");
        fs::create_dir_all(dir.join(version))?;
        fs::create_dir_all(windows.join("System32"))?;
        let mut catalog = catalog(version)?;
        let mut items = Vec::new();
        for name in [
            "apply_reg.ps1",
            &format!(r"{version}\SGTool.exe"),
            &format!(r"{version}\Resource.dll"),
            &format!(r"{version}\SGDownload.exe"),
        ] {
            let bytes = if name.ends_with("SGDownload.exe") {
                &[][..]
            } else {
                name.as_bytes()
            };
            let hash = files::fingerprint(bytes);
            *catalog.program.get_mut(name).unwrap() = hash.clone();
            fs::write(dir.join(name), bytes)?;
            items.push(Entry {
                name: name.into(),
                hash,
            });
        }
        items.push(Entry {
            name: "uninstall.ps1".into(),
            hash: catalog.legacy[0].clone(),
        });
        for name in [r"System32\SogouPY.ime", r"System32\SogouTSF.ime"] {
            fs::write(windows.join(name), name)?;
            *catalog.system.get_mut(name).unwrap() = files::fingerprint(name.as_bytes());
        }
        fs::write(dir.join("user.ssf"), b"keep")?;
        let record = Record {
            location: dir.clone(),
            version: version.into(),
            items,
        };
        let f = Self {
            _base: base,
            dir,
            windows,
            catalog,
            record,
        };
        f.save()?;
        Ok(f)
    }
    fn save(&self) -> Result<()> {
        let mut bytes = vec![0xef, 0xbb, 0xbf];
        serde_json::to_writer(&mut bytes, &self.record)?;
        Ok(fs::write(self.dir.join("SGAI-files.json"), bytes)?)
    }
    fn job(&self) -> Result<Removal> {
        Target {
            version: self.record.version.clone(),
            directory: self.dir.clone(),
        }
        .load(self.windows.clone(), &self.catalog)
    }
}

#[test]
fn real_sharing_violations_then_retry_preserve_user_files() -> Result<()> {
    for version in ["16.11.0.6387", "11.0.0.4909"] {
        let f = Fixture::new(version)?;
        let resource = f.dir.join(version).join("Resource.dll");
        let ime = f.windows.join(r"System32\SogouTSF.ime");
        let modified = f.dir.join(version).join("SGTool.exe");
        fs::write(&modified, b"modified")?;
        let placeholder = f.dir.join(version).join("SGDownload.exe");
        let mut permissions = fs::metadata(&placeholder)?.permissions();
        permissions.set_readonly(true);
        fs::set_permissions(&placeholder, permissions)?;
        let first = f.job()?;
        let lock = |path: &Path| {
            OpenOptions::new()
                .read(true)
                .share_mode(FILE_SHARE_READ)
                .open(path)
        };
        let a = lock(&ime)?;
        let b = lock(&resource)?;
        let out = first.clean(&first.digest, None, || Ok(()))?;
        assert!(!out.complete && first.manifest.exists());
        assert_eq!(out.pending.len(), 2, "{:?}", out.pending);
        assert!(!placeholder.exists());
        assert_eq!(out.kept, vec![modified.clone()]);
        drop(b);
        let retry = f.job()?;
        let token = retry.plan()?.token;
        let out = retry.clean(&retry.digest, Some(&token), || Ok(()))?;
        assert_eq!(out.pending, vec![ime.clone()]);
        assert!(retry.manifest.exists());
        assert!(retry.clean(&retry.digest, Some(&token), || Ok(())).is_err());
        drop(a);
        let token = retry.plan()?.token;
        let done = retry.clean(&retry.digest, Some(&token), || Ok(()))?;
        assert!(done.complete && !retry.manifest.exists() && !ime.exists());
        assert_eq!(fs::read(&modified)?, b"modified");
        assert_eq!(fs::read(f.dir.join("user.ssf"))?, b"keep");
    }
    Ok(())
}

#[test]
fn refuse_unsafe_records_and_changes_after_confirmation() -> Result<()> {
    let mut f = Fixture::new("16.11.0.6387")?;
    let first = f.job()?;
    let plan = first.plan()?;
    for name in [
        r"..\user.ssf",
        r"16.11.0.6387\unknown.dll",
        "apply_reg.ps1",
        r"System32\SogouPY.ime",
        "user.ssf",
    ] {
        f.record.items.push(Entry {
            name: name.into(),
            hash: files::fingerprint(b"keep"),
        });
        f.save()?;
        assert!(f.job().is_err());
        assert!(
            first
                .clean(&first.digest, Some(&plan.token), || Ok(()))
                .is_err()
        );
        f.record.items.pop();
    }
    f.save()?;
    let sys = f.windows.join(r"System32\SogouPY.ime");
    assert!(
        first
            .clean(&first.digest, None, || bail!("registered"))
            .is_err()
    );
    fs::write(&sys, b"other version")?;
    assert!(
        first
            .clean(&first.digest, Some(&plan.token), || Ok(()))
            .is_err()
    );
    assert!(f.dir.join("apply_reg.ps1").exists());
    let out = first.clean(&first.digest, None, || Ok(()))?;
    assert!(out.kept.contains(&sys));
    assert_eq!(fs::read(sys)?, b"other version");
    Ok(())
}

#[test]
fn manifest_only_and_both_previous_builds() -> Result<()> {
    for ver in ["11.0.0.4909", "16.11.0.6387"] {
        let mut f = Fixture::new(ver)?;
        for hash in f.catalog.legacy.clone() {
            f.record.items.last_mut().unwrap().hash = hash;
            f.save()?;
            let work = f.job()?;
            for path in work.files.keys().filter(|p| p.exists()) {
                fs::remove_file(path)?;
            }
            let plan = work.plan()?;
            assert!(plan.preview.ready.is_empty());
            assert!(
                work.clean(&work.digest, Some(&plan.token), || Ok(()))?
                    .complete
            );
            assert!(!work.manifest.exists());
        }
    }
    Ok(())
}

// 可选的发行测试使用四份真实解包文件，不运行载荷内的任何程序。
// SG_R4_FIXTURES 指向只读来源，所有待删路径都从新建的 TempDir 派生。
#[test]
#[ignore = "requires four unpacked R4 packages"]
fn packaged_files_locked_by_windows() -> Result<()> {
    let packages = PathBuf::from(std::env::var("SG_R4_FIXTURES")?);
    for version in ["11.0.0.4909", "16.11.0.6387"] {
        for flavor in ["full", "lite"] {
            let pkg = packages
                .join(format!("{}-{flavor}", &version[..2]))
                .join("pkg");
            let mut f = Fixture::new(version)?;
            f.catalog = catalog(version)?;
            f.record.items.clear();
            for name in ["SGTool.exe", "Resource.dll"] {
                let rel = format!(r"{version}\{name}");
                fs::copy(pkg.join("ProgramFiles").join(&rel), f.dir.join(&rel))?;
                f.record.items.push(Entry {
                    name: rel.clone(),
                    hash: files::digest(&f.dir.join(&rel))?,
                });
            }
            for name in [
                "sg-r4-core.exe",
                "apply_reg.ps1",
                "uninstall.ps1",
                "undo_install.ps1",
            ] {
                fs::copy(pkg.join(name), f.dir.join(name))?;
                f.record.items.push(Entry {
                    name: name.into(),
                    hash: files::digest(&f.dir.join(name))?,
                });
            }
            let mut locks = vec![];
            for name in [r"System32\SogouPY.ime", r"System32\SogouTSF.ime"] {
                let path = f.windows.join(name);
                fs::copy(pkg.join(name), &path)?;
                locks.push(
                    OpenOptions::new()
                        .read(true)
                        .share_mode(FILE_SHARE_READ)
                        .open(path)?,
                );
            }
            let resource = f.dir.join(version).join("Resource.dll");
            locks.push(
                OpenOptions::new()
                    .read(true)
                    .share_mode(FILE_SHARE_READ)
                    .open(resource)?,
            );
            f.save()?;
            let job = f.job()?;
            let result = job.clean(&job.digest, None, || Ok(()))?;
            assert_eq!(result.pending.len(), 3);
            assert!(result.kept.is_empty() && job.manifest.exists());
            drop(locks);
            let retry = f.job()?;
            let token = retry.plan()?.token;
            let done = retry.clean(&retry.digest, Some(&token), || Ok(()))?;
            assert_eq!(done.removed, 3);
            assert!(done.complete && !retry.manifest.exists());
            assert_eq!(fs::read(f.dir.join("user.ssf"))?, b"keep");
            println!("PASS {version} {flavor} locked 2 IMEs + Resource.dll, released and removed");
        }
    }
    Ok(())
}

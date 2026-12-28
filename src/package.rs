use anyhow::{Context, Result, ensure};
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use std::{collections::HashSet, io::Read, sync::Arc};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
pub enum Version {
    V11,
    V16,
}
impl Version {
    pub fn name(self) -> &'static str {
        match self {
            Self::V11 => "11.0.0.4909",
            Self::V16 => "16.11.0.6387",
        }
    }
    pub fn index(self) -> &'static str {
        match self {
            Self::V11 => include_str!("../manifests/11.tsv"),
            Self::V16 => include_str!("../manifests/16.tsv"),
        }
    }
    pub fn load(self) -> Result<Vec<Asset>> {
        #[cfg(feature = "bundled")]
        let bytes: &[u8] = match self {
            Self::V11 => include_bytes!("../build_tmp/11.z"),
            Self::V16 => include_bytes!("../build_tmp/16.z"),
        };
        #[cfg(not(feature = "bundled"))]
        let bytes: &[u8] = &std::fs::read(format!(
            "build_tmp/{}.z",
            self.name().split('.').next().unwrap()
        ))
        .context("开发模式需要先运行 tools/pack.py")?;
        decode(self.index(), bytes)
            .with_context(|| format!("版本 {} 内置文件验证失败", self.name()))
    }
}

#[derive(Clone, Debug)]
pub struct Asset {
    pub path: String,
    pub hash: String,
    pub bytes: Arc<[u8]>,
}
pub fn digest(data: &[u8]) -> String {
    format!("{:x}", Sha256::digest(data))
}

fn decode(index: &str, blob: &[u8]) -> Result<Vec<Asset>> {
    let mut decoder = flate2::bufread::ZlibDecoder::new(blob);
    let mut names = HashSet::new();
    let mut result = vec![];
    for row in index.lines() {
        let cols: Vec<_> = row.split('\t').collect();
        ensure!(cols.len() == 3, "清单格式不正确");
        let (hash, size, path) = (cols[0], cols[1].parse::<usize>()?, cols[2]);
        ensure!(
            size <= 128 * 1024 * 1024 && names.insert(path.to_lowercase()),
            "清单项目异常 {path}"
        );
        ensure!(
            path.split('/').all(|s| !s.is_empty()
                && !s.ends_with(['.', ' '])
                && !s.contains(['\\', ':', '*', '?'])),
            "路径异常 {path}"
        );
        ensure!(
            path.starts_with("ProgramFiles/")
                || ["System32", "SysWOW64"].iter().any(|d| {
                    [
                        "SogouPY.ime",
                        "SogouTSF.ime",
                        "IME/SogouPY/SogouImeBroker.exe",
                        "IME/SogouPY/SogouWin10Setup.exe",
                    ]
                    .iter()
                    .any(|n| path == format!("{d}/{n}"))
                }),
            "超出允许位置 {path}"
        );
        let mut content = vec![0; size];
        decoder.read_exact(&mut content)?;
        ensure!(digest(&content) == hash, "内容校验失败 {path}");
        result.push(Asset {
            path: path.into(),
            hash: hash.into(),
            bytes: content.into(),
        });
    }
    ensure!(
        !result.is_empty() && decoder.read(&mut [0])? == 0 && decoder.get_ref().is_empty(),
        "包内数据长度异常"
    );
    Ok(result)
}
#[test]
fn strict_image() {
    use std::io::Write;
    let mut z = flate2::write::ZlibEncoder::new(Vec::new(), flate2::Compression::fast());
    z.write_all(b"abc").unwrap();
    let mut blob = z.finish().unwrap();
    let index = format!("{}\t3\tProgramFiles/a", digest(b"abc"));
    assert!(decode(&index, &blob).is_ok());
    for bad in [
        "ProgramFiles/../a",
        "System32/other.dll",
        "ProgramFiles/a:ads",
        r"ProgramFiles/x\a",
    ] {
        assert!(decode(&index.replace("ProgramFiles/a", bad), &blob).is_err());
    }
    assert!(decode(&index.replace(&digest(b"abc"), &digest(b"xyz")), &blob).is_err());
    blob.push(1);
    assert!(decode(&index, &blob).is_err());
}

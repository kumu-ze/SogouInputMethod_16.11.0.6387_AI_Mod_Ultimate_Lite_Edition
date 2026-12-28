use std::{env, fs, path::PathBuf, process::Command};
fn main() {
    println!("cargo:rerun-if-changed=setup.manifest");
    let dir = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    fs::copy("setup.manifest", dir.join("setup.manifest")).unwrap();
    fs::write(dir.join("setup.ico"), icon()).unwrap();
    fs::write(
        dir.join("setup.rc"),
        "1 24 \"setup.manifest\"\r\n101 ICON \"setup.ico\"\r\n",
    )
    .unwrap();
    for (cmd, args) in [
        ("rc.exe", &["/nologo", "setup.rc"][..]),
        (
            "cvtres.exe",
            &["/nologo", "/machine:x64", "/out:setup.obj", "setup.res"][..],
        ),
    ] {
        assert!(
            Command::new(cmd)
                .args(args)
                .current_dir(&dir)
                .status()
                .expect("Use x64 VS Developer Shell with Windows SDK")
                .success(),
            "{cmd} failed"
        );
    }
    if cfg!(target_env = "msvc") {
        println!("cargo:rustc-link-arg=/MANIFEST:NO");
    }
    println!("cargo:rustc-link-arg={}", dir.join("setup.obj").display());
}

// 64px alpine night, matching the installer illustration. BGRA bottom-up DIB.
fn icon() -> Vec<u8> {
    let mut ico = vec![0, 0, 1, 0, 1, 0, 64, 64, 0, 0, 1, 0, 32, 0];
    for value in [
        40u32 + 64 * 64 * 4 + 512,
        22,
        40,
        64,
        128,
        0x00200001,
        0,
        16384,
        0,
        0,
        0,
        0,
    ] {
        ico.extend(value.to_le_bytes());
    }
    for y in (0i32..64).rev() {
        for x in 0i32..64 {
            let dx = x - x.clamp(14, 49);
            let dy = y - y.clamp(14, 49);
            let color = if dx * dx + dy * dy > 196 {
                [0, 0, 0, 0]
            } else if y >= 47 - (x - 45).abs() / 3 && y >= 32 + (x - 45).abs() / 3 {
                [107, 57, 38, 255]
            } else if y > 28 + (x - 21).abs() * 2 / 3 {
                [243, 202, 185, 255]
            } else if (x - 43).pow(2) + (y - 21).pow(2) < 112 {
                [201, 237, 255, 255]
            } else {
                [190 + y as u8, 62 + 2 * y as u8, 48 + 2 * y as u8, 255]
            };
            ico.extend(color);
        }
    }
    ico.resize(ico.len() + 512, 0);
    ico
}

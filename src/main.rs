#![cfg_attr(not(test), windows_subsystem = "windows")]
mod package;
mod plan;
mod registry;
#[cfg(test)]
mod tests;
mod transaction;
mod ui;
mod win;
use ui::choose;

use anyhow::{Context, Result, ensure};
use package::Version::*;
use plan::Plan;
use std::ptr::null_mut;
use transaction::{Resources, Store};
use win::{Paths, wide};
use windows::Win32::System::Com::{COINIT_APARTMENTTHREADED, CoInitializeEx, CoUninitialize};
use windows_sys::Win32::UI::{
    Shell::{IsUserAnAdmin, ShellExecuteW},
    WindowsAndMessaging::*,
};

const TITLE: &str = "搜狗拼音  ·  离线安装与维护  0.2.1";
fn message(s: &str, flags: u32) -> i32 {
    unsafe { MessageBoxW(null_mut(), wide(s).as_ptr(), wide(TITLE).as_ptr(), flags) }
}

fn verify_package() -> Result<String> {
    let mut summary = String::new();
    for v in [V11, V16] {
        let assets = v.load()?;
        ui::progress(if v == V11 { 40 } else { 95 });
        let size: usize = assets.iter().map(|a| a.bytes.len()).sum();
        summary.push_str(&format!(
            "{}    {} 个文件    {:.1} MiB\n",
            v.name(),
            assets.len(),
            size as f64 / 1048576.
        ));
    }
    Ok(format!(
        "两版文件均与内置 SHA-256 清单一致。\n\n{summary}\n仅校验安装包内容，未安装或启用输入法。"
    ))
}
fn request_admin() -> Result<()> {
    let exe = std::env::current_exe()?;
    let res = unsafe {
        ShellExecuteW(
            null_mut(),
            wide("runas").as_ptr(),
            wide(exe.to_str().context("安装器路径无效")?).as_ptr(),
            wide(&format!("--manage {}", win::owner()?)).as_ptr(),
            std::ptr::null(),
            SW_SHOWNORMAL,
        )
    };
    ensure!(res as isize > 32, "没有获得管理员权限。已取消操作。");
    Ok(())
}
fn maintain() -> Result<()> {
    ensure!(
        cfg!(feature = "bundled"),
        "开发版未嵌入安装文件，不能改动系统"
    );
    ensure!(
        unsafe { IsUserAnAdmin() } != 0,
        "需要以原安装账户的管理员身份运行"
    );
    let paths = Paths::system()?;
    let store = Store(paths.state.clone());
    let _lock = store.lock()?;
    let mut state = store.read(&win::owner()?)?;
    if let Some(j) = &state.pending {
        let v = j.target.or(state.installed).context("无法确定恢复版本")?;
        if choose(
            "上次操作没有完成",
            "恢复前请保存工作并关闭占用输入法的程序。遇到冲突将保留记录，供下次重试。",
            &[(101, "撤回中断的操作\n按记录逐项恢复")],
        )? == 101
        {
            let mut p = Plan::new(&paths, v, j.target.is_some())?;
            transaction::recover(&store, &mut state, &mut p)?;
            if state.installed.is_none() {
                p.clean_empty(&paths)
            }
            message("已撤回中断的操作，请重启后再试。", MB_ICONINFORMATION);
        }
        return Ok(());
    }
    let (v, target, verb) = if let Some(v) = state.installed {
        match choose(
            &format!("管理搜狗拼音  {}", v.name()),
            "文件被占用时，重启后再选「卸载」继续清理。",
            &[
                (101, "检查安装状态\n核对文件、注册表、输入法和防火墙规则"),
                (102, "修复缺失项目\n发现已修改的文件会停止"),
                (103, "卸载\n先停用输入服务，再清理文件，保留个人资料"),
            ],
        )? {
            101 => {
                let p = Plan::new(&paths, v, true)?;
                p.verify()?;
                message(
                    "安装项目核对通过。请在目标应用内验证中文输入。",
                    MB_ICONINFORMATION,
                );
                return Ok(());
            }
            102 => (v, Some(v), "修复"),
            103 => (v, None, "卸载"),
            _ => return Ok(()),
        }
    } else {
        let v = match choose(
            "选择离线版",
            "仅支持 Windows x64 全新安装。已有搜狗版本时将停止，不会自动卸载或覆盖。",
            &[
                (
                    101,
                    "搜狗拼音 16.11\n16.11.0.6387  ·  彩色 emoji，菜单修改使原厂签名失效",
                ),
                (102, "搜狗拼音 11.0\n11.0.0.4909  ·  较小的旧版引擎"),
            ],
        )? {
            101 => V16,
            102 => V11,
            _ => return Ok(()),
        };
        (v, Some(v), "安装")
    };
    let on = target.is_some();
    let desc = if on {
        "先阻止包内 EXE 联网，再部署程序和系统 IME，登记两种位数的输入服务并为当前账户启用搜狗。不修改默认输入法、hosts 或个人资料。程序路径规则不保证宿主进程完全离线。"
    } else {
        "先停用本账户的搜狗并撤销本机搜狗输入服务注册，再清理本工具登记的文件和规则。若文件被占用，将保留停用状态，请重启后再选「卸载」。保留个人资料。"
    };
    let prompt = format!(
        "确认{verb}搜狗拼音 {}？\n\n{}\n\n{desc}\n\n这是第三方实验版。请在隔离环境使用，保存工作并关闭输入法相关程序。",
        v.name(),
        paths.app.display()
    );
    if message(&prompt, MB_YESNO | MB_ICONWARNING | MB_DEFBUTTON2) != IDYES {
        return Ok(());
    }
    let count = ui::during(
        &format!("正在{verb}搜狗拼音"),
        "核对防火墙、输入法文件和系统设置。发生中断时会尝试撤回当前步骤的改动。",
        || {
            let mut plan = Plan::new(&paths, v, on)?;
            ui::progress(6);
            plan.preflight(&paths, state.installed.is_none())?;
            let outcome = if on {
                transaction::execute(&store, &mut state, target, &mut plan)
            } else {
                let end = plan.detach_boundary()?;
                transaction::uninstall(&store, &mut state, &mut plan, end)
            };
            if state.installed.is_none() && state.pending.is_none() {
                plan.clean_empty(&paths)
            }
            outcome
        },
    )?;
    let next = if on {
        "请重启，再到记事本和 32 位应用中切换并试打。\n请保留此安装器用于检查、修复与卸载。"
    } else {
        "请重启 Windows 后再安装其他版本。"
    };
    message(
        &format!("{verb}完成，变更并核对了 {count} 项。\n{next}"),
        MB_ICONINFORMATION,
    );
    Ok(())
}
fn run() -> Result<()> {
    match std::env::args().nth(1).as_deref() {
        Some("--verify") => {
            verify_package()?;
            return Ok(());
        }
        Some("--manage") => {
            ensure!(
                std::env::args().nth(2).as_deref() == Some(win::owner()?.as_str()),
                "提权后账户发生变化，为保护原账户设置，已取消。"
            );
            return maintain();
        }
        Some(_) => anyhow::bail!("无法识别的选项"),
        None => {}
    }
    loop {
        match choose(
            "搜狗拼音离线版",
            "内含 16.11 和 11.0 两款无组件版。\n安装与维护需要管理员权限，校验安装包无需提权。",
            &[
                (101, "安装与维护\n安装、检查、修复或卸载本工具管理的版本"),
                (102, "校验安装包\n逐个核对两版内置文件，不修改系统"),
            ],
        )? {
            101 => {
                return if unsafe { IsUserAnAdmin() } != 0 {
                    maintain()
                } else {
                    request_admin()
                };
            }
            102 => {
                message(
                    &ui::during(
                        "正在校验安装包",
                        "逐项核对两版文件的大小和 SHA-256。",
                        verify_package,
                    )?,
                    MB_ICONINFORMATION,
                );
            }
            _ => return Ok(()),
        }
    }
}
fn main() {
    let init = unsafe { CoInitializeEx(None, COINIT_APARTMENTTHREADED) };
    let result = init.ok().map_err(anyhow::Error::from).and_then(|_| run());
    if init.is_ok() {
        unsafe { CoUninitialize() }
    }
    if let Err(e) = result {
        if std::env::args().nth(1).as_deref() != Some("--verify") {
            message(&format!("操作未完成\n\n{e:#}"), MB_ICONERROR);
        }
        std::process::exit(1)
    }
}

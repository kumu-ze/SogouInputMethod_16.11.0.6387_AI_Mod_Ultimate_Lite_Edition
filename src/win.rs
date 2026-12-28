use anyhow::{Context, Result, ensure};
use std::{path::PathBuf, ptr::null_mut};
use windows::{
    Win32::{
        Foundation::VARIANT_TRUE,
        NetworkManagement::WindowsFirewall::*,
        System::Com::{CLSCTX_INPROC_SERVER, CoCreateInstance},
    },
    core::BSTR,
};
use windows_sys::Win32::{
    Security::*,
    System::{
        Com::CoTaskMemFree,
        Threading::{GetCurrentProcess, OpenProcessToken},
    },
    UI::Shell::*,
};

pub fn wide(s: &str) -> Vec<u16> {
    s.encode_utf16().chain([0]).collect()
}
fn folder(id: &windows_sys::core::GUID) -> Result<PathBuf> {
    let mut ptr = null_mut();
    unsafe {
        ensure!(
            SHGetKnownFolderPath(id, 0, null_mut(), &mut ptr) >= 0,
            "无法确定系统目录"
        );
        let mut n = 0;
        while *ptr.add(n) != 0 {
            n += 1
        }
        let text = String::from_utf16(std::slice::from_raw_parts(ptr, n));
        CoTaskMemFree(ptr.cast());
        Ok(text?.into())
    }
}
#[derive(Clone)]
pub struct Paths {
    pub app: PathBuf,
    pub system: PathBuf,
    pub state: PathBuf,
}
impl Paths {
    pub fn system() -> Result<Self> {
        ensure!(cfg!(target_arch = "x86_64"), "只支持 x64 Windows");
        let mut info = unsafe { std::mem::zeroed() };
        unsafe { windows_sys::Win32::System::SystemInformation::GetNativeSystemInfo(&mut info) };
        ensure!(
            unsafe { info.Anonymous.Anonymous.wProcessorArchitecture } == 9,
            "只支持原生 x64 Windows"
        );
        Ok(Self {
            app: folder(&FOLDERID_ProgramFilesX86)?.join("SogouInput"),
            system: folder(&FOLDERID_Windows)?,
            state: folder(&FOLDERID_ProgramFilesX64)?.join("SogouLite.Rust"),
        })
    }
}
pub fn owner() -> Result<String> {
    let mut token = [0usize; 128];
    let mut size = 0;
    unsafe {
        let mut handle = null_mut();
        ensure!(
            OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut handle) != 0,
            "无法读取安装账户"
        );
        let ok = GetTokenInformation(
            handle,
            TokenUser,
            token.as_mut_ptr().cast(),
            std::mem::size_of_val(&token) as _,
            &mut size,
        );
        windows_sys::Win32::Foundation::CloseHandle(handle);
        ensure!(ok != 0, "无法确认安装账户");
        let sid = (*token.as_ptr().cast::<TOKEN_USER>()).User.Sid;
        let bytes = std::slice::from_raw_parts(sid.cast::<u8>(), GetLengthSid(sid) as usize);
        Ok(crate::package::digest(bytes))
    }
}
pub struct Firewall(INetFwPolicy2);
impl Firewall {
    pub fn new() -> Result<Self> {
        Ok(Self(unsafe {
            CoCreateInstance(&NetFwPolicy2, None, CLSCTX_INPROC_SERVER)
        }?))
    }
    pub fn check(&self) -> Result<()> {
        unsafe {
            for profile in [
                NET_FW_PROFILE2_DOMAIN,
                NET_FW_PROFILE2_PRIVATE,
                NET_FW_PROFILE2_PUBLIC,
            ] {
                ensure!(
                    self.0.get_FirewallEnabled(profile)?.as_bool(),
                    "请先启用 Windows 防火墙的全部配置文件"
                );
            }
            ensure!(
                self.0.LocalPolicyModifyState()? == NET_FW_MODIFY_STATE_OK,
                "本机策略不允许应用防火墙规则"
            );
        }
        Ok(())
    }
}
const GROUP: &str = "SogouLite.Rust.v1";
#[derive(Clone, Debug)]
pub struct Rule {
    pub id: String,
    pub path: String,
    pub inbound: bool,
}
impl Rule {
    fn direction(&self) -> NET_FW_RULE_DIRECTION {
        if self.inbound {
            NET_FW_RULE_DIR_IN
        } else {
            NET_FW_RULE_DIR_OUT
        }
    }
    pub fn present(&self, fw: &Firewall) -> Result<bool> {
        unsafe {
            let rule = match fw.0.Rules()?.Item(&BSTR::from(&self.id)) {
                Ok(r) => r,
                Err(e) if e.code().0 as u32 == 0x80070002 => return Ok(false),
                Err(e) => return Err(e.into()),
            };
            ensure!(
                rule.ApplicationName()?
                    .to_string()
                    .eq_ignore_ascii_case(&self.path)
                    && rule.Grouping()?.to_string() == GROUP
                    && rule.Direction()? == self.direction()
                    && rule.Action()? == NET_FW_ACTION_BLOCK
                    && rule.Enabled()?.as_bool()
                    && rule.Profiles()? == NET_FW_PROFILE2_ALL.0
                    && rule.Protocol()? == NET_FW_IP_PROTOCOL_ANY.0
                    && rule.LocalAddresses()?.to_string() == "*"
                    && rule.RemoteAddresses()?.to_string() == "*"
                    && rule
                        .InterfaceTypes()?
                        .to_string()
                        .eq_ignore_ascii_case("All"),
                "同名防火墙规则已变化，保留现有规则"
            );
            Ok(true)
        }
    }
    pub fn change(&self, fw: &Firewall, on: bool) -> Result<()> {
        unsafe {
            let rules = fw.0.Rules()?;
            if on {
                fw.check()?;
                let rule: INetFwRule = CoCreateInstance(&NetFwRule, None, CLSCTX_INPROC_SERVER)?;
                rule.SetName(&BSTR::from(&self.id))?;
                rule.SetGrouping(&BSTR::from(GROUP))?;
                rule.SetApplicationName(&BSTR::from(&self.path))?;
                rule.SetDirection(self.direction())?;
                rule.SetProfiles(NET_FW_PROFILE2_ALL.0)?;
                rule.SetAction(NET_FW_ACTION_BLOCK)?;
                rule.SetEnabled(VARIANT_TRUE)?;
                rules.Add(&rule)?;
            } else {
                rules.Remove(&BSTR::from(&self.id))?
            }
        }
        Ok(())
    }
}

// Use the current user's persisted language list, including in a new process.
// Input.dll may report success while the Windows 11 language list is unchanged.
pub struct Profile {
    shell: PathBuf,
}
impl Profile {
    pub fn new() -> Result<Self> {
        let shell =
            folder(&FOLDERID_Windows)?.join(r"System32\WindowsPowerShell\v1.0\powershell.exe");
        ensure!(shell.is_file(), "未找到 Windows PowerShell");
        Ok(Self { shell })
    }
    fn language_list(&self, mode: &str) -> Result<bool> {
        use std::{os::windows::process::CommandExt, process::Command};
        // mode is always a literal. Never run files supplied with the payload.
        let query = r#"
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
Import-Module "$PSHOME\Modules\International\International.psd1"
$tip='0804:{E7EA138E-69F8-11D7-A6EA-00065B844310}{E7EA138F-69F8-11D7-A6EA-00065B844311}'
$list=Get-WinUserLanguageList
$zh=@($list|Where-Object {$_.LanguageTag -in 'zh-CN','zh-Hans','zh-Hans-CN'})
if($mode -eq 'add' -and $list.InputMethodTips -notcontains $tip){
    if($zh.Count -ne 1){throw 'Please enable exactly one Simplified Chinese language profile first.'}
    [void]$zh[0].InputMethodTips.Add($tip)
    Set-WinUserLanguageList -LanguageList $list -Force -WarningAction SilentlyContinue
}
if($mode -eq 'remove' -and $list.InputMethodTips -contains $tip){
    foreach($l in $list){
        if($l.InputMethodTips -contains $tip){
            if($l.InputMethodTips.Count -le 1){throw 'Please enable another Chinese keyboard first.'}
            [void]$l.InputMethodTips.Remove($tip)
        }
    }
    Set-WinUserLanguageList -LanguageList $list -Force -WarningAction SilentlyContinue
}
if((Get-WinUserLanguageList).InputMethodTips -contains $tip){exit 10}else{exit 11}
"#;
        let output = Command::new(&self.shell)
            .current_dir(self.shell.parent().unwrap())
            .creation_flags(0x08000000)
            .args([
                "-NoLogo",
                "-NonInteractive",
                "-NoProfile",
                "-Command",
                &format!("$mode='{mode}'\n{query}"),
            ])
            .output()
            .context("无法查询 Windows 语言设置")?;
        match output.status.code() {
            Some(10) => Ok(true),
            Some(11) => Ok(false),
            _ => anyhow::bail!(
                "语言设置失败 {}",
                String::from_utf8_lossy(&output.stderr)
                    .chars()
                    .take(400)
                    .collect::<String>()
            ),
        }
    }
    pub fn present(&self) -> Result<bool> {
        self.language_list("read")
    }
    pub fn change(&self, on: bool) -> Result<()> {
        ensure!(
            self.language_list(if on { "add" } else { "remove" })? == on,
            "当前用户输入法列表未更新"
        );
        Ok(())
    }
    pub fn verify_enabled(&self) -> Result<()> {
        use windows::{
            Win32::UI::TextServices::{CLSID_TF_InputProcessorProfiles, ITfInputProcessorProfiles},
            core::GUID,
        };
        let cls = GUID::from_u128(0xe7ea138e_69f8_11d7_a6ea_00065b844310);
        let profile = GUID::from_u128(0xe7ea138f_69f8_11d7_a6ea_00065b844311);
        unsafe {
            let tsf: ITfInputProcessorProfiles =
                CoCreateInstance(&CLSID_TF_InputProcessorProfiles, None, CLSCTX_INPROC_SERVER)?;
            ensure!(
                tsf.IsEnabledLanguageProfile(&cls, 0x804, &profile)?
                    .as_bool(),
                "语言列表已更新，但 TSF 尚未启用搜狗"
            );
        }
        Ok(())
    }
}

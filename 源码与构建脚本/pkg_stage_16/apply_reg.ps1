# apply_reg.ps1 — 搜狗输入法 16.11.0.6387 AI魔改精简版：注册表逐项直写（不导 .reg）
# 用法：.\apply_reg.ps1 -InstallDir <安装目录>
# 安装或修复入口负责建立写入记录，并在结束时复核两种架构。
# GUID 依据：16.11 官方二进制（SogouPY.ime / SGTool.exe）静态扫描确认与 16.11 相同的
#           TIP {E7EA138E-69F8-11D7-A6EA-00065B844310} / Profile {E7EA138F-69F8-11D7-A6EA-00065B844311}。
param([string]$InstallDir = 'C:\Program Files (x86)\SogouInput', [switch]$InputOnly, $Transaction=$null)
$ErrorActionPreference = 'Stop'
if (!$Transaction -or !(Get-Command Set-SgValue -CommandType Function -ErrorAction SilentlyContinue)) {
    throw '请通过安装或修复入口写入注册表。'
}
$script:keys = 0; $script:vals = 0; $script:fail = @()
function SetKey([string]$p) {
    if (Test-Path -LiteralPath $p) { return }
    $parent = $p.Substring(0,$p.LastIndexOf('\'))
    if (!(Test-Path -LiteralPath $parent)) { SetKey $parent }
    Add-SgRecord $Transaction @{Kind='Key';Path=$p}
    New-Item -Path $p -ErrorAction Stop | Out-Null
    $script:keys++
}
function SetVal([string]$p, [string]$n, [string]$t, $v) {
    Set-SgValue $Transaction $p $n $t $v
    $script:vals++
}

# ---- 1. 产品信息键（只写有官方依据的值；16.11 特有的 HSign/Region 等不编造）----
SetKey 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\SogouInput'
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\SogouInput' '(default)' String $InstallDir
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\SogouInput' 'Version' String '16.11.0.6387'
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\SogouInput' 'StartMenuFolder' String '搜狗输入法'
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\SogouInput' 'EnableSogouEudc' DWord 1
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\SogouInput' 'ImeHint' DWord 0

foreach($field in 'MIVersion','CSVersion','HQBOVersion'){
    SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\SogouInput' $field String '16.11.0.6387'
}
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\SogouInput' 'VersionType' String 'Final'
# ---- 2. CTF TIP 全树（TSF 注册，结构与官方一致）----
$tip = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Microsoft\CTF\TIP\{E7EA138E-69F8-11D7-A6EA-00065B844310}'
SetKey $tip
SetKey "$tip\Category"
SetKey "$tip\Category\Category"
foreach ($cat in '{046B8C80-1647-40F7-9B21-B93B81AABC1B}',
                 '{13A016DF-560B-46CD-947A-4C3AF1E0E35D}',
                 '{25504FB4-7BAB-4BC1-9C69-CF81890F0EF5}',
                 '{34745C63-B2F0-4784-8B67-5E12C8701A31}',
                 '{364215D9-75BC-11D7-A6EF-00065B84435C}',
                 '{364215DA-75BC-11D7-A6EF-00065B84435C}',
                 '{49D2F9CE-1F5E-11D7-A6D3-00065B84435C}',
                 '{49D2F9CF-1F5E-11D7-A6D3-00065B84435C}',
                 '{CCF05DD7-4A87-11D7-A6E2-00065B84435C}') {
    SetKey "$tip\Category\Category\$cat"
    SetKey "$tip\Category\Category\$cat\{E7EA138E-69F8-11D7-A6EA-00065B844310}"
}
SetKey "$tip\Category\Item"
SetKey "$tip\Category\Item\{E7EA138E-69F8-11D7-A6EA-00065B844310}"
foreach ($cat in '{046B8C80-1647-40F7-9B21-B93B81AABC1B}',
                 '{13A016DF-560B-46CD-947A-4C3AF1E0E35D}',
                 '{25504FB4-7BAB-4BC1-9C69-CF81890F0EF5}',
                 '{34745C63-B2F0-4784-8B67-5E12C8701A31}',
                 '{364215D9-75BC-11D7-A6EF-00065B84435C}',
                 '{364215DA-75BC-11D7-A6EF-00065B84435C}',
                 '{49D2F9CE-1F5E-11D7-A6D3-00065B84435C}',
                 '{49D2F9CF-1F5E-11D7-A6D3-00065B84435C}',
                 '{CCF05DD7-4A87-11D7-A6E2-00065B84435C}') {
    SetKey "$tip\Category\Item\{E7EA138E-69F8-11D7-A6EA-00065B844310}\$cat"
}
SetKey "$tip\LanguageProfile"
SetKey "$tip\LanguageProfile\0x00000804"
SetKey "$tip\LanguageProfile\0x00000804\{E7EA138F-69F8-11D7-A6EA-00065B844311}"
SetVal "$tip\LanguageProfile\0x00000804\{E7EA138F-69F8-11D7-A6EA-00065B844311}" 'Description' String '搜狗拼音输入法'
SetVal "$tip\LanguageProfile\0x00000804\{E7EA138F-69F8-11D7-A6EA-00065B844311}" 'IconFile' String "$env:SystemRoot\System32\SogouTSF.ime"
SetVal "$tip\LanguageProfile\0x00000804\{E7EA138F-69F8-11D7-A6EA-00065B844311}" 'IconIndex' DWord 0
SetVal "$tip\LanguageProfile\0x00000804\{E7EA138F-69F8-11D7-A6EA-00065B844311}" 'Enable' DWord 1

# ---- 3. CLSID（64 位视图 + 32 位视图；32 位程序必须用 SysWOW64 的那份）----
SetKey 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}'
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}' '(default)' String '搜狗拼音输入法'
SetKey 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32'
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32' '(default)' String "$env:SystemRoot\System32\SogouTSF.ime"
SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32' 'ThreadingModel' String 'Apartment'
if (Test-Path "$env:SystemRoot\SysWOW64\SogouTSF.ime") {
    SetKey 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\WOW6432Node\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32'
    SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\WOW6432Node\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32' '(default)' String "$env:SystemRoot\SysWOW64\SogouTSF.ime"
    SetVal 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes\WOW6432Node\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32' 'ThreadingModel' String 'Apartment'
}

if (-not $InputOnly) {
# ---- 4. 卸载信息键 ----
$un = 'Registry::HKEY_LOCAL_MACHINE\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Sogou Input'
SetKey $un
SetVal $un 'DisplayIcon' String ('"' + $InstallDir + '\16.11.0.6387\SGTool.exe"')
SetVal $un 'DisplayName' String '搜狗输入法16.11_AI魔改精简版'
SetVal $un 'DisplayVersion' String '16.11'
SetVal $un 'UninstallString' String ('"'+$env:SystemRoot+'\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -File "' + $InstallDir + '\uninstall.ps1"')
SetVal $un 'InstallLocation' String $InstallDir
SetVal $un 'VersionMajor' String '16.11.0.6387'
SetVal $un 'VersionMinor' String '0'
SetVal $un 'Publisher' String 'AI Modded Build (unofficial, not affiliated with Sogou)'

}
# 仅完整安装时处理文件关联，保留 Windows UserChoice。
if($InputOnly){
    Write-Output ('keys=' + $script:keys + ' vals=' + $script:vals + ' fail=0')
    return
}
function Register-SgFormats([string]$Tool){
    $machine='Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes'
    $user='Registry::HKEY_CURRENT_USER\Software\Classes'
    foreach($row in @(
        @{Ext='.scel';Id='SogouCellDict';Title='安装搜狗输入法细胞词库';Icon=-264;Args='--appid=scdreg -add "%1"'},
        @{Ext='.ssf';Id='SogouSkinFile';Title='安装搜狗输入法皮肤';Icon=-128;Args='--appid=skinreg -install "%1" -q -nonotify'}
    )){
        $id=$row.Id
        $ext=$row.Ext
        $cmd='"'+$Tool+'" '+$row.Args
        $base="$machine\$id"
        $open="$base\Shell\Open\Command"
        $association="$machine\$ext"
        $override="$user\$id\Shell\Open\Command"
        foreach($path in $base,"$base\DefaultIcon","$base\Shell\Open",$open,$association){SetKey $path}
        $default=(Get-Item -LiteralPath $association).GetValue('')
        if(!$default -or $default -eq $id){SetVal $association '(default)' String $id}
        else{Write-Output "保留 $ext 原有默认程序 $default"}
        SetVal $base '(default)' String $row.Title
        SetVal "$base\DefaultIcon" '(default)' String ('"'+$Tool+'",'+$row.Icon)
        SetVal "$base\Shell\Open" '(default)' String $row.Title
        SetVal $open '(default)' String $cmd
        if(Test-Path -LiteralPath $override){
            $old=(Get-Item -LiteralPath $override).GetValue('')
            if(!$old -or $old -match '(?i)\\SGTool\.exe"?\s+.*--appid=(scdreg|skinreg)\b'){
                SetVal $override '(default)' String $cmd
            }else{Write-Output "保留自定义 $ext 打开命令"}
        }
        if((Get-Item -LiteralPath $open).GetValue('') -ne $cmd){$script:fail+="关联回读失败 $ext"}
    }
}
$sgtoolExe=Join-Path $InstallDir '16.11.0.6387\SGTool.exe'
if(Test-Path -LiteralPath $sgtoolExe -PathType Leaf){Register-SgFormats $sgtoolExe}
else{$script:fail+='缺少 SGTool.exe，未注册词库和皮肤'}
try{
    if(!('SgAssocNotify' -as [type])){Add-Type -TypeDefinition 'using System;using System.Runtime.InteropServices; public class SgAssocNotify{[DllImport("shell32.dll")]public static extern void SHChangeNotify(int a,int b,IntPtr c,IntPtr d);}' -ErrorAction Stop}
    [SgAssocNotify]::SHChangeNotify(0x8000000,0,[intptr]::Zero,[intptr]::Zero)
}catch{Write-Warning '请重新打开资源管理器刷新文件关联。'}
Write-Output ('keys=' + $script:keys + ' vals=' + $script:vals + ' fail=' + $script:fail.Count)
$script:fail | ForEach-Object { Write-Output ('FAIL ' + $_) }
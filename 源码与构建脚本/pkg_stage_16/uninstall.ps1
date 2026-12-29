# ============================================================
#  搜狗输入法 16.11.0.6387 AI魔改精简版 — 卸载器
#  在管理员 PowerShell 里运行：
#    powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
#  默认核对当前精简版的登记目录，-Dest 只能指定相同位置。
#  默认保留个人资料。仅由安装器的清除确认交互传入本次已确认的目录和版本。
# ============================================================
#Requires -RunAsAdministrator
param([string]$Dest, [switch]$Quiet, [switch]$PurgeData, [string]$ConfirmedTarget, [switch]$FromWizard, [byte[]]$WorkerBytes)
$ErrorActionPreference = 'Continue'
$currentVersion=(Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\SogouInput' -ErrorAction SilentlyContinue).Version
if($currentVersion -and $currentVersion -ne '16.11.0.6387'){throw '本机已切换版本，请使用当前版本的卸载程序。'}

Write-Host '即将卸载搜狗输入法 16.11 AI魔改精简版（程序、系统文件、注册表、防火墙规则、hosts 断网块）。'
if($PurgeData){
    if(!$FromWizard -or !$Quiet -or !$Dest -or !$ConfirmedTarget){throw '清除资料须在安装器里勾选并确认。'}
    Write-Host '已确认清除当前用户和本输入法的共享资料。'
}else{Write-Host '保留本地资料，另存 Skins 下的 .ssf。卸载后请核对默认输入法。'}
if (-not $Quiet) {
    $ans = Read-Host '继续？(y/n)'
    if ($ans -notmatch '^[Yy]') { exit 0 }
}

throw '这是未组装的卸载模板，请使用对应版本的安装包。' # INSERT_REMOVAL_HOST

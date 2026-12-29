# Compatibility entry for a completed installation. Never use the old shared backup.
#Requires -Version 5.1
#Requires -RunAsAdministrator
param([string]$InstallDir)
$ErrorActionPreference='Stop'
$file=Join-Path $PSScriptRoot 'uninstall.ps1'
$bytes=[IO.File]::ReadAllBytes($file)
$sha=[Security.Cryptography.SHA256]::Create()
try{$hash=[BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','')}finally{$sha.Dispose()}
if($hash -ne 'a44b0c5a643a76ecb508076dec13bacb37d8c8ed624aa3369b174547d7d8ecae'){throw '卸载脚本与安装包不符，请使用同版本安装向导。'}
Write-Host '本命令只卸载当前版本并保留个人资料。如需恢复中断的安装，请在图形向导中选择「恢复中断」。'
$code=[Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)
& ([scriptblock]::Create($code)) -Dest $InstallDir

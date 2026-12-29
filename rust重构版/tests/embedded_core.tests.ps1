#Requires -Version 5.1
# 只在临时目录测试单文件向导的核心加载，禁止执行安装器或写入系统安装状态。
param([Parameter(Mandatory=$true)][string]$Directory)
$ErrorActionPreference = 'Stop'
$root = Split-Path $PSScriptRoot -Parent
$native = Join-Path $root 'build_tmp\native'
. (Join-Path $native 'install_safety.ps1')
. (Join-Path $root '源码与构建脚本\embedded_core.ps1')

$scratch = Join-Path ([IO.Path]::GetTempPath()) ('sg-single-' + [guid]::NewGuid().ToString('N'))
function Get-SgStateRoot { return $scratch }

function Assert-Rejected([string]$File, [string]$Message) {
    try { [void](Read-SgEmbeddedWorker $File) }
    catch {
        if (!$_.Exception.Message.Contains($Message)) { throw }
        return
    }
    throw "未拒绝损坏的安装包 $File"
}

# 对真实构建只读操作。错误样本使用极小的人工数据块，无需复制整份安装包。
function Write-TestBundle([string]$Path, [byte[]]$Image, [long]$DeclaredSize) {
    $writer = [IO.BinaryWriter]::new([IO.File]::Create($Path))
    try {
        $writer.Write([byte]0)
        $writer.Write($Image)
        $writer.Write($DeclaredSize)
        $writer.Write([Text.Encoding]::ASCII.GetBytes('SGPKGRS1'))
        foreach ($marker in 'SGPKGAI1','SGPKGAX1') {
            $writer.Write([byte]0)
            $writer.Write([long]1)
            $writer.Write([Text.Encoding]::ASCII.GetBytes($marker))
        }
    } finally { $writer.Dispose() }
}

$packages = @(Get-ChildItem -LiteralPath $Directory -File -Filter '*.exe')
if (!$packages.Count -or (Test-Path -LiteralPath (Join-Path $Directory 'sg-r4-core.exe'))) {
    throw '请指定只含单文件向导的成品目录。'
}
[void][IO.Directory]::CreateDirectory($scratch)
$sample = Join-Path $scratch 'invalid.bin'
try {
    foreach ($package in $packages) {
        $script:SgCoreImage = Read-SgEmbeddedWorker $package.FullName
        try {
            if ((Invoke-SgCore $null @{Op='Version'}) -ne '0.4.0') { throw '核心通信失败' }
            $worker = $script:SgSessionWorker
            if (!$worker -or [IO.Path]::GetDirectoryName([IO.Path]::GetDirectoryName($worker)) -ne $scratch) {
                throw '核心程序未从本次会话目录启动'
            }
        } finally {
            Stop-SgCore
            Remove-SgSessionWorker
        }
        if (Test-Path -LiteralPath (Split-Path $worker -Parent)) { throw '临时核心目录未清理' }
        Write-Output "PASS $($package.Name) embedded worker handshake and cleanup"
    }

    Write-TestBundle $sample ([byte[]]@(1,2,3)) 3
    Assert-Rejected $sample '校验失败'
    Write-TestBundle $sample ([byte[]]@(1,2,3)) ([long]::MaxValue)
    Assert-Rejected $sample '安装包数据损坏'
    [IO.File]::WriteAllBytes($sample, [byte[]]@(0))
    Assert-Rejected $sample '尾部不完整'
    Write-Output 'PASS corrupt image, invalid length and truncated trailer'
} finally {
    [IO.File]::Delete($sample)
    [IO.Directory]::Delete($scratch, $false)
}

#Requires -Version 5.1
# 只用独立临时目录。读入函数定义，不运行卸载脚本入口或系统注册助手。
param(
    [Parameter(Mandatory=$true)][string]$Package,
    [Parameter(Mandatory=$true)][ValidateSet('11','16')][string]$Major
)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
$root = Split-Path -Parent $PSScriptRoot
$source = Join-Path $root '源码与构建脚本'
$version = if ($Major -eq '16') { '16.11.0.6387' } else { '11.0.0.4909' }
$stage = $Package
. (Join-Path $root 'build_tmp\native\install_safety.ps1')
. (Join-Path $source 'removal_retry.ps1')

function Get-TestFunctions([string]$Path,[string[]]$Names) {
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($Path,[ref]$null,[ref]$errors)
    if ($errors) { throw $errors[0] }
    foreach ($name in $Names) {
        $node = $ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
        if (!$node) { throw "Missing $name in $Path" }
        $node.Extent.Text
    }
}
$functions = Get-TestFunctions (Join-Path $source 'setup_gui.ps1') @('Assert-SgPlainPath','Get-SgKnownDirectory','Get-SgInstallState')
# 直接测试成品里独立入口的通信函数。测试只调用只读预览，实际删除在 Rust 单测的临时 Windows 下执行。
$functions += Get-TestFunctions (Join-Path $stage 'uninstall.ps1') @(
    'Write-SgWorker','Get-SgSessionWorker','Remove-SgSessionWorker','Start-SgRemovalWorker',
    'Start-SgCore','Stop-SgCore','Invoke-SgCore'
)
. ([scriptblock]::Create(($functions -join [Environment]::NewLine)))
$script:SgScriptHashes = @{
    'uninstall.ps1' = Get-SgDigest (Join-Path $stage 'uninstall.ps1')
    'apply_reg.ps1' = Get-SgDigest (Join-Path $stage 'apply_reg.ps1')
}
function Get-SgStateRoot { return (Join-Path $scratch 'state') }

function Expect-Failure([scriptblock]$Action,[string]$Reason) {
    try { & $Action | Out-Null }
    catch {
        if (!$_.Exception.Message.Contains($Reason)) { throw }
        return
    }
    throw "Expected refusal: $Reason"
}

# 模拟输入法登记，仅测试重试前的拒绝条件。
function Assert-SgDetached {
    if ($script:registered) { throw '仍有登记' }
}
$base = (Resolve-Path (Join-Path $root 'build_tmp')).Path
$scratch = Join-Path $base ('retry-test-' + [guid]::NewGuid().ToString('N'))
$dir = Join-Path $scratch 'SogouInput'
$recordFile = Join-Path $dir 'SGAI-files.json'
$resource = Join-Path $dir "$version\Resource.dll"
$identity = Get-SgRemovalIdentity $version
# 向导识别旧清单，Rust 最终执行清理。两侧不能接受不同的卸载器。
$catalogPath = Join-Path $root 'native\src\removal\catalog.json'
$catalog = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($catalogPath))
$expected = $catalog.$version
if (!$expected.legacy -or (Compare-Object $expected.legacy $identity.LegacyUninstallHashes) -or
    $expected.program."$version\SGTool.exe" -ne $identity.ToolHash -or
    $expected.program."$version\Resource.dll" -ne $identity.ResourceHash) {
    throw "Removal identities out of sync for $version"
}
$program = Join-Path $Package "ProgramFiles\$version"
$toolHash = Get-SgDigest (Join-Path $program 'SGTool.exe')
if ($toolHash -ne $identity.ToolHash -or (Get-SgDigest (Join-Path $program 'Resource.dll')) -ne $identity.ResourceHash) {
    throw 'Program does not match pinned identities'
}
$items = @(
    @{Name="$version\SGTool.exe";Hash=$toolHash}
    @{Name="$version\Resource.dll";Hash=$identity.ResourceHash}
    @{Name='uninstall.ps1';Hash=$identity.LegacyUninstallHashes[0]}
    @{Name='apply_reg.ps1';Hash=$script:SgScriptHashes['apply_reg.ps1']}
)
# 用模拟的 Program Files 和注册表重现首次卸载后重开向导的场景。
# 测试读取真实格式的提交记录和清单，绝不调用任何卸载入口。
function Test-LocationHistory {
    $old32 = ${env:ProgramFiles(x86)}
    $old64 = $env:ProgramFiles
    $owner = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $installed = $null
    function Get-ItemProperty($LiteralPath) {
        if ($installed -and $LiteralPath -like '*\Uninstall\Sogou Input') {
            return [pscustomobject]@{
                DisplayVersion=$version; InstallLocation=$installed
                Publisher='AI Modded Build'; UninstallString="$installed\uninstall.ps1"
            }
        }
    }
    # 本机其他输入法或历史使用痕迹不参与模拟。
    function Test-Path($LiteralPath) { return $false }
    function Add-Commit([string]$Location, [int]$Order, [string]$Sid=$owner, [string]$Build=$version) {
        $id=[guid]::NewGuid().ToString('N')
        $batch=Join-Path (Get-SgStateRoot) $id
        [void][IO.Directory]::CreateDirectory($batch)
        $file=Join-Path $batch 'committed.json'
        $header=@{Id=$id; Target=$Location; Sid=$Sid; Version=$Build}
        [IO.File]::WriteAllText($file,($header | ConvertTo-Json -Compress))
        [IO.File]::SetLastWriteTimeUtc($file,([datetime]'2025-01-01').AddMinutes($Order))
        return $file
    }
    function Check-Location($Target, $Expected, $Kind, [switch]$Manual) {
        $seen=Get-SgInstallState $Target $version -PreferHistory:(!$Manual)
        if ($seen.Kind -ne $Kind -or $seen.Dir -ne $Expected) {
            throw "Expected $Kind in $Expected, got $($seen.Kind) in $($seen.Dir) $($seen.Reason)"
        }
    }
    try {
        ${env:ProgramFiles(x86)} = Join-Path $scratch 'Programs32'
        $env:ProgramFiles = Join-Path $scratch 'Programs64'
        $default = Join-Path ${env:ProgramFiles(x86)} 'SogouInput'
        $manual = Join-Path $scratch '手动选择\SogouInput'
        $other = Join-Path $scratch '另一位置\SogouInput'
        [void][IO.Directory]::CreateDirectory($other)
        [void][IO.Directory]::CreateDirectory(${env:ProgramFiles(x86)})
        # 主测试已在自定义位置创建清单。单凭同名目录不能从默认路径切换到它。
        Check-Location $default $default None
        [void](Add-Commit $default 1)
        [void](Add-Commit $dir 2)
        [void](Add-Commit $dir 3)
        [void](Add-Commit $other 4 'S-1-5-21-0-0-0-1111')
        [void](Add-Commit $other 5 $owner '0.0.0.0')
        [void](Add-Commit (Join-Path $scratch 'missing\SogouInput') 6)
        [void](Add-Commit (Join-Path $scratch 'bad\..\SogouInput') 7)
        $bad=Add-Commit $other 8
        [IO.File]::WriteAllText($bad,'{invalid')
        Check-Location $default $dir RemovalPending
        Check-Location $manual $dir RemovalPending -Manual

        # 两份真实清单必须报告冲突。有效的现有登记优先，不能用历史目录取代。
        $extra=Join-Path $other 'SGAI-files.json'
        $data=@{Location=$other;Version=$version;Items=$items}
        [IO.File]::WriteAllText($extra,($data | ConvertTo-Json -Depth 5))
        $seen=Get-SgInstallState $default $version -PreferHistory
        if ($seen.Kind -ne 'Ambiguous' -or $seen.Reason -notmatch '多份清单') { throw "Unexpected conflict response $($seen.Reason)" }
        $installed=$other
        Check-Location $default $other Same
        $installed=$null
        [IO.File]::Delete($extra)

        # 没有清单时仅建议安装位置，手动选址和未完成安装都优先。
        $saved=$recordFile+'.saved'
        [IO.File]::Move($recordFile,$saved)
        try {
            Check-Location $default $dir None
            Check-Location $manual $manual None -Manual
            $active=Join-Path (Get-SgStateRoot) 'active.json'
            [IO.File]::WriteAllText($active,'{}')
            try { Check-Location $default $default None }
            finally { [IO.File]::Delete($active) }
        } finally { [IO.File]::Move($saved,$recordFile) }
        Write-Output "PASS $Major history, pending custom location, conflicts, current registration, defaults and manual path"
    } finally {
        ${env:ProgramFiles(x86)} = $old32
        $env:ProgramFiles = $old64
    }
}

function Write-Fixture($Entries) {
    $json = @{Version=$version;Location=$dir;Items=$Entries} | ConvertTo-Json -Depth 5
    [IO.File]::WriteAllText($recordFile,$json)
}
try {
    [void][IO.Directory]::CreateDirectory((Split-Path $resource -Parent))
    $core = Join-Path $dir 'sg-r4-core.exe'
    $sourceCore = Join-Path $Package 'sg-r4-core.exe'
    [IO.File]::Copy($sourceCore,$core)
    [IO.File]::Copy((Join-Path $program 'Resource.dll'),$resource)
    Expect-Failure { Start-SgRemovalWorker $dir ([byte[]]@(1)) } '校验失败'
    Start-SgRemovalWorker $dir $null
    if ((Invoke-SgCore $null @{Op='Version'}) -ne '0.4.0') { throw 'Bad worker handshake' }
    foreach ($oldHash in $identity.LegacyUninstallHashes) {
        $items[2].Hash = $oldHash
        Write-Fixture $items
        $record = Read-SgRemovalRecord $dir $version
        $plan = Get-SgRetryPlan $record
        if (!$plan.Token -or $resource -notin $plan.Preview.Ready) { throw 'Old version not recognized' }
        $script:registered = $true
        # 即使模拟条件失效，也禁止测试发送任何写入命令。
        & {
            function Invoke-SgCore { throw 'Unexpected write request' }
            Expect-Failure { Invoke-SgRetryPlan $record $plan } '仍有登记'
        }
        $script:registered = $false
    }
    Write-Fixture ($items + @{Name='..\personal.ssf';Hash=$toolHash})
    Expect-Failure { Read-SgRemovalRecord $dir $version } '无效文件路径'
    Write-Fixture ($items + @{Name='personal.ssf';Hash=$toolHash})
    $record = Read-SgRemovalRecord $dir $version
    Expect-Failure { Get-SgRetryPlan $record } '文件不在本版清单内'
    $items[2].Hash = $script:SgScriptHashes['uninstall.ps1']
    Write-Fixture ($items + @{Name='sg-r4-core.exe';Hash=$script:SgCoreHash})
    $record = Read-SgRemovalRecord $dir $version
    $plan = Get-SgRetryPlan $record
    if ($core -notin $plan.Preview.Ready) { throw 'Installed worker cannot clean itself' }
    Test-LocationHistory
    [IO.File]::AppendAllText($resource,'changed')
    $newPlan = Get-SgRetryPlan $record
    if ($newPlan.Token -eq $plan.Token -or $resource -notin $newPlan.Preview.Changed) { throw 'Unverified modification' }
    Stop-SgCore
    Remove-SgSessionWorker
    Start-SgRemovalWorker $dir ([IO.File]::ReadAllBytes($sourceCore))
    if ((Invoke-SgCore $null @{Op='Version'}) -ne '0.4.0') { throw 'Bad wizard handshake' }
    Write-Output "PASS $Major standalone and wizard Rust sessions, both legacy manifests, modified files and blocked retry"
} finally {
    Stop-SgCore
    Remove-SgSessionWorker
    if ([IO.Path]::GetDirectoryName($scratch) -eq $base -and
        [IO.Path]::GetFileName($scratch) -match '^retry-test-[0-9a-f]{32}$') {
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}

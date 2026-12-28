#Requires -Version 5.1
# No elevation, installer, real registry, network configuration or Windows files required.
$ErrorActionPreference='Stop'
$src=Join-Path (Split-Path $PSScriptRoot -Parent) '源码与构建脚本'
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $src 'shared\ime_support.ps1'))))
$module=Join-Path (Split-Path $PSScriptRoot -Parent) 'build_tmp\native\install_safety.ps1'
. ([scriptblock]::Create([IO.File]::ReadAllText($module)))
$script:SgCoreExe=Join-Path (Split-Path $module -Parent) 'sg-r4-core.exe'
function Check($ok,[string]$label){
    if(!$ok){throw "FAILED $label"}
    Write-Output "PASS $label"
}
function Expect-Error([scriptblock]$Body,[string]$Pattern){
    try{& $Body | Out-Null}catch{
        if($_.Exception.Message -notmatch $Pattern){throw}
        return
    }
    throw "Expected error /$Pattern/"
}
function Get-SgStateRoot { Join-Path $scratch 'state' }
function Start-Process {throw 'Unexpected real process'}
function Stop-Process {throw 'Unexpected process change'}
function Get-SgComServer([string]$View) {return $com[$View]}
function Get-SgRelative($Base,$File){return $File.Substring($Base.Length+1)}
function Set-ContentText($file,$value){[IO.File]::WriteAllText($file,$value)}
function Read-ContentText($file){return [IO.File]::ReadAllText($file)}
function Test-QueueCheck {
    function Get-Item {
        $fake=[pscustomobject]@{}
        $fake | Add-Member ScriptMethod GetValue {param($k) if($k -eq $queueKey){return $pending}}
        $fake | Add-Member ScriptMethod Dispose {}
        return $fake
    }
    foreach($queueKey in 'PendingFileRenameOperations','PendingFileRenameOperations2'){
        $pending=@('\??\C:\other.dat','')
        Assert-SgQueueClear
        foreach($path in '\??\C:\Windows\SysWOW64\SogouTSF.ime','!\??\C:\Windows\System32\IME\SogouPY\SogouWin10Setup.exe','C:\ProgramData\SGAIInstall\Pending\file'){
            $pending=@('',$path)
            Expect-Error {Assert-SgQueueClear} '重启任务'
        }
    }
}
Test-QueueCheck
function Assert-SgQueueClear {}
Check $true 'both pending queues, unrelated entries ignored'
$tmpRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
$scratch=Join-Path $tmpRoot ('sg-r4-test-'+[guid]::NewGuid().ToString('N'))
[void][IO.Directory]::CreateDirectory($scratch)
try {
    $realCore=$script:SgCoreExe
    $script:SgCoreExe=Join-Path $scratch 'different.exe'
    Expect-Error {Start-SgCore} '缺少'
    Set-ContentText $script:SgCoreExe 'not an executable'
    Expect-Error {Start-SgCore} '校验失败'
    Check (!$script:SgCoreProcess -and ![IO.File]::Exists((Join-Path (Get-SgStateRoot) 'active.json'))) 'missing and mismatched worker rejected before starting a transaction'
    $script:SgCoreExe=$realCore
    Check ((Invoke-SgCore $null @{Op='Version'}) -eq '0.3.0') 'native worker protocol handshake'
    $ver='16.11.0.6387'
    $target=Join-Path $scratch 'SogouInput'
    $legacyDir=Join-Path $scratch 'SogouLite.Rust'
    [void][IO.Directory]::CreateDirectory($legacyDir)
    $legacyPath=Join-Path $legacyDir 'state-v1.json'
    Check ($null -eq (Get-SgLegacyRust)) 'no prototype record'
    $prior=@{owner=('a'*64); installed='V16'; pending=$null}
    foreach($v in 'V16','V11'){
        $prior.installed=$v
        Set-ContentText $legacyPath (ConvertTo-Json -InputObject $prior)
        $seen=Get-SgLegacyRust
        $expected=if($v -eq 'V16'){'16.11.0.6387'}else{'11.0.0.4909'}
        Check ($seen.Version -eq $expected -and $seen.Kind -eq 'LegacyRust' -and $seen.Reason -match '卸载') "previous $v prototype recognized"
        Expect-Error {New-SgTransaction $target $ver} 'SogouLite-Rust-x64'
    }
    $prior.installed=$null
    $prior.pending=@{target='V16'}
    Set-ContentText $legacyPath (ConvertTo-Json -InputObject $prior)
    Expect-Error {New-SgTransaction $target $ver} '恢复中断'
    Set-ContentText $legacyPath '{"invalid":true}'
    Expect-Error {New-SgTransaction $target $ver} '无法核实'
    Check (![IO.File]::Exists((Join-Path (Get-SgStateRoot) 'active.json'))) 'pending or invalid prototype state blocks before writing'
    $prior.pending=$null
    Set-ContentText $legacyPath (ConvertTo-Json -InputObject $prior)
    Check ($null -eq (Get-SgLegacyRust)) 'empty prototype record after uninstall does not block R4'

    $pairs=@(foreach($i in 1..3){
        $from=Join-Path $scratch "$i.source"
        $to=Join-Path $scratch "$i.dest"
        Set-ContentText $from "new$i"
        Set-ContentText $to "old$i"
        [pscustomobject]@{Src=$from;Dst=$to}
    })
    Expect-Error {New-SgTransaction "$scratch\..\SogouInput" $ver} '路径'
    Expect-Error {New-SgTransaction "$scratch\else" $ver} '专用目录'
    $tx=New-SgTransaction $target $ver
    Expect-Error {New-SgTransaction $target $ver} '未完成'
    Expect-Error {New-SgFilePlan $tx @($pairs[0],$pairs[0])} '重复'
    $first=$tx.Folder
    $lock=[IO.File]::Open($pairs[2].Dst,'Open','Read','None')
    try{
        Expect-Error {New-SgFilePlan $tx $pairs} '.+'
        Check (($tx.Count -eq 0) -and (Read-ContentText $pairs[0].Dst) -eq 'old1' -and (Read-ContentText $pairs[1].Dst) -eq 'old2') 'third file unreadable before first write'
    }finally{$lock.Dispose()}
    Undo-SgTransaction $tx
    $tx=New-SgTransaction $target '11.0.0.4909'
    Check ($first -ne $tx.Folder) 'isolated backups across versions'
    $plan=@(New-SgFilePlan $tx $pairs)
    $lock=[IO.File]::Open($pairs[2].Dst,'Open','Read','Read')
    try {
        Expect-Error {Install-SgFiles $tx $plan} '.+'
        Check (($tx.Count -eq 3) -and (Read-ContentText $pairs[0].Dst) -eq 'new1' -and (Read-ContentText $pairs[1].Dst) -eq 'new2') 'third replacement locked after two successful writes'
    } finally {$lock.Dispose()}
    Undo-SgTransaction $tx
    Check ((Read-ContentText $pairs[0].Dst) -eq 'old1' -and (Read-ContentText $pairs[1].Dst) -eq 'old2' -and (Read-ContentText $pairs[2].Dst) -eq 'old3') 'original files restored'
    $tx=New-SgTransaction $target $ver
    $extra=[pscustomobject]@{Src=$pairs[0].Src;Dst=(Join-Path $target 'new.file')}
    $plan=@(New-SgFilePlan $tx ($pairs+@($extra)))
    Install-SgFiles $tx $plan
    Assert-SgFiles ($pairs+@($extra))
    Save-SgFileRecord $target $ver @($extra) @() -Transaction $tx
    $manifest=Join-Path $target 'SGAI-files.json'
    Check ([IO.File]::Exists($manifest)) 'maintenance file written'
    Set-ContentText $pairs[1].Dst 'user data'
    Stop-SgCore
    Expect-Error {Resume-SgRollback} '保留现场'
    Check ((Read-ContentText $pairs[1].Dst) -eq 'user data' -and [IO.File]::Exists($tx.Active) -and ![IO.File]::Exists($extra.Dst) -and ![IO.File]::Exists($manifest)) 'restart recovery preserves conflicts and undoes other writes'
    Set-ContentText $pairs[1].Dst 'new2'
    Resume-SgRollback
    Resume-SgRollback
    Check ((Read-ContentText $pairs[1].Dst) -eq 'old2' -and ![IO.File]::Exists($tx.Active)) 'retry then idempotent recovery'
    $tx=New-SgTransaction $target $ver
    $twice=@(New-SgFilePlan $tx @($pairs[0],$pairs[1]))
    Install-SgFiles $tx $twice
    $again=[pscustomobject]@{Src=$pairs[2].Src;Dst=$pairs[0].Dst}
    Install-SgFiles $tx @(New-SgFilePlan $tx @($again))
    Undo-SgTransaction $tx
    Check ((Read-ContentText $pairs[0].Dst) -eq 'old1') 'reverse order when the same file was changed twice'
    $tx=New-SgTransaction $target $ver
    $plan=@(New-SgFilePlan $tx @($pairs[0]))
    Install-SgFiles $tx $plan
    Complete-SgTransaction $tx
    Undo-SgTransaction $tx
    Check ((Read-ContentText $pairs[0].Dst) -eq 'new1' -and [IO.File]::Exists((Join-Path $tx.Folder 'committed.json'))) 'committed transaction stays committed'
    $com=@{Registry64="$env:SystemRoot\System32\SogouTSF.ime";Registry32="$env:SystemRoot\SysWOW64\SogouTSF.ime"}
    foreach($view in 'Registry32','Registry64'){
        $correct=$com[$view]
        $com[$view]=$null
        Expect-Error {Assert-SgRegistration} $view
        $com[$view]='C:\foreign.ime'
        Expect-Error {Assert-SgRegistration} $view
        $com[$view]=$correct
    }
    Assert-SgRegistration
    Check $true 'actual x86 and x64 registration targets, absent or wrong paths rejected'
    $fakeReg=Join-Path $scratch 'apply_reg.ps1'
    foreach($message in 'keys=1 vals=0 fail=1','keys=0 vals=0 fail=0','FAIL registration',''){
        Set-ContentText $fakeReg ("param("+ '$InstallDir,$InputOnly,$Transaction' +") '$message'")
        Expect-Error {Invoke-SgRegistration $null $scratch $target} '注册表未通过'
    }
    Check $true 'partial or missing registry result is fatal'
    $script:SgScriptHashes=@{'apply_reg.ps1'=(Get-SgDigest $fakeReg)}
    [void](Read-SgPackageScript $scratch 'apply_reg.ps1')
    Set-ContentText $fakeReg 'changed'
    Expect-Error {Read-SgPackageScript $scratch 'apply_reg.ps1'} '校验失败'
    $script:SgScriptHashes=$null
    Check $true 'pinned script validated on the exact bytes to be read'

    $tx=New-SgTransaction $target $ver
    $existing=Join-Path $target 'existing.placeholder'
    $new=Join-Path $target 'new.placeholder'
    Set-ContentText $existing ''
    New-SgPlaceholder $tx $existing
    New-SgPlaceholder $tx $new
    Check ((Get-Item -LiteralPath $existing -Force).IsReadOnly -and (Get-Item -LiteralPath $new -Force).IsReadOnly) 'empty placeholders protected'
    Undo-SgTransaction $tx
    Check (!(Get-Item -LiteralPath $existing -Force).IsReadOnly -and ![IO.File]::Exists($new)) 'existing placeholder attributes restored, new placeholder removed'

    # The native unit tests inject a fake registry for write failures/recovery.
    # Exercise the real encoding and view selection here without ever opening a registry key.
    $base='Registry::HKEY_LOCAL_MACHINE\SOFTWARE\Classes'
    $clsid='CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32'
    $data=@{Type='ExpandString';Value='%SystemRoot%\中文\路径'}
    $x64=Invoke-SgCore $null @{Op='CheckValue';Path="$base\$clsid";Data=$data}
    $x86=Invoke-SgCore $null @{Op='CheckValue';Path="$base\WOW6432Node\$clsid";Data=$data}
    Check ($x64.View -eq 256 -and $x86.View -eq 512 -and $x86.Data.Type -eq 'ExpandString' -and $x86.Data.Value -ceq $data.Value) 'native registry encoding and both views'
    Expect-Error { Invoke-SgCore $null @{Op='CheckValue';Path="$base\Other";Data=$data} } '清单'
    Expect-Error { Invoke-SgCore $null @{Op='CheckValue';Path="$base\$clsid";Data=@{Type='Binary';Value=12}} } '无效'
    Check $true 'unknown registry types and unrelated locations rejected'

    function Test-NetworkRecord {
        $hostsFile=Join-Path $scratch 'test-hosts'
        Set-ContentText $hostsFile '127.0.0.1 localhost'
        $flags=@{Rules=@{};Allow=$false;Starts=0}
        $oldName='SGAI-v2-'+[guid]::NewGuid().ToString('N')
        $flags.Rules[$oldName]=[pscustomobject]@{Name=$oldName;Group='SGAI.Managed.Network.v2'}
        $program=Join-Path $scratch 'Install64.exe'
        function Get-SogouNetworkPlan($Target,$Version,$Online){
            $rules=@{}
            foreach($d in 'Inbound','Outbound'){$rules["$d|$program"]=[pscustomobject]@{Path=$program;Direction=$d}}
            [pscustomobject]@{Rules=$rules;Hosts=$hostsFile;Policy=(Get-SogouPolicy $Version $Online)}
        }
        function Get-SogouManagedNetworkRules($Plan,$Store) {
            foreach($r in $flags.Rules.Values){[pscustomobject]@{Rule=$r;Path=$program;Legacy=$false}}
        }
        function Get-NetFirewallProfile($PolicyStore,$ErrorAction) {
            foreach($profile in 'Domain','Public','Private'){
                [pscustomobject]@{Name=$profile;Enabled=$flags.Allow;AllowLocalFirewallRules=$true}
            }
        }
        function New-NetFirewallRule($PolicyStore,$Name,$DisplayName,$Group,$Direction,$Action,$Program,$Profile,$Enabled,$ErrorAction){
            $r=[pscustomobject]@{Name=$Name;DisplayName=$DisplayName;Group=$Group;Direction=$Direction;Action=$Action
                Profile=$Profile;Enabled=$Enabled;PrimaryStatus='OK';EnforcementStatus='Full'}
            $flags.Rules[$Name]=$r
            return $r
        }
        function Clear-DnsClientCache {}
        function Get-NetFirewallRule($Name,$PolicyStore,$ErrorAction,$ErrorVariable){return $flags.Rules[$Name]}
        function Remove-NetFirewallRule {process{$flags.Rules.Remove($_.Name)}}
        function Invoke-SgHelper {$flags.Starts++}
        $tx=New-SgTransaction $target $ver
        Expect-Error {Start-SgInstallPolicy $tx $target $ver $false} '联网策略未生效'
        Expect-Error {Invoke-SgInstallHelpers $tx $null $false} '联网策略未生效'
        Check ($flags.Starts -eq 0 -and $flags.Rules.Count -eq 3) 'no registration helper when a firewall profile is disabled'
        Undo-SgTransaction $tx
        Check ($flags.Rules.Count -eq 1 -and $flags.Rules[$oldName] -and (Read-ContentText $hostsFile) -eq '127.0.0.1 localhost') 'rollback preserves old rules and restores hosts bytes'
        $flags.Allow=$true
        $tx=New-SgTransaction $target $ver
        [void](Start-SgInstallPolicy $tx $target $ver $false)
        Invoke-SgInstallHelpers $tx ([pscustomobject]@{System=@();Items=@()}) $false
        Check ($flags.Starts -eq 4 -and $flags.Rules.Count -eq 3) 'helpers run after verified policy and both COM views'
        Complete-SgTransaction $tx
        Check ($flags.Rules.Count -eq 2 -and !$flags.Rules[$oldName] -and (Test-SogouNetworkPolicy $target $ver $false)) 'old rules retired on commit'
    }
    Test-NetworkRecord

    foreach($v in '11','16'){
        $path=Join-Path $src "pkg_stage_$v\uninstall.ps1"
        $ast=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$null)
        # Only load pure functions. Never run the uninstall entry point.
        foreach($fn in $ast.FindAll({param($node) $node -is [Management.Automation.Language.FunctionDefinitionAst] -and
                $node.Name -in 'Get-SgLocalPath','Remove-SgRecordedFiles','Get-SgSystemHashes','Remove-SgSystemFiles'},$true)){
            . ([scriptblock]::Create($fn.Extent.Text))
        }
        $hashes=Get-SgSystemHashes
        $system=@(Get-SgSystemFiles (Join-Path $scratch 'pkg') $scratch)
        Check ($hashes.Count -eq 8 -and $system.Count -eq 8 -and !($system|Where-Object{!$hashes.ContainsKey($_.Dst.Substring($scratch.Length+1))})) "$v eight pinned system files"
        $fake=Join-Path $scratch 'SysWOW64\SogouTSF.ime'
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($fake))
        Set-ContentText $fake 'foreign'
        Remove-SgSystemFiles $scratch 3>$null
        Expect-Error {Remove-SgRecordedFiles $target $ver -CheckOnly} '没有找到文件清单'
        Check ((Read-ContentText $fake) -eq 'foreign') "$v uninstall keeps foreign content and rejects missing manifest"
    }
} finally {
    Stop-SgCore
    if([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($scratch)) -eq $tmpRoot -and
        [IO.Path]::GetFileName($scratch) -match '^sg-r4-test-[a-f0-9]{32}$'){
        Remove-Item -LiteralPath $scratch -Recurse -Force
    }
}

# Windows PowerShell 5.1. Every record is durable before its corresponding write.
# Backups and recovery metadata are kept outside writable application and TEMP directories.
function Get-SgStateRoot {
    return Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'SogouAI.InstallState'
}

function Assert-SgLocalFile([string]$Path) {
    if ($Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2) -match '[:*?\[\]]|(?:^|\\)\.\.?(?:\\|$)|[ .](?:\\|$)') {
        throw "无效文件路径 $Path"
    }
    $full = [IO.Path]::GetFullPath($Path)
    for ($p = $full; $p -and $p.Length -gt 3; $p = [IO.Path]::GetDirectoryName($p)) {
        try {
            if ([IO.File]::GetAttributes($p) -band [IO.FileAttributes]::ReparsePoint) {
                throw "路径包含链接，已停止 $p"
            }
        } catch [IO.FileNotFoundException] {} catch [IO.DirectoryNotFoundException] {}
    }
    return $full
}

function Get-SgDigest([string]$Path) {
    if ([IO.Directory]::Exists($Path)) { throw "目标是目录 $Path" }
    try { $file = [IO.File]::OpenRead($Path) }
    catch [IO.FileNotFoundException] { return '' }
    catch [IO.DirectoryNotFoundException] { return '' }
    $hash = [Security.Cryptography.SHA256]::Create()
    try { return [BitConverter]::ToString($hash.ComputeHash($file)).Replace('-', '') }
    finally { $hash.Dispose(); $file.Dispose() }
}

# 0.2 was a separate installer. Its record can block a conversion, never authorize it.
function Get-SgLegacyRust {
    $ProgramFiles=Split-Path -Parent (Get-SgStateRoot)
    $file=Assert-SgLocalFile (Join-Path $ProgramFiles 'SogouLite.Rust\state-v1.json')
    try { $raw=[IO.File]::ReadAllText($file) }
    catch [IO.FileNotFoundException] { return }
    catch [IO.DirectoryNotFoundException] { return }
    try {
        $record=ConvertFrom-Json -InputObject $raw -ErrorAction Stop
        if (!$record -or $record -is [array] -or $record.owner -isnot [string] -or $record.owner -notmatch '^[0-9a-f]{64}$' -or
            !$record.PSObject.Properties['installed'] -or !$record.PSObject.Properties['pending']) { throw 'invalid' }
        if ($null -ne $record.installed -and $record.installed -isnot [string]) { throw 'invalid version' }
        $version=switch($record.installed){
            'V11' { '11.0.0.4909' }
            'V16' { '16.11.0.6387' }
            default { if ($null -ne $record.installed) { throw 'unknown version' } }
        }
    } catch { throw '旧版 Rust 安装记录无法核实。请保留记录并用原安装器检查。' }
    if ($null -ne $record.pending) {
        $reason='旧版操作未完成。请先用 SogouLite-Rust-x64.exe 恢复中断，再重新检测。'
    } elseif ($version) {
        $reason='请用 SogouLite-Rust-x64.exe 选择「安装与维护」→「卸载」，重启后再安装。'
    } else { return }
    return [pscustomobject]@{Kind='LegacyRust';Version=$version;Reason=$reason}
}

function Assert-SgQueueClear {
    $key = Get-Item -LiteralPath 'HKLM:\SYSTEM\CurrentControlSet\Control\Session Manager' -ErrorAction Stop
    try {
        foreach ($field in 'PendingFileRenameOperations','PendingFileRenameOperations2') {
            foreach ($entry in $key.GetValue($field)) {
                if ($entry -match '\\(?:System32|SysWOW64)\\(?:Sogou(?:PY|TSF)\.ime|IME\\SogouPY\\Sogou(?:ImeBroker|Win10Setup)\.exe)$|\\SGAIInstall\\Pending\\') {
                    throw '有未完成的搜狗重启任务。请保存工作并重启后重试，本次未改动队列。'
                }
            }
        }
    } finally { $key.Dispose() }
}

# GUI 按需释放内置核心，命令行使用解包目录下的核心。两条路径都必须
# 在禁止改写的文件句柄上重新校验 SHA-256，直到子进程启动后才释放。
$script:SgCoreImage = $null
$script:SgCoreHash = '__RUST_SHA256__'
$script:SgCoreProcess = $null
function Stop-SgCore {
    $process = $script:SgCoreProcess
    $script:SgCoreProcess = $null
    if ($process) {
        try {
            $process.StandardInput.Close()
            [void]$process.WaitForExit(5000)
        } finally { $process.Dispose() }
    }
}

function Start-SgCore {
    $ErrorActionPreference = 'Stop'
    if ($script:SgCoreProcess) {
        if ($script:SgCoreProcess.HasExited) { throw 'Rust 安装进程已退出，请重新打开安装器并检查恢复记录。' }
        return
    }
    if (![Environment]::Is64BitProcess) { throw '需要 Windows x64 进程。' }
    if ($null -ne $script:SgCoreImage) {
        $script:SgCoreExe = Get-SgSessionWorker
    }
    $exe = Assert-SgLocalFile $script:SgCoreExe
    if (![IO.File]::Exists($exe)) { throw '未找到安装核心。请重新打开完整安装包，或重新解包后运行命令行安装。' }
    $handle = [IO.File]::Open($exe,'Open','Read','Read')
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        if ([BitConverter]::ToString($sha.ComputeHash($handle)).Replace('-','') -cne $script:SgCoreHash) {
            throw 'Rust 核心校验失败，操作已停止。请核对安装包版本。'
        }
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $exe
        $start.WorkingDirectory = [IO.Path]::GetDirectoryName($exe)
        $start.Arguments = '--stdio-v1'
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardInput = $true
        $start.RedirectStandardOutput = $true
        $start.StandardOutputEncoding = [Text.UTF8Encoding]::new($false,$true)
        $script:SgCoreProcess = [Diagnostics.Process]::Start($start)
    } finally { $sha.Dispose(); $handle.Dispose() }
}

function Invoke-SgCore($Tx,[hashtable]$Action) {
    $ErrorActionPreference = 'Stop'
    $root = Assert-SgLocalFile (Get-SgStateRoot)
    $request = @{Root=$root;Action=$Action;Count=0;Info=$null}
    if ($Tx) {
        if ($Tx.Info.Sid -ne [Security.Principal.WindowsIdentity]::GetCurrent().User.Value) {
            throw '请使用原安装账户恢复。'
        }
        $request.Info=$Tx.Info
        $request.Count=[int]$Tx.Count
    }
    Start-SgCore
    $json = ConvertTo-Json -InputObject $request -Compress -Depth 12
    $bytes = [Text.Encoding]::UTF8.GetBytes($json+[char]10)
    $pipe = $script:SgCoreProcess.StandardInput.BaseStream
    $pipe.Write($bytes,0,$bytes.Length)
    $pipe.Flush()
    $raw = $script:SgCoreProcess.StandardOutput.ReadLine()
    if (!$raw) { throw 'Rust 安装进程意外退出。请保留备份和安装日志。' }
    $answer = ConvertFrom-Json -InputObject $raw
    if ($Tx -and $null -ne $answer.Count) { $Tx.Count=[int]$answer.Count }
    if ($answer.Error) { throw $answer.Error }
    if ($null -ne $answer.Result) { return $answer.Result }
}

function New-SgTransaction([string]$Target, [string]$Version) {
    $ErrorActionPreference = 'Stop'
    $dir = Assert-SgLocalFile $Target
    $legacy=Get-SgLegacyRust
    if($legacy){throw $legacy.Reason}
    Assert-SgQueueClear
    $root = Assert-SgLocalFile (Get-SgStateRoot)
    $id = [guid]::NewGuid().ToString('N')
    $journal = [pscustomobject]@{
        Id=$id; Version=$Version; Target=$dir
        Sid=[Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    }
    $tx = [pscustomobject]@{
        Folder=(Join-Path $root $id); Active=(Join-Path $root 'active.json')
        Info=$journal; Count=0; OldRules=@()
    }
    Invoke-SgCore $tx @{Op='Begin'}
    return $tx
}

function Add-SgRecord($Tx, $Record) {
    Invoke-SgCore $Tx @{Op='Record';Data=$Record}
}

function New-SgFilePlan($Tx, $Items) {
    if ($Items) { Invoke-SgCore $Tx @{Op='Plan';Items=@($Items)} }
}

function Install-SgFiles($Tx, $Plan) {
    if ($Plan) { Invoke-SgCore $Tx @{Op='Install';Items=@($Plan)} }
}

function Get-SgSystemFiles([string]$Package, [string]$Windows) {
    foreach ($arch in 'System32','SysWOW64') {
        foreach ($name in 'SogouPY.ime','SogouTSF.ime','IME\SogouPY\SogouImeBroker.exe','IME\SogouPY\SogouWin10Setup.exe') {
            $from = if ($name -like '*\SogouImeBroker.exe') { 'System32' } else { $arch }
            [pscustomobject]@{Src=(Join-Path $Package "$from\$name"); Dst=(Join-Path $Windows "$arch\$name")}
        }
    }
}

function Assert-SgFiles($Items) {
    if ($Items) { Invoke-SgCore $null @{Op='Verify';Items=@($Items)} }
}

function New-SgPlaceholder($Tx, [string]$Path) {
    $dst = Assert-SgLocalFile $Path
    if (![IO.File]::Exists($dst)) {
        Add-SgRecord $Tx @{Kind='File';Dst=$dst;Before='';After='E3B0C44298FC1C149AFBF4C8996FB92427AE41E4649B934CA495991B7852B855';Placeholder=$true}
    } else {
        $existing = Get-Item -LiteralPath $dst -Force -ErrorAction Stop
        if (!$existing.Length -and !$existing.IsReadOnly) {
            Add-SgRecord $Tx @{Kind='ReadOnly';Dst=$dst}
        }
    }
    Set-SgEmptyPlaceholder $dst
}

function Set-SgValue($Tx, [string]$Path, [string]$Name, [string]$Type, $Value) {
    $actualName = if ($Name -eq '(default)') { '' } else { $Name }
    Invoke-SgCore $Tx @{Op='SetValue';Path=$Path;Name=$actualName;Data=@{Type=$Type;Value=$Value}}
}

function Get-SgComServer([string]$View) {
    $base = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', $View)
    $key = $null
    try {
        $key = $base.OpenSubKey('SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}\InProcServer32')
        if (!$key) { throw "缺少 $View 的 InProcServer32" }
        return $key.GetValue('')
    } finally { if ($key) { $key.Dispose() }; $base.Dispose() }
}

function Assert-SgRegistration {
    $ErrorActionPreference = 'Stop'
    foreach ($spec in @(@('Registry64','System32'),@('Registry32','SysWOW64'))) {
        $expected = Join-Path $env:SystemRoot ($spec[1] + '\SogouTSF.ime')
        $actual = Get-SgComServer $spec[0]
        if ($actual -isnot [string] -or ![string]::Equals($actual, $expected, [StringComparison]::OrdinalIgnoreCase)) {
            throw "$($spec[0]) InProcServer32 应指向 $expected，实际为 $actual"
        }
    }
}

function Read-SgPackageScript([string]$Package, [string]$Name) {
    $file = Assert-SgLocalFile (Join-Path $Package $Name)
    $bytes = [IO.File]::ReadAllBytes($file)
    # GUI builds carry hashes of the trusted source scripts. The unpacked CLI uses its local package.
    if ($script:SgScriptHashes) {
        $sha = [Security.Cryptography.SHA256]::Create()
        try { $hash = [BitConverter]::ToString($sha.ComputeHash($bytes)).Replace('-','') }
        finally { $sha.Dispose() }
        if ($hash -ne $script:SgScriptHashes[$Name]) { throw "随包脚本校验失败 $Name" }
    }
    return [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xfeff)
}

function Invoke-SgRegistration($Tx, [string]$Package, [string]$Target, [switch]$InputOnly) {
    $ErrorActionPreference = 'Stop'
    $code = Read-SgPackageScript $Package 'apply_reg.ps1'
    $result = @(& ([scriptblock]::Create($code)) -InstallDir $Target -InputOnly:$InputOnly -Transaction $Tx)
    $errors = @($result | Where-Object { $_ -like 'FAIL *' })
    if ($errors.Count -or !($result -match '^keys=\d+ vals=[1-9]\d* fail=0$')) {
        throw ('注册表未通过核对 ' + ($errors -join ' / '))
    }
    Assert-SgRegistration
}

function Assert-SgNetwork([string]$Target, [string]$Version, [bool]$Online, $Tx) {
    $ignore = @()
    if ($Tx) { $ignore = @($Tx.OldRules | ForEach-Object { $_.Name }) }
    if (!(Test-SogouNetworkPolicy $Target $Version $Online -IgnoreNames $ignore)) {
        throw '联网策略未生效，已停止注册。请检查防火墙、组策略与 hosts。'
    }
}

function Start-SgInstallPolicy($Tx, [string]$Target, [string]$Version, [bool]$Online) {
    $ErrorActionPreference = 'Stop'
    $note = Set-SogouNetwork $Target $Version $Online -Transaction $Tx
    Assert-SgNetwork $Target $Version $Online $Tx
    return $note
}

function Complete-SgTransaction($Tx) {
    Invoke-SgCore $Tx @{Op='Finish';Commit=$true}
    if ($Tx.OldRules.Count) {
        try { $Tx.OldRules | Remove-NetFirewallRule -ErrorAction Stop }
        catch { Write-Warning ('旧防火墙规则清理未完成，请检查联网设置。' + $_.Exception.Message) }
    }
}

function Undo-SgTransaction($Tx) {
    $ErrorActionPreference = 'Stop'
    if (!$Tx -or ![IO.File]::Exists($Tx.Active)) { return }
    $problems = @()
    $records = @(Invoke-SgCore $Tx @{Op='Records'})
    foreach ($seq in $records) {
        try {
            $reply = Invoke-SgCore $Tx @{Op='Undo';Seq=$seq}
            if ($null -eq $reply) { continue }
            $entry = $reply.Host
            switch ($entry.Kind) {
                ReadOnly {
                    $dst = Assert-SgLocalFile $entry.Dst
                    $item = Get-Item -LiteralPath $dst -Force -ErrorAction Stop
                    if ($item.PSIsContainer -or $item.Length) { throw "占位文件已改变 $dst" }
                    if ($item.IsReadOnly) { $item.IsReadOnly = $false }
                }
                Key {
                    if (Test-Path -LiteralPath $entry.Path) {
                        $key = Get-Item -LiteralPath $entry.Path
                        try { $empty = !$key.SubKeyCount -and !$key.ValueCount } finally { $key.Dispose() }
                        if ($empty) { Remove-Item -LiteralPath $entry.Path -ErrorAction Stop }
                    }
                }
                Rules {
                    foreach ($name in $entry.Names) {
                        if ($name -notmatch '^SGAI-v2-[a-f0-9]{32}$') { throw '规则编号无效。' }
                        $errors = @()
                        $rule = Get-NetFirewallRule -Name $name -PolicyStore PersistentStore -ErrorAction SilentlyContinue -ErrorVariable errors
                        foreach ($errorItem in $errors) {
                            if ($errorItem.CategoryInfo.Category -ne 'ObjectNotFound') { throw $errorItem }
                        }
                        if ($rule) {
                            if ($rule.Group -ne 'SGAI.Managed.Network.v2') { throw "防火墙规则已改变 $name" }
                            $rule | Remove-NetFirewallRule -ErrorAction Stop
                        }
                    }
                }
                Migration {
                    if ([IO.File]::Exists((Join-Path $entry.Backup 'manifest.json'))) {
                        $result = Undo-SgOfficialExtras $entry.Backup
                        if ($result.Conflicts) { throw "迁移备份存在冲突 $($entry.Backup)" }
                    }
                }
                default { throw '不认识的恢复记录。' }
            }
            Invoke-SgCore $Tx @{Op='Acknowledge';Seq=$seq;Token=$reply.Token}
        } catch { $problems += "$seq " + $_.Exception.Message }
    }
    if ($problems.Count) { throw "有未恢复的更改，已保留备份 $($Tx.Folder)。$($problems -join ' / ')" }
    Invoke-SgCore $Tx @{Op='Finish';Commit=$false}
}

function Resume-SgRollback {
    $root = Assert-SgLocalFile (Get-SgStateRoot)
    $path = Assert-SgLocalFile (Join-Path $root 'active.json')
    if (![IO.File]::Exists($path)) { return }
    $info = [IO.File]::ReadAllText($path) | ConvertFrom-Json -ErrorAction Stop
    if ($info.Id -notmatch '^[a-f0-9]{32}$') { throw '未完成安装的记录无效。' }
    $folder = Assert-SgLocalFile (Join-Path $root $info.Id)
    Assert-SgQueueClear
    Undo-SgTransaction ([pscustomobject]@{Folder=$folder;Active=$path;Info=$info;Count=0})
}

function Get-SgPlainFiles([string]$Base){
    if(![IO.Directory]::Exists($Base)){return}
    $pending=New-Object 'System.Collections.Generic.Stack[string]'
    $pending.Push((Assert-SgLocalFile $Base))
    while($pending.Count){
        $top=$pending.Pop()
        foreach($f in Get-ChildItem -LiteralPath $top -Force -ErrorAction Stop){
            if($f.Attributes -band [IO.FileAttributes]::ReparsePoint){continue}
            if($f.PSIsContainer){$pending.Push($f.FullName)}else{$f}
        }
    }
}

function Get-SgCopyList([string]$Pkg,[string]$Target,[string]$Version,[bool]$Cloud,[bool]$Opt,[bool]$Hand){
    $folders=@{ProgramFiles=$Target}
    if($Cloud){$folders['Cloud']=Join-Path $Target $Version}
    if($Opt){$folders['Optional']=Join-Path $Target $Version}
    if($Hand){$folders['HandInput']=Join-Path $Target 'Components\HandInput'}
    foreach($part in $folders.Keys){
        $base=Join-Path $Pkg $part
        if(![IO.Directory]::Exists($base)){throw "缺少安装文件 $part"}
        foreach($file in Get-SgPlainFiles $base){
            $dst=Assert-SgLocalFile (Join-Path $folders[$part] (Get-SgRelative $base $file.FullName))
            [pscustomobject]@{Src=$file.FullName;Dst=$dst}
        }
    }
    # 与卸载脚本一起纳入事务和文件清单。系统卸载入口在没有原始安装包时也能使用。
    $core = Assert-SgLocalFile $script:SgCoreExe
    if ((Get-SgDigest $core) -cne $script:SgCoreHash) { throw '维护核心与当前安装包不符。' }
    [pscustomobject]@{Src=$core;Dst=(Assert-SgLocalFile (Join-Path $Target 'sg-r4-core.exe'))}
    foreach($name in 'uninstall.ps1','undo_install.ps1','apply_reg.ps1'){
        $dst=Assert-SgLocalFile (Join-Path $Target $name)
        [pscustomobject]@{Src=(Join-Path $Pkg $name);Dst=$dst}
    }
}

function New-SgRuntimePlan($Tx, [string]$Package, [bool]$Cloud, [string]$Shared, [string]$Profile) {
    $ErrorActionPreference = 'Stop'
    if ($Tx.Info.Version -ne '16.11.0.6387') { return }
    $seed = Join-Path $Package 'DictSeed\sgim_gd_em_ext.bin'
    $local = Join-Path $Profile 'AppData\LocalLow\SogouPY.users\00000001\sgim_gd_em_ext.bin'
    if ([IO.File]::Exists($seed) -and ![IO.File]::Exists($local)) {
        $new = @(New-SgFilePlan $Tx @([pscustomobject]@{Src=$seed;Dst=$local}))
        if ($new.Count -and !$new[0].Before) { $new[0] }
    }
    if (!$Cloud) { return }
    $refs = Get-SgCefManifest
    foreach ($rel in $refs.Keys) {
        $src = Join-Path $Package "CEFRuntime\$rel"
        $dst = Join-Path $Shared "SGAIAssistant\Browser\$rel"
        if ((Get-SgDigest (Assert-SgLocalFile $src)) -ne $refs[$rel]) { throw "网页运行库校验失败 $rel" }
        $changes = @(New-SgFilePlan $Tx @([pscustomobject]@{Src=$src;Dst=$dst}))
        if (!$changes.Count) { continue }
        $entry = $changes[0]
        if ($entry.After -ne $refs[$rel]) { throw "修复源发生变化 $src" }
        if ($entry.Before -and ($entry.Before -ne '530EE4057D3A3DC35684684E51627A9B27BEF4AD56CBF37DDCED2507799DCDFF' -or
            $rel -notin 'SGMiniBrowserHelperHost1.0.0.10.dll','SGMiniBrowserHelperHost.dll','SG1.0.0.10.dll')) {
            throw "现有网页运行库与配套文件不同，已保留原件。请核对 $dst"
        }
        $entry
    }
}

function New-SgInstallPlan($Tx, [string]$Package, [bool]$Cloud, [bool]$Opt, [bool]$Hand) {
    $ErrorActionPreference = 'Stop'
    if ($Hand) { Assert-SogouHand $Package }
    $system = @(Get-SgSystemFiles $Package $env:SystemRoot)
    $items = @(Get-SgCopyList $Package $Tx.Info.Target $Tx.Info.Version $Cloud $Opt $Hand)
    # Prepare both sets in full before stopping any process or changing the existing installation.
    $imePlan = @(New-SgFilePlan $Tx $system)
    $appPlan = @(New-SgFilePlan $Tx $items)
    foreach ($change in $appPlan) {
        if ($change.Src -eq $script:SgCoreExe -and $change.After -cne $script:SgCoreHash) {
            throw '生成安装计划期间维护核心已变化。'
        }
    }
    if ($script:SgScriptHashes) {
        foreach ($item in $appPlan) {
            if ([IO.Path]::GetExtension($item.Src) -ne '.ps1') { continue }
            $name = [IO.Path]::GetFileName($item.Src)
            if ($item.After -ne $script:SgScriptHashes[$name]) { throw "维护脚本摘要不一致 $name" }
        }
    }
    $runtime = @(New-SgRuntimePlan $Tx $Package $Cloud $env:ProgramData $env:USERPROFILE)
    return [pscustomobject]@{System=$system; Items=$items; ImePlan=$imePlan; AppPlan=$appPlan; Runtime=$runtime}
}

function Install-SgSystem($Tx, $Plan) {
    if ($Plan.ImePlan.Count) {
        Get-Process ctfmon -ErrorAction SilentlyContinue |
            Where-Object SessionId -eq ([Diagnostics.Process]::GetCurrentProcess().SessionId) |
            Stop-Process -Force -ErrorAction SilentlyContinue
    }
    Install-SgFiles $Tx $Plan.ImePlan
    Assert-SgFiles $Plan.System
}

function Invoke-SgHelper([string]$Program, [string]$Arguments, [int]$Seconds) {
    $ErrorActionPreference = 'Stop'
    $params = @{FilePath=(Assert-SgLocalFile $Program); WorkingDirectory=[IO.Path]::GetDirectoryName($Program)
                WindowStyle='Hidden'; PassThru=$true; ErrorAction='Stop'}
    if ($Arguments) { $params.ArgumentList = $Arguments }
    $process = Start-Process @params
    try {
        if (!$process.WaitForExit($Seconds * 1000)) {
            $process.Kill()
            [void]$process.WaitForExit(5000)
            throw "注册助手运行超时 $Program"
        }
        if ($process.ExitCode -ne 0) { throw "注册助手退出码 $($process.ExitCode) $Program" }
    } finally { $process.Dispose() }
}

function Invoke-SgInstallHelpers($Tx, $Plan, [bool]$Online) {
    $ErrorActionPreference = 'Stop'
    $dir = Join-Path $Tx.Info.Target $Tx.Info.Version
    Assert-SgNetwork $Tx.Info.Target $Tx.Info.Version $Online $Tx
    Assert-SgRegistration
    Assert-SgFiles $Plan.System
    Assert-SgFiles $Plan.Items
    Invoke-SgHelper (Join-Path $dir 'Install64.exe') '-i' 60
    Invoke-SgHelper "$env:SystemRoot\System32\IME\SogouPY\SogouImeBroker.exe" '-RegServer' 15
    foreach ($arch in 'System32','SysWOW64') {
        Invoke-SgHelper "$env:SystemRoot\$arch\IME\SogouPY\SogouWin10Setup.exe" '' 30
    }
    Assert-SgRegistration
}

function Enable-SgRepairProfile {
    $ErrorActionPreference='Stop'
    $tip = '0804:{E7EA138E-69F8-11D7-A6EA-00065B844310}{E7EA138F-69F8-11D7-A6EA-00065B844311}'
    $langs=Get-WinUserLanguageList
    if($langs.InputMethodTips -notcontains $tip){
        $cn=$langs | Where-Object {$_.LanguageTag -in 'zh-CN','zh-Hans-CN','zh-Hans'} | Select-Object -First 1
        if(!$cn){$cn=(New-WinUserLanguageList 'zh-CN')[0];[void]$langs.Add($cn)}
        if($cn.InputMethodTips -notcontains $tip){[void]$cn.InputMethodTips.Add($tip)}
        Set-WinUserLanguageList $langs -Force
    }
    if((Get-WinUserLanguageList).InputMethodTips -notcontains $tip){throw '系统语言列表未能启用搜狗。请在语言设置中检查简体中文键盘。'}
    if(!(Get-Process ctfmon -ErrorAction SilentlyContinue | Where-Object SessionId -eq ([Diagnostics.Process]::GetCurrentProcess().SessionId))){
        Start-Process "$env:SystemRoot\System32\ctfmon.exe" -WindowStyle Hidden
        Start-Sleep -Milliseconds 750
    }
    foreach ($arch in 'System32','SysWOW64') {
        $ps=Join-Path $env:SystemRoot "$arch\WindowsPowerShell\v1.0\powershell.exe"
        $test='try { $null=[Activator]::CreateInstance([type]::GetTypeFromCLSID([guid]"E7EA138E-69F8-11D7-A6EA-00065B844310")); exit 0 } catch {exit 1}'
        $probe=Start-Process -FilePath $ps -ArgumentList ('-NoProfile -NonInteractive -EncodedCommand '+[Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($test))) -PassThru -WindowStyle Hidden
        if(!$probe.WaitForExit(12000) -or $probe.ExitCode -ne 0){throw "$arch 输入服务未能加载，请重启后重试。"}
    }
    Log '已核对语言列表和两种位数的输入服务。'
}

function Invoke-SgRepairPlan([string]$Package, [string]$Dest, [string]$Version, $Sources) {
    $ErrorActionPreference = 'Stop'
    $items = @(foreach ($key in $Sources.Files.Keys) {
        $entry = $Sources.Files[$key]
        if ((Get-SgDigest (Assert-SgLocalFile $entry.Source)) -ne $entry.Hash) { throw "修复源已改变 $key" }
        $dst = if ($key.StartsWith('ProgramFiles\')) {
            Join-Path $Dest $key.Substring(13)
        } else { Join-Path $env:SystemRoot $key }
        [pscustomobject]@{Src=$entry.Source;Dst=$dst}
    })
    $tx = New-SgTransaction $Dest $Version
    try {
        $changes = @(New-SgFilePlan $tx $items)
        Install-SgFiles $tx $changes
        Assert-SgFiles $items
        # Respect the existing mode, including a full installation switched to restricted mode.
        $online = $false
        if (!(Test-SogouNetworkPolicy $Dest $Version $false)) {
            if (![IO.File]::Exists((Join-Path $Dest "$Version\PersonalCenter.cupf"))) {
                throw '请先用安装向导恢复限制联网规则，再尝试修复。'
            }
            $online = $true
        }
        Assert-SgNetwork $Dest $Version $online $tx
        Invoke-SgRegistration $tx $Package $Dest -InputOnly
        Assert-SgNetwork $Dest $Version $online $tx
        Invoke-SgHelper (Join-Path $Dest "$Version\Install64.exe") '-i' 30
        Assert-SgRegistration
        Enable-SgRepairProfile
        Assert-SgRegistration
        Assert-SgFiles $items
        Complete-SgTransaction $tx
    } catch {
        $failure=$_.Exception.Message
        try { Undo-SgTransaction $tx } catch { throw ($failure+' / '+$_.Exception.Message) }
        throw $failure
    }
}

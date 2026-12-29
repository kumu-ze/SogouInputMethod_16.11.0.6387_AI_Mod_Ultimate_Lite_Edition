# 旧向导可能已经注销输入服务，但它自身仍映射着 IME 和 Resource.dll。
# 继续卸载只处理文件。不会重复注销、改联网策略或再次执行上次的资料清理。
# 旧单文件测试包的清单没有独立核心，只接受已知卸载脚本摘要。测试会与 Rust 清单逐项对照。
function Get-SgRemovalIdentity([string]$Version) {
    switch ($Version) {
        '16.11.0.6387' {
            return @{
                ToolHash = '220F278258F8EE0ED416E052E993665098D89F28652F3567224F5ABDF399D7FF'
                ResourceHash = '901E0C3E3F1EFE5528E9A465E76E8FCCC4896EEAC72F878B7FC5F5A8B7A6BC08'
                LegacyUninstallHashes = @(
                    '4BA1B75E8F7C3D92E4F5438A435EB512F4D3EA92F25FC8E5345B2F8B2625AD7B'
                    '7936016706AC68D506B1881355D51C6D96E86554FA7EC6FE97E7636E5F3E6D83'
                )
            }
        }
        '11.0.0.4909' {
            return @{
                ToolHash = 'DB5963ED656447708F3CD4E60CCD3E67239CEF8BC92FA87BA28055424B4741EE'
                ResourceHash = 'AE98B8A205AF19C6F23265A286834AA67521496411EDBAAEF2306A2A8554CB81'
                LegacyUninstallHashes = @(
                    'CD8A82575FC8EA90B951089EE8DCD3EF4874E31C512094C49BAF7B08BA986694'
                    '55ACA29F24A0A7A1F889B36D959F47E9C1C74B776EAEFBFB056CC07FB0938009'
                )
            }
        }
        default { throw '无法确认清单中的输入法版本。' }
    }
}

# 注销后注册表里不再有安装位置。Rust 会保留每批安装的 committed.json，
# 它只用于找回目录。能否重试仍由实际卸载清单、输入服务状态和 Rust 预览决定。
function Get-SgInstallHistory([string]$Version) {
    $ErrorActionPreference = 'Stop'
    $root = Assert-SgLocalFile (Get-SgStateRoot)
    if (![IO.Directory]::Exists($root)) { return }
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    foreach ($batch in Get-ChildItem -LiteralPath $root -Directory -Force) {
        if ($batch.Name -notmatch '^[0-9a-f]{32}$' -or
            ($batch.Attributes -band [IO.FileAttributes]::ReparsePoint)) { continue }
        try {
            # 只读取直接子目录里的提交记录，忽略回滚记录、运行中的事务和备份内容。
            $path = Assert-SgLocalFile (Join-Path $batch.FullName 'committed.json')
            if (![IO.File]::Exists($path)) { continue }
            $file = [IO.FileInfo]::new($path)
            if ($file.Length -gt 8KB) { continue }
            $info = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($path))
            if ($info -is [array] -or $info.Id -ne $batch.Name -or $info.Version -ne $Version -or
                $info.Sid -isnot [string] -or $info.Sid -notmatch '^S-1-[0-9-]+$' -or
                $info.Target -isnot [string] -or $info.Target -notmatch '^[a-z]:\\' -or
                $info.Target.Contains('/')) { continue }
            # 不访问网络映射或可移动磁盘。失效盘符和链接不能成为自动选择的目标。
            $drive = [IO.DriveInfo]::new($info.Target.Substring(0,1))
            if ($drive.DriveType -ne 'Fixed' -or !$drive.IsReady) { continue }
            $directory = Get-SgKnownDirectory $info.Target
            if ($directory -ne $info.Target -or [IO.File]::Exists($directory) -or
                ![IO.Directory]::Exists([IO.Path]::GetDirectoryName($directory))) { continue }
            [pscustomobject]@{
                Directory = $directory
                Time = $file.LastWriteTimeUtc
                CurrentUser = $info.Sid -eq $sid
            }
        } catch {
            # 过期或损坏的历史记录不参与选址，不能阻止检查其他批次。
            continue
        }
    }
}

function Read-SgRemovalRecord([string]$Directory, [string]$Version) {
    $ErrorActionPreference = 'Stop'
    $dir = Get-SgKnownDirectory $Directory
    $file = Assert-SgLocalFile (Join-Path $dir 'SGAI-files.json')
    if (![IO.File]::Exists($file)) { return }
    if ((Get-Item -LiteralPath $file -Force).Length -gt 1MB) { throw '卸载清单过大。' }
    $digest = Get-SgDigest $file
    $record = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($file))
    if ($record.Location -ne $dir -or $record.Version -ne $Version -or !$record.Items) {
        throw '残留清单与安装位置或版本不符，请使用原版本的安装包核对。'
    }
    $hashes = @{}
    foreach ($item in $record.Items) {
        $name = [string]$item.Name
        if (!$name -or $name -match '(^\\|[:/]|\\\\)' -or $hashes.ContainsKey($name) -or
            $item.Hash -isnot [string] -or $item.Hash -notmatch '^[a-f0-9]{64}$') {
            throw '卸载清单包含无效路径、重复项或错误摘要。'
        }
        # 即使该文件已经移除，也要检查路径中的父级链接和越界引用。
        [void](Assert-SgLocalFile (Join-Path $dir $name))
        $hashes[$name] = $item.Hash
    }
    $identity = Get-SgRemovalIdentity $Version
    if ($hashes["$Version\SGTool.exe"] -ne $identity.ToolHash -or
        $hashes["$Version\Resource.dll"] -ne $identity.ResourceHash -or
        $hashes['apply_reg.ps1'] -ne $script:SgScriptHashes['apply_reg.ps1'] -or
        !$hashes['uninstall.ps1'] -or
        (!$hashes['sg-r4-core.exe'] -and $hashes['uninstall.ps1'] -notin $identity.LegacyUninstallHashes) -or
        (Get-SgDigest $file) -ne $digest) {
        throw '清单与内置版本不一致或正在变化，已停止清理。'
    }
    # 仅向维护页提供仍存在的文件名。真正的预览和执行都由 Rust 重新读取原始清单。
    $present = @(
        foreach ($name in $hashes.Keys | Sort-Object) {
            if ($name -notmatch '\.(scel|ssf|bak|txt)$' -and [IO.File]::Exists((Join-Path $dir $name))) { $name }
        }
        foreach ($arch in 'System32','SysWOW64') {
            foreach ($name in 'SogouTSF.ime','SogouPY.ime','IME\SogouPY\SogouImeBroker.exe','IME\SogouPY\SogouWin10Setup.exe') {
                if ([IO.File]::Exists((Join-Path $env:SystemRoot "$arch\$name"))) { "$arch\$name" }
            }
        }
    )
    return [pscustomobject]@{ Path=$file; Digest=$digest; Directory=$dir; Version=$Version; Present=$present }
}

# 重新核实系统已停用这套输入法。仅缺少卸载注册项不能证明文件已无人使用。
function Assert-SgDetached {
    $ErrorActionPreference = 'Stop'
    Assert-SgQueueClear
    if (Get-SgLegacyRust) { throw '仍有旧版 Rust 安装记录，请使用原工具核对。' }
    if (Test-Path -LiteralPath (Join-Path (Get-SgStateRoot) 'active.json')) {
        throw '有未完成的安装，请先恢复中断。'
    }
    $inputServiceClsid = '{E7EA138E-69F8-11D7-A6EA-00065B844310}'
    foreach ($view in 'Registry64','Registry32') {
        $hklm = [Microsoft.Win32.RegistryKey]::OpenBaseKey('LocalMachine', $view)
        try {
            foreach ($name in 'SogouInput','Microsoft\Windows\CurrentVersion\Uninstall\Sogou Input',
                "Classes\CLSID\$inputServiceClsid","Microsoft\CTF\TIP\$inputServiceClsid") {
                $key = $hklm.OpenSubKey("SOFTWARE\$name")
                if ($key) {
                    $key.Dispose()
                    throw '仍有搜狗安装或输入服务登记，已停止文件清理。'
                }
            }
        } finally { $hklm.Dispose() }
    }
    foreach ($language in Get-WinUserLanguageList -ErrorAction Stop) {
        if ($language.InputMethodTips -match [regex]::Escape($inputServiceClsid)) {
            throw '键盘列表中仍有搜狗，请先核对当前输入法。'
        }
    }
}

function Get-SgRetryPlan($Record) {
    $ErrorActionPreference = 'Stop'
    Assert-SgDetached
    $target = @{ Directory=$Record.Directory; Version=$Record.Version }
    $plan = Invoke-SgCore $null @{ Op='PlanRemoval'; Target=$target; Registered=$false }
    if (!$plan.Token -or $plan.Preview.Digest -ne $Record.Digest) { throw '清单已变化，请重新检测。' }
    return $plan
}

function Invoke-SgRetryPlan($Record, $Plan) {
    $ErrorActionPreference = 'Stop'
    Assert-SgDetached
    if (!$Plan.Token -or $Plan.Preview.Digest -ne $Record.Digest) { throw '请重新核对清单。' }
    $target = @{ Directory=$Record.Directory; Version=$Record.Version }
    return Invoke-SgCore $null @{
        Op='RemoveFiles'; Target=$target; Digest=$Record.Digest; Token=$Plan.Token
    }
}

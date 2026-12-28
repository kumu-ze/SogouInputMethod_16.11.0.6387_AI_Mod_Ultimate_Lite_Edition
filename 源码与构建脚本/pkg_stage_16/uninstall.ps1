# ============================================================
#  搜狗输入法 16.11.0.6387 AI魔改精简版 — 卸载器
#  在管理员 PowerShell 里运行：
#    powershell -ExecutionPolicy Bypass -File .\uninstall.ps1
#  默认核对当前精简版的登记目录，-Dest 只能指定相同位置。
#  默认保留个人资料。仅由安装器的清除确认交互传入本次已确认的目录和版本。
# ============================================================
#Requires -RunAsAdministrator
param([string]$Dest, [switch]$Quiet, [switch]$PurgeData, [string]$ConfirmedTarget, [switch]$FromWizard)
$ErrorActionPreference = 'Continue'
$currentVersion=(Get-ItemProperty 'HKLM:\SOFTWARE\WOW6432Node\SogouInput' -ErrorAction SilentlyContinue).Version
if($currentVersion -and $currentVersion -ne '16.11.0.6387'){throw '本机已切换版本，请使用当前版本的卸载程序。'}

Write-Host '即将卸载搜狗输入法 16.11 AI魔改精简版（程序、系统文件、注册表、防火墙规则、hosts 断网块）。'
if($PurgeData){
    if(!$Quiet -or !$Dest -or !$ConfirmedTarget){throw '清除资料须在安装器里勾选并确认。'}
    Write-Host '已确认清除当前用户和本输入法的共享资料。'
}else{Write-Host '保留本地资料，另存 Skins 下的 .ssf。卸载后请核对默认输入法。'}
if (-not $Quiet) {
    $ans = Read-Host '继续？(y/n)'
    if ($ans -notmatch '^[Yy]') { exit 0 }
}

function Get-SgLocalPath([string]$Path){
    if($Path -notmatch '^[A-Za-z]:\\' -or $Path.Substring(2) -match '[:*?\[\]]|[. ](?:\\|$)'){throw '目录格式不受支持。'}
    $full=[IO.Path]::GetFullPath($Path).TrimEnd('\')
    if($full.Length -lt 4){throw '不能选择根目录。'}
    for($node=$full;$node -and $node.Length -gt 3;$node=[IO.Path]::GetDirectoryName($node)){
        try{if([IO.File]::GetAttributes($node) -band [IO.FileAttributes]::ReparsePoint){throw "目录包含链接，已保留原文件。$node"}}
        catch [IO.DirectoryNotFoundException]{}catch [IO.FileNotFoundException]{}
    }
    return $full
}
function Get-SgCefManifest {
    return @{
        'SG1.0.0.10.dll'='601D5D07D10CA401736FF468FE36ABBF4FB596ED6B498D89BCEFE7B1CF5DB348'
        'SGMiniBrowserHelperHost.dll'='601D5D07D10CA401736FF468FE36ABBF4FB596ED6B498D89BCEFE7B1CF5DB348'
        'SGMiniBrowserHelperHost1.0.0.10.dll'='601D5D07D10CA401736FF468FE36ABBF4FB596ED6B498D89BCEFE7B1CF5DB348'
        'cef.pak'='F7C12B789CD28AD0879B848CC31CF91AFCF4FB6CC27D6F26CB0311A3782CFECC'
        'chrome_elf.dll'='4C4667303BB292633CFDFEE58EB2386287893844A292189BFD94BDF862684EC9'
        'icudtl.dat'='594637E10B8F5C97157413528F0CBF5BC65B4AB9E79F5FA34FE268092655EC57'
        'libcef.dll'='942E638C91A4AF33723E46138080FF34476BDF0DBCF31A3CDECE29027693A6FB'
        'locales\en-US.pak'='77062A07B1F242A19E8B917C5FC6D34F7B9BA294BA014143983475CC5189994A'
        'locales\zh-CN.pak'='4EEF78CB12CFB5385DB3F1DEC7252DA7670D3A0D9A860517CB1EA66B2C7C7696'
        'natives_blob.bin'='1CAE202ADA016CF455ABF69D583524A1D37A1371AD4EFDFAC4BAED07C6402BDD'
        'snapshot_blob.bin'='D1E85849C44DF27A0BBD4A05A795125AE29799830BEEBF600B6C800C9E07DDFE'
        'v8_context_snapshot.bin'='A286E620BDFB4487A0F38FEC7FD4858CA8ADE90DBA28C3A67F4BC7FEF6CA7D16'
    }
}
# Only product-specific roots. Walk one level at a time; never follow a junction.
function Remove-SgDataTree([string]$Root){
    $ErrorActionPreference='Stop'
    $rootPath=Get-SgLocalPath $Root
    if([IO.Path]::GetFileName($rootPath) -notin 'SogouPY','SogouPY.users','SogouPenSgim','SogouCloudLite','SogouInput','Skins','AllSkin','UserData'){throw '拒绝清理非搜狗数据目录。'}
    if(![IO.Directory]::Exists($rootPath)){return}
    $stack=New-Object 'System.Collections.Generic.Stack[string]'
    $dirs=New-Object 'System.Collections.Generic.Stack[string]'
    $stack.Push($rootPath)
    while($stack.Count){
        $dir=Get-SgLocalPath $stack.Pop()
        $dirs.Push($dir)
        foreach($item in Get-ChildItem -LiteralPath $dir -Force -ErrorAction Stop){
            if(!$item.FullName.StartsWith(($rootPath+'\'),[StringComparison]::OrdinalIgnoreCase)){throw '路径超出数据目录'}
            if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){Write-Warning ('跳过目录链接 '+$item.FullName);continue}
            $path=Get-SgLocalPath $item.FullName
            if($item.PSIsContainer){$stack.Push($path);continue}
            try{[IO.File]::Delete($path)}catch{Write-Warning ('未移除 '+$path+' '+$_.Exception.Message)}
        }
    }
    while($dirs.Count){
        $dir=Get-SgLocalPath $dirs.Pop()
        try{[IO.Directory]::Delete($dir,$false)}catch{Write-Warning ('仍有内容或被占用 '+$dir)}
    }
    if(![IO.Directory]::Exists($rootPath)){Write-Host ('已移除数据目录 '+$rootPath)}
}
function Remove-SgPersonalData([string]$Target,[string]$Version){
    $ErrorActionPreference='Stop'
    $profile=[Environment]::GetFolderPath('UserProfile')
    $shared=[Environment]::GetFolderPath('CommonApplicationData')
    $roaming=[Environment]::GetFolderPath('ApplicationData')
    $local=[Environment]::GetFolderPath('LocalApplicationData')
    if(!$profile -or !$shared -or !$roaming -or !$local){throw '无法核对当前用户数据位置'}
    $paths=@("$profile\AppData\LocalLow\SogouPY","$profile\AppData\LocalLow\SogouPY.users",
        "$roaming\SogouPenSgim","$local\SogouCloudLite","$local\SogouPY","$roaming\SogouPY",
        "$shared\SogouInput","$shared\SGAIInstall\Backup\Skins",
        "$Target\Skins","$Target\AllSkin","$Target\UserData",
        "$Target\$Version\Skins","$Target\$Version\AllSkin","$Target\$Version\UserData")
    foreach($path in $paths){
        try{Remove-SgDataTree $path}catch{Write-Warning ('数据目录未清理 '+$path+' '+$_.Exception.Message)}
    }
    foreach($key in 'SogouInput','SogouInput.ppup','SogouInput.store.user','SogouInput.tc','SogouInput.user','SogouImeWKInput.store.user'){
        try{
            $reg="HKCU:\Software\$key"
            if(Test-Path -LiteralPath $reg){Remove-Item -LiteralPath $reg -Recurse -Force -ErrorAction Stop;Write-Host ('已移除当前用户配置 '+$key)}
        }catch{Write-Warning ('未移除用户设置 '+$key+' '+$_.Exception.Message)}
    }
    # Shared CEF files may also be used by a different product. Only remove the exact bundled files.
    $cef=Join-Path $shared 'SGAIAssistant\Browser'
    $refs=Get-SgCefManifest
    foreach($rel in $refs.Keys){
        try{
            $path=Get-SgLocalPath (Join-Path $cef $rel)
            if(![IO.File]::Exists($path)){continue}
            if((Get-FileHash -LiteralPath $path).Hash -ne $refs[$rel]){Write-Warning ('保留未知运行库 '+$path);continue}
            [IO.File]::Delete($path)
        }catch{Write-Warning ('未移除运行库 '+$rel)}
    }
    foreach($dir in "$cef\locales",$cef,"$Target\$Version",$Target){
        try{$path=Get-SgLocalPath $dir;if([IO.Directory]::Exists($path)){[IO.Directory]::Delete($path,$false)}}catch{}
    }
}

function Save-SgLocalSkins([string]$Target){
    $ErrorActionPreference='Stop'
    $src=Get-SgLocalPath (Join-Path $Target 'Skins')
    if(![IO.Directory]::Exists($src)){return}
    $out=Get-SgLocalPath (Join-Path $env:ProgramData ('SGAIInstall\Backup\Skins\'+[guid]::NewGuid().ToString('N')))
    $folders=New-Object 'System.Collections.Generic.Stack[string]'
    $folders.Push($src)
    while($folders.Count){
        $path=$folders.Pop()
        foreach($item in Get-ChildItem -LiteralPath $path -Force){
            if($item.Attributes -band [IO.FileAttributes]::ReparsePoint){Write-Warning '已跳过链接并保留原内容。';continue}
            if($item.PSIsContainer){$folders.Push($item.FullName);continue}
            if($item.Extension -ne '.ssf'){continue}
            $dst=Get-SgLocalPath (Join-Path $out $item.FullName.Substring($src.Length+1))
            [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($dst))
            [IO.File]::Copy($item.FullName,$dst,$false)
            if((Get-FileHash -LiteralPath $item.FullName).Hash -ne (Get-FileHash -LiteralPath $dst).Hash){throw '皮肤校验失败，已停止，保留原文件。'}
        }
    }
    if([IO.Directory]::Exists($out)){return $out}
}
function Get-SgRemovalRoot([string]$Requested,[string]$Version){
    $ErrorActionPreference='Stop'
    $key=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\SogouInput'
    $un=Get-ItemProperty -LiteralPath 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Sogou Input'
    $dir=Get-SgLocalPath $key.'(default)'
    if($key.Version -ne $Version -or $un.InstallLocation.TrimEnd('\') -ne $dir -or $un.UninstallString -notmatch '\\uninstall\.ps1"?$' -or [IO.Path]::GetFileName($dir) -ne 'SogouInput'){throw '未能核对当前精简版的登记信息，请重新检测。'}
    $command=[string]$un.UninstallString
    $scriptPath=Join-Path $dir 'uninstall.ps1'
    if(!$command.EndsWith(('"'+$scriptPath+'"'),[StringComparison]::OrdinalIgnoreCase) -and !$command.EndsWith((' '+$scriptPath),[StringComparison]::OrdinalIgnoreCase)){throw '卸载命令指向其他目录。请先核对本机安装记录。'}
    foreach($ban in @($env:SystemRoot,$env:ProgramData,(Join-Path $env:USERPROFILE 'AppData'))){
        if($dir.StartsWith(($ban.TrimEnd('\')+'\'),[StringComparison]::OrdinalIgnoreCase)){throw '受保护的目录不能卸载。'}
    }
    if($Requested -and (Get-SgLocalPath $Requested) -ne $dir){throw '指定目录与当前安装记录不一致。'}
    return $dir
}
function Remove-SgRecordedFiles([string]$Target,[string]$Version,[switch]$CheckOnly){
    $ErrorActionPreference='Stop'
    $dir=Get-SgLocalPath $Target
    if([IO.Path]::GetFileName($dir) -ne 'SogouInput' -or $Version -notin '11.0.0.4909','16.11.0.6387'){throw '只允许清理已登记版本的 SogouInput 专用目录。'}
    $file=Get-SgLocalPath (Join-Path $dir 'SGAI-files.json')
    if(![IO.File]::Exists($file)){throw '没有找到文件清单，已停止卸载。请先核对安装记录。'}
    $record=[IO.File]::ReadAllText($file)|ConvertFrom-Json
    if($record.Version -ne $Version -or $record.Location -ne $dir -or !$record.Items){throw '清单与安装位置不匹配，保留原文件。'}
    $remove=@()
    $parents=New-Object 'System.Collections.Generic.HashSet[string]'
    foreach($it in $record.Items){
        $r=[string]$it.Name
        if(!$r -or $r -match '(^\\|[:/]|(?:^|\\)\.\.?(?:\\|$))' -or $it.Hash -notmatch '^[A-Fa-f0-9]{64}$'){throw '清单信息不完整。'}
        if($r -notin 'apply_reg.ps1','uninstall.ps1','undo_install.ps1','皮肤目录（C盘皮肤列表）.lnk',('Setup_'+($Version.Split('.')[0..1] -join '.')+'.exe') -and
            !$r.StartsWith(($Version+'\'),[StringComparison]::OrdinalIgnoreCase) -and $r -notmatch '^(?:Components\\HandInput\\1\.1\.0\.3449\\[^\\]+|SogouExe\\(?:SogouExe\.exe|SogouSvc\.exe|HWSignatureEx\.dll))$'){throw '清单超出本版目录，保留原文件。'}
        if($r -match '\.(ssf|scel|txt|bak)$' -or $r -match '\\(AllSkin|Skins|UserData)\\'){continue}
        $dst=Get-SgLocalPath (Join-Path $dir $r)
        if(!$dst.StartsWith(($dir+'\'),[StringComparison]::OrdinalIgnoreCase)){throw '文件不属于本目录。'}
        if([IO.File]::Exists($dst)){$remove+=[pscustomobject]@{Path=$dst;Hash=$it.Hash}}
    }
    if($CheckOnly){return}
    $failed=0
    foreach($it in $remove){
        try{
            $path=Get-SgLocalPath $it.Path
            if((Get-FileHash -LiteralPath $path).Hash -ne $it.Hash){Write-Host ('保留已变更文件 '+$path);continue}
            if((Get-Item -LiteralPath $path -Force).IsReadOnly){Set-ItemProperty -LiteralPath $path -Name IsReadOnly -Value $false}
            [IO.File]::Delete($path)
            for($parent=[IO.Path]::GetDirectoryName($path);$parent -and $parent.Length -gt $dir.Length;$parent=[IO.Path]::GetDirectoryName($parent)){[void]$parents.Add($parent)}
        }catch{$failed++;Write-Warning ('未移除 '+$it.Path)}
    }
    if($failed){Write-Warning '部分程序仍被占用，保留清单。'}else{[IO.File]::Delete($file)}
    foreach($p in $parents|Sort-Object Length -Descending){try{[IO.Directory]::Delete($p,$false)}catch{}}
    try{[IO.Directory]::Delete($dir,$false)}catch{Write-Host '保留个人资料、变更项或未列入清单的文件。'}
}
function Remove-SgMenuLinks([string]$Target,[string]$Version){
    $sm=Join-Path ([Environment]::GetFolderPath('CommonStartMenu')) 'Programs\搜狗输入法'
    if(![IO.Directory]::Exists($sm)){return}
    $shell=New-Object -ComObject WScript.Shell
    foreach($name in '设置.lnk','登录云同步.lnk','手写输入.lnk','搜狗富输入 · 颜文字与符号.lnk'){
        $path=Get-SgLocalPath (Join-Path $sm $name)
        if(![IO.File]::Exists($path)){continue}
        $to=$shell.CreateShortcut($path).TargetPath
        if($name -eq '搜狗富输入 · 颜文字与符号.lnk'){
            if($to -eq "$Target\$Version\RichInput\SgDaily.html"){[IO.File]::Delete($path)}
            continue
        }
        if($to -in @("$Target\$Version\SGMyInput.exe","$Target\$Version\SGTool.exe","$Target\Components\HandInput\1.1.0.3449\handinput.exe")){[IO.File]::Delete($path)}
    }
    try{[IO.Directory]::Delete($sm,$false)}catch{}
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

function Get-SgSystemHashes {
    # R4 full and lite share these files. The broker is shipped once, then copied to both locations.
    return @{
        'SysWOW64\IME\SogouPY\SogouImeBroker.exe'='aa0f1c80f670a6f704523b84f7b7635c8626c4a43462c1a89e07c524996e63fe'
        'SysWOW64\IME\SogouPY\SogouWin10Setup.exe'='1e9b6145c4e7cacbc7cf19180a8e26d712e1c3413591ee7d6e5c8cf9cdccb4a5'
        'SysWOW64\SogouPY.ime'='9c129d070fed4f9660cfea25400deb503b9f0588b7540d768ad576bb6781a8ad'
        'SysWOW64\SogouTSF.ime'='d371a8021eaa12f5016a398b8303016aced4ddc4bc865bfdfaedff3b8f9d8b91'
        'System32\IME\SogouPY\SogouImeBroker.exe'='aa0f1c80f670a6f704523b84f7b7635c8626c4a43462c1a89e07c524996e63fe'
        'System32\IME\SogouPY\SogouWin10Setup.exe'='1e9b6145c4e7cacbc7cf19180a8e26d712e1c3413591ee7d6e5c8cf9cdccb4a5'
        'System32\SogouPY.ime'='54c105315e8e64553b7910d0b39267fc009d78d61621b9037a2bfac5c0ff8534'
        'System32\SogouTSF.ime'='d2402c3020c2b921e8858b0bbe5ec22cd4ea48c33e21f2c3ccb7848f4b52177b'
    }
}

function Remove-SgSystemFiles([string]$Windows) {
    $ErrorActionPreference='Stop'
    $hashes=Get-SgSystemHashes
    foreach($rel in $hashes.Keys){
        $path=Get-SgLocalPath (Join-Path $Windows $rel)
        if(![IO.File]::Exists($path)){continue}
        try{
            if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $hashes[$rel]){
                Write-Warning "保留已更改的系统文件 $path"
                continue
            }
            [IO.File]::Delete($path)
        }catch{Write-Warning "文件被占用或无法核对，已保留 $path"}
    }
}

if(![Environment]::Is64BitProcess){throw '请从 64 位 Windows PowerShell 运行卸载。'}
$gate=$null
try {
    if(!$FromWizard){
        $created=$false
        $gate=[Threading.Mutex]::new($false,'Global\SogouLite.SGAI.Setup.v7',[ref]$created)
        if(!$created){throw '安装器或维护工具已打开。'}
    }
    $state=Get-SgLocalPath (Join-Path ([Environment]::GetFolderPath('ProgramFiles')) 'SogouAI.InstallState\active.json')
    if([IO.File]::Exists($state)){throw '请先在安装向导中恢复上次中断的安装。'}
    Assert-SgQueueClear
$sgVersion='16.11.0.6387'
$sgDir=Get-SgRemovalRoot $Dest $sgVersion
if($PurgeData){
    if($ConfirmedTarget -ne ($sgVersion+'|'+$sgDir+'|'+[Security.Principal.WindowsIdentity]::GetCurrent().User.Value) -or
        ![IO.File]::Exists((Get-SgLocalPath (Join-Path $sgDir 'SGAI-files.json')))){throw '卸载目标或当前用户已变化，未清除资料。'}
}
Write-Host '[1/7] 核对安装记录、清单和资料保留选项。'
Remove-SgRecordedFiles $sgDir $sgVersion -CheckOnly
$skinBackup=if(!$PurgeData){Save-SgLocalSkins $sgDir}
if($skinBackup){Write-Host ('皮肤备份已核对 '+$skinBackup)}
$instDirs=@($sgDir)
$InstallDir=$sgDir

Write-Host '[2/7] 关闭本版输入法并移除键盘登记。'
$procs = 'SGTool','SGMyInput','SogouCloud','userNetSchedule','SogouImeBroker','SogouImeRepair',
         'SGKaomoji','SogouExe','SogouSvc','PinyinUp','SGDownload','crashrpt','SogouComMgr',
         'SGSmartAssistant','SGWebRender','screencapture','SogouToolkits','handinput','SogouWin10Setup'
$sgSession=[Diagnostics.Process]::GetCurrentProcess().SessionId
Get-Process -Name $procs -ErrorAction SilentlyContinue | Where-Object {
    $_.SessionId -eq $sgSession -and $_.Path -and ($_.Path.StartsWith($sgDir+'\',[StringComparison]::OrdinalIgnoreCase) -or
    $_.Path -in @("$env:SystemRoot\System32\IME\SogouPY\SogouImeBroker.exe","$env:SystemRoot\SysWOW64\IME\SogouPY\SogouImeBroker.exe") -or
    ($_.Name -eq 'ctfmon' -and $_.SessionId -eq $sgSession))
} | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Seconds 1

# ---- 1b. 从当前用户输入法列表移除（InputMethodTips 是只读属性，必须走集合 Remove）----
try {
    $list = Get-WinUserLanguageList -ErrorAction Stop
    $changed = $false
    foreach ($lg in $list) {
        $tips = $lg.InputMethodTips
        for ($i = $tips.Count - 1; $i -ge 0; $i--) {
            if ($tips[$i] -eq '0804:{E7EA138E-69F8-11D7-A6EA-00065B844310}{E7EA138F-69F8-11D7-A6EA-00065B844311}') { $tips.Remove($tips[$i]); $changed = $true }
        }
    }
    if ($changed) { Set-WinUserLanguageList $list -Force -ErrorAction Stop; Write-Host '已从输入法列表移除搜狗。' }
} catch { Write-Host ('  输入法列表处理失败：' + $_.Exception.Message) -ForegroundColor Yellow }

# ---- 3. 系统 IME 还原：有备份还原备份；无备份（全新安装）删除我们装的文件 ----
Write-Host '[3/7] 仅移除与本版 R4 摘要一致的系统文件。'
Remove-SgSystemFiles $env:SystemRoot

Write-Host '[4/7] 清理本版的输入法登记和快捷方式。'
$keys = @(
    'HKLM:\SOFTWARE\WOW6432Node\SogouInput',
    'HKLM:\SOFTWARE\Microsoft\CTF\TIP\{E7EA138E-69F8-11D7-A6EA-00065B844310}',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\CTF\TIP\{E7EA138E-69F8-11D7-A6EA-00065B844310}',
    'HKLM:\SOFTWARE\Classes\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}',
    'HKLM:\SOFTWARE\Classes\WOW6432Node\CLSID\{E7EA138E-69F8-11D7-A6EA-00065B844310}',
    'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\Sogou Input')
foreach ($k in $keys) {
    if($k -match '\\CLSID\\'){
        $arch=if($k -match '\\WOW6432Node\\'){'SysWOW64'}else{'System32'}
        if(Test-Path -LiteralPath $k){
            try{
                $server=Get-Item -LiteralPath (Join-Path $k 'InProcServer32') -ErrorAction Stop
                try{$actual=$server.GetValue('')}finally{$server.Dispose()}
                if($actual -ne "$env:SystemRoot\$arch\SogouTSF.ime"){Write-Warning "保留不同的输入服务 $k";continue}
            }catch{Write-Warning "无法核对注册项，已保留 $k";continue}
        }
    }
    try{if(Test-Path -LiteralPath $k -ErrorAction Stop){Remove-Item -LiteralPath $k -Recurse -Force -ErrorAction Stop}}
    catch{Write-Warning ('登记项未清理 '+$k+' '+$_.Exception.Message)}
}

# Only detach the current version's exact commands, leaving unrelated defaults and verbs intact.
function Clear-SgDefault([string]$Path,[string]$Expected){
    $hive=if($Path.StartsWith('Registry::HKEY_CURRENT_USER\')){[Microsoft.Win32.Registry]::CurrentUser}else{[Microsoft.Win32.Registry]::LocalMachine}
    $key=$hive.OpenSubKey($Path.Substring($Path.IndexOf('\')+1),$true)
    if($key){try{if($key.GetValue('') -eq $Expected){$key.DeleteValue('',$false)}}finally{$key.Dispose()}}
}
function Remove-SgFormats([string]$Tool){
    foreach($pair in @(
        @{Ext='.scel';Id='SogouCellDict';Args='--appid=scdreg -add "%1"'},
        @{Ext='.ssf';Id='SogouSkinFile';Args='--appid=skinreg -install "%1" -q -nonotify'}
    )){
        foreach($scope in 'HKEY_CURRENT_USER','HKEY_LOCAL_MACHINE'){
            $root="Registry::$scope\Software\Classes"
            $base="$root\$($pair.Id)"
            $open="$base\Shell\Open\Command"
            $key=Get-Item -LiteralPath $open -ErrorAction SilentlyContinue
            if(!$key -or $key.GetValue('') -ne ('"'+$Tool+'" '+$pair.Args)){continue}
            try{
                $key=Get-Item -LiteralPath $open -ErrorAction Stop
                if($key.GetValue('') -ne ('"'+$Tool+'" '+$pair.Args)){continue}
                Clear-SgDefault $open ('"'+$Tool+'" '+$pair.Args)
                if($scope -eq 'HKEY_LOCAL_MACHINE'){
                    $ext="$root\$($pair.Ext)"
                    $k=Get-Item -LiteralPath $ext -ErrorAction SilentlyContinue
                    if($k -and $k.GetValue('') -eq $pair.Id){Clear-SgDefault $ext $pair.Id}
                    $icon=Get-Item -LiteralPath "$base\DefaultIcon" -ErrorAction SilentlyContinue
                    if($icon -and $icon.GetValue('') -in @(('"'+$Tool+'",-128'), ('"'+$Tool+'",-264'))){Clear-SgDefault "$base\DefaultIcon" $icon.GetValue('')}
                }
            }catch{Write-Warning ('文件关联未清理 '+$pair.Ext+' '+$_.Exception.Message)}
        }
    }
}
Remove-SgFormats (Join-Path $sgDir "$sgVersion\SGTool.exe")
try{
    if(!('SgAssocNotify' -as [type])){Add-Type -TypeDefinition 'using System;using System.Runtime.InteropServices; public class SgAssocNotify{[DllImport("shell32.dll")]public static extern void SHChangeNotify(int a,int b,IntPtr c,IntPtr d);}' -ErrorAction Stop}
    [SgAssocNotify]::SHChangeNotify(0x8000000,0,[intptr]::Zero,[intptr]::Zero)
}catch{Write-Warning '请重新打开资源管理器刷新文件关联。'}
# 4b. 经典 IMM32 布局（ImmInstallIME 注册的 E0xx0804）：按 ImeFile 匹配删，
#     再清 HKCU/HKLM Preload 与 Substitutes 里对它的引用
try {
    $layoutsRoot = 'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Keyboard Layouts'
    $ourLayouts = @()
    Get-ChildItem $layoutsRoot -ErrorAction SilentlyContinue | ForEach-Object {
        $p = Get-ItemProperty $_.PSPath -ErrorAction SilentlyContinue
        if ($p.'Ime File' -match '(?i)^SogouPY\.ime$' -or $p.'ImeFile' -match '(?i)^SogouPY\.ime$') {
            $ourLayouts += $_.PSChildName
            Remove-Item $_.PSPath -Recurse -Force -ErrorAction SilentlyContinue
            Write-Host ('  已移除键盘布局：' + $_.PSChildName)
        }
    }
    foreach ($lk in 'Registry::HKEY_CURRENT_USER\Keyboard Layout\Preload',
                    'Registry::HKEY_LOCAL_MACHINE\SYSTEM\CurrentControlSet\Control\Keyboard Layout\Preload') {
        $lp = Get-ItemProperty $lk -ErrorAction SilentlyContinue
        if ($lp) {
            $lp.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' -and ($ourLayouts -contains $_.Value) } | ForEach-Object {
                Remove-ItemProperty $lk -Name $_.Name -ErrorAction SilentlyContinue
            }
        }
    }
    $subKey = 'Registry::HKEY_CURRENT_USER\Keyboard Layout\Substitutes'
    $sp = Get-ItemProperty $subKey -ErrorAction SilentlyContinue
    if ($sp) {
        $sp.PSObject.Properties | Where-Object { $_.Name -notmatch '^PS' -and (($ourLayouts -contains $_.Name) -or ($ourLayouts -contains $_.Value)) } | ForEach-Object {
            Remove-ItemProperty $subKey -Name $_.Name -ErrorAction SilentlyContinue
        }
    }
} catch { Write-Host ('  [提示] 键盘布局清理失败：' + $_.Exception.Message) -ForegroundColor Yellow }

Write-Host '[5/7] 移除本版防火墙规则和 hosts 条目。'
function Get-SogouKnownPrograms([string]$base){
    $known=@{}
    # A missing program at a fixed download/update path still gets a persistent
    # block. The policy never targets a filename globally or another browser.
    foreach($ver in '11.0.0.4909','16.11.0.6387'){
        $dir=Join-Path $base $ver
        foreach($n in 'SGTool','SGMyInput','SGWebRender','SogouCloud','userNetSchedule','SGKaomoji',
            'Install64','SogouImeRepair','PinyinUp','SGDownload','SGBizLauncher','SogouComMgr','SGSmartAssistant',
            'SogouSmartAssistant','SGMedalLoader','SogouToolkits','SGWizard','SGIGuideHelper','sgfeedbackhelper','crashrpt',
            'screencapture','Install_ARM','Install64_ARM','SogouCloud_1','SkinBox'){
            $known[(Join-Path $dir ($n+'.exe'))]=$n -in 'SGTool','SogouCloud','PinyinUp','SGDownload','SogouComMgr' -or
                ($ver -eq '16.11.0.6387' -and $n -in 'SGBizLauncher','SGMyInput','SGWebRender','userNetSchedule','SogouCloud_1','SGSmartAssistant')
        }
        foreach($arch in 'x64','x86'){
            foreach($n in 'crashpad_handler','crashpad_handler_extension'){$known[(Join-Path $dir "bugly\$arch\$n.exe")]=$false}
        }
    }
    foreach($rel in 'SogouExe\SogouExe.exe','SogouExe\SogouSvc.exe','Components\SogouComMgr.exe',
        'Components\SGDownload.exe','Components\PinyinUp.exe','Components\SGBizLauncher.exe','Components\SGSmartAssistant.exe',
        'Components\SGRender\1.1.0.2778\SGWebRender.exe'){
        $known[(Join-Path $base $rel)]=$true
    }
    foreach($rel in 'Components\HandInput\1.1.0.3449\handinput.exe','Components\crashrpt.exe',
        'SGDownload.exe','PinyinUp.exe','SogouComMgr.exe','SGBizLauncher.exe','SGSmartAssistant.exe',
        'Components\SGRender\1.1.0.2778\SGRender.exe','Components\isgpet\1.0.2.3454\isgpet.exe',
        'Components\isgpet\1.0.2.3463\isgpet.exe'){
        $known[(Join-Path $base $rel)]=$false
    }
    foreach($arch in 'System32','SysWOW64'){
        foreach($name in 'SogouImeBroker.exe','SogouWin10Setup.exe'){
            $p=Join-Path $env:SystemRoot "$arch\IME\SogouPY\$name"
            $known[$p]=$true
        }
    }
    return $known
}
function Get-SogouManagedNetworkRules($Plan,[string]$Store,[string]$OnlyPrefix=''){
    $ErrorActionPreference='Stop'
    $errors=@()
    $rules=@(Get-NetFirewallRule -PolicyStore $Store -DisplayName 'Sogou11AI-*','Sogou16AI-*' -ErrorAction SilentlyContinue -ErrorVariable errors)
    foreach($err in $errors){if($err.CategoryInfo.Category -ne 'ObjectNotFound'){throw $err}}
    foreach($r in $rules){
        if($r.PolicyStoreSourceType -and $r.PolicyStoreSourceType -ne 'Local'){continue}
        if($r.DisplayName -notmatch '^Sogou(11|16)AI-(Allow|Block|BlockIn|BlockOut)-([a-zA-Z0-9_]+)-[0-9]+$'){continue}
        $edition=$Matches[1];$kind=$Matches[2];$file=$Matches[3]+'.exe'
        if($OnlyPrefix -and $OnlyPrefix -ne ('Sogou'+$edition+'AI')){continue}
        $legacy=$kind -in 'Block','Allow'
        if($legacy){
            # 旧包没有分组。仅接受与旧版生成格式、动作、程序及作用域均吻合的本机规则。
            if($r.Group -or $r.Description -or $r.Name -notmatch '^\{[0-9a-f-]{36}\}$' -or
                $r.Direction -ne 'Outbound' -or $r.Action -ne $kind -or $r.Profile -ne 'Any'){continue}
            if($kind -eq 'Allow' -and $file -notin 'SGTool.exe','SGMyInput.exe','SogouCloud.exe','userNetSchedule.exe','SGWebRender.exe'){continue}
        }elseif($r.Group -ne 'SGAI.Managed.Network.v2' -or $r.Name -notmatch '^SGAI-v2-[0-9a-f]{32}$'){continue}
        $app=@(Get-NetFirewallApplicationFilter -AssociatedNetFirewallRule $r -ErrorAction Stop)
        if($app.Count -ne 1){continue}
        $p=[Environment]::ExpandEnvironmentVariables([string]$app[0].Program)
        if(!$Plan.Known.ContainsKey($p) -or [IO.Path]::GetFileName($p) -ne $file){continue}
        if($legacy -and $kind -eq 'Allow'){
            $v=if($edition -eq '11'){'11.0.0.4909'}else{'16.11.0.6387'}
            if([IO.Path]::GetFileName([IO.Path]::GetDirectoryName($p)) -ne $v -or
                ($edition -eq '11' -and $file -eq 'SGWebRender.exe')){continue}
        }
        [pscustomobject]@{Rule=$r;Path=$p;Legacy=$legacy}
    }
}
function Remove-SogouManagedNetworkRules([string]$Target,[string]$Prefix){
    $ErrorActionPreference='Stop'
    $known=Get-SogouKnownPrograms ([IO.Path]::GetFullPath($Target).TrimEnd('\'))
    $rows=@(Get-SogouManagedNetworkRules ([pscustomobject]@{Known=$known}) 'PersistentStore' $Prefix)
    foreach($entry in $rows){Remove-NetFirewallRule -InputObject $entry.Rule -ErrorAction Stop}
    return $rows.Count
}
try{
    $removedRules=Remove-SogouManagedNetworkRules $InstallDir 'Sogou16AI'
    Write-Host ("已清理本版本绑定的防火墙规则 {0} 条，保留其他规则。" -f $removedRules)
}catch{
    Write-Warning ('未能完成本包防火墙规则清理，请核对系统防火墙。'+$_.Exception.Message)
}

function Get-SogouHostsText([string]$Before,$Policy,[string]$OnlyRemove=''){
    $blockName=''
    $result=New-Object Text.StringBuilder
    foreach($line in [regex]::Split($Before,'(?<=\n)')){
        $v=$line.TrimEnd([char[]]"`r`n")
        if($v -match '^# --- (Sogou(?:11|16)AI) offline guard (BEGIN|END) ---$' -and (!$OnlyRemove -or $Matches[1] -eq $OnlyRemove)){
            if($Matches[2] -eq 'BEGIN'){
                if($blockName){throw 'hosts 中的搜狗标记重复，请检查原文件。'}
                $blockName=$Matches[1]
            }else{
                if($blockName -ne $Matches[1]){throw 'hosts 中的搜狗标记不匹配，已保留原文件。'}
                $blockName=''
            }
            continue
        }
        if($blockName -and $v -match '^127\.0\.0\.1 [a-z0-9.-]+\.(sogou\.com|sginput\.qq\.com)$'){continue}
        [void]$result.Append($line)
    }
    if($blockName){throw 'hosts 缺少搜狗结束标记，已保留原文件。'}
    if($Policy){
        if($result.Length -and $result[$result.Length-1] -ne [char]10){[void]$result.AppendLine()}
        [void]$result.AppendLine("# --- $($Policy.Prefix) offline guard BEGIN ---")
        foreach($domain in $Policy.Blocked){[void]$result.AppendLine("127.0.0.1 $domain")}
        [void]$result.AppendLine("# --- $($Policy.Prefix) offline guard END ---")
    }
    return $result.ToString()
}
function Set-SogouHosts([string]$File,$Policy,[string]$BackupFolder,[string]$OnlyRemove=''){
    $ErrorActionPreference='Stop'
    $raw=[IO.File]::ReadAllBytes($File)
    # Preserve all bytes outside the two managed sections, including BOM-less UTF-8 and ANSI.
    $enc=[Text.Encoding]::GetEncoding(28591)
    $skip=0
    if($raw.Length -ge 2 -and $raw[0] -eq 255 -and $raw[1] -eq 254){$enc=[Text.Encoding]::Unicode;$skip=2}
    elseif($raw.Length -ge 2 -and $raw[0] -eq 254 -and $raw[1] -eq 255){$enc=[Text.Encoding]::BigEndianUnicode;$skip=2}
    elseif($raw.Length -ge 3 -and $raw[0] -eq 239 -and $raw[1] -eq 187 -and $raw[2] -eq 191){$enc=[Text.UTF8Encoding]::new($true,$true);$skip=3}
    $before=$enc.GetString($raw,$skip,$raw.Length-$skip)
    $after=Get-SogouHostsText $before $Policy $OnlyRemove
    if($before -ceq $after){return}
    [void][IO.Directory]::CreateDirectory($BackupFolder)
    $id=[guid]::NewGuid().ToString('N')
    $temp=$File+'.'+$id+'.new'
    $backup=Join-Path $BackupFolder ('hosts.'+$id+'.bak')
    try{
        [IO.File]::WriteAllText($temp,$after,$enc)
        if(![Linq.Enumerable]::SequenceEqual([byte[]]$raw,[IO.File]::ReadAllBytes($File))){throw 'hosts 已被其他程序修改，请重试。'}
        [IO.File]::Replace($temp,$File,$backup)
    }finally{if([IO.File]::Exists($temp)){[IO.File]::Delete($temp)}}
}

try {
    Set-SogouHosts "$env:SystemRoot\System32\drivers\etc\hosts" $null (Join-Path $env:ProgramData 'SGAIInstall') 'Sogou16AI'
    Clear-DnsClientCache -ErrorAction SilentlyContinue
    Write-Host '已清理本版本的 hosts 标记。'
} catch { Write-Host ('hosts 清理失败 '+$_.Exception.Message) -ForegroundColor Yellow }

Write-Host '[6/7] 按清单移除本版程序，处理已确认的个人资料选项。'
Remove-SgMenuLinks $sgDir $sgVersion
Remove-SgRecordedFiles $sgDir $sgVersion
if($PurgeData){Remove-SgPersonalData $sgDir $sgVersion}

Write-Host '[7/7] 刷新 Windows 输入服务。'
Get-Process ctfmon -ErrorAction SilentlyContinue | Where-Object SessionId -eq $sgSession | Stop-Process -Force -ErrorAction SilentlyContinue
Start-Sleep -Milliseconds 800
if (!(Get-Process ctfmon -ErrorAction SilentlyContinue | Where-Object SessionId -eq $sgSession)) {
    try {Start-Process -FilePath "$env:SystemRoot\System32\ctfmon.exe" -WindowStyle Hidden -ErrorAction Stop}
    catch {Write-Warning '输入服务未启动，请保存工作并重启 Windows。'}
}

Write-Host ''
Write-Host '卸载流程结束，请核对上方提示。保存工作并重启 Windows 后再安装其他版本。' -ForegroundColor Green
if($PurgeData){Write-Host '已执行资料清理。请核对上方未移除项。'}else{Write-Host '保留个人本地词库和默认皮肤文件夹下的皮肤。'}
if (-not $Quiet) { Read-Host '按回车退出' }
} finally { if($gate){$gate.Dispose()} }

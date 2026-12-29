#Requires -Version 5.1
# Render the presentation module in isolation. No installer entry points, probes or helper tools run.
param([ValidateSet('all','11','16')][string]$Major='all',[switch]$SaveImages,[ValidateSet(0,560,600)][int]$ScreenHeight=0)
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[Windows.Forms.Application]::EnableVisualStyles()
$root=Split-Path $PSScriptRoot -Parent
$preview=Join-Path $root 'build_tmp\ui-preview'
if($SaveImages){[void][IO.Directory]::CreateDirectory($preview)}
function Save-View([string]$Name) {
    [Windows.Forms.Application]::DoEvents()
    $mainWindow.Refresh()
    if(!$SaveImages){return}
    Save-Window $mainWindow $Name
}
function Save-Window($Window, [string]$Name) {
    [Windows.Forms.Application]::DoEvents()
    if (!$SaveImages) { return }
    $bmp = [Drawing.Bitmap]::new($Window.Width,$Window.Height)
    try {
        $Window.DrawToBitmap($bmp,[Drawing.Rectangle]::new(0,0,$bmp.Width,$bmp.Height))
        # DrawToBitmap 只含客户区。四角和边缘应与页面同色，系统阴影在客户区之外。
        $paper=$mainWindow.BackColor.ToArgb()
        if ($paper -eq [Drawing.Color]::White.ToArgb() -or $paper -eq (Ink $accent).ToArgb()) {
            throw "Missing off-white background: $Name"
        }
        foreach ($x in 0,([int]($bmp.Width/2)),($bmp.Width-1)) {
            foreach ($y in 0,([int]($bmp.Height/2)),($bmp.Height-1)) {
                if ($x -and $x -ne ($bmp.Width-1) -and $y -and $y -ne ($bmp.Height-1)) { continue }
                if ($bmp.GetPixel($x,$y).ToArgb() -ne $paper) { throw "Unexpected frame on $Name ($x,$y)" }
            }
        }
        $bmp.Save((Join-Path $preview "$Name.png"),[Drawing.Imaging.ImageFormat]::Png)
    } finally { $bmp.Dispose() }
}

function Test-LogExport([string]$Sample) {
    # 用虚构的个人信息验证分享副本。只在构建目录内创建一个独立文件，不触碰用户剪贴板。
    $private=@(
        '提示  \\test-server\test-share\data\local.txt'
        '错误  账号 S-1-5-21-111-222-333-444  token=demo-secret'
        '错误  Authorization: Bearer demo-auth'
        '错误  password="demo password"  C:\Users\测试用户'
        '错误  读取 C:\Users\Demo User\Local\demo.log 失败'
    ) -join [Environment]::NewLine
    $content=$Sample+[Environment]::NewLine+$private
    $report=[SgSetup.LogReport]::new($content,$VER,$edition,'历史日志 · 最近 120 行')
    $kind=if($IsFull){'Full'}else{'Lite'}
    if ($report.SuggestedName -notlike "Sogou-R4-$VER-$kind-*.txt") { throw 'Wrong export name' }
    $file=Join-Path $root ('build_tmp\report-'+[guid]::NewGuid().ToString('N')+'.txt')
    $report.Save($file)
    try {
        $bytes=[IO.File]::ReadAllBytes($file)
        if ([BitConverter]::ToString($bytes,0,3) -ne 'EF-BB-BF') { throw 'UTF-8 BOM missing' }
        $saved=[IO.File]::ReadAllText($file)
        $issue=$report.Issue()
        foreach($text in $saved,$issue) {
            foreach($term in $VER,$edition,'Windows','历史日志','Resource.dll','读取文件失败','demo.log') {
                if (!$text.Contains($term)) { throw "Missing from exported report: $term" }
            }
            if ($text -cmatch 'Demo|测试用户|test-server|test-share|S-1-5-21|demo-secret|demo-auth|demo password') { throw 'Unmasked report data' }
        }
        if ($saved -notmatch '向导编号　[0-9a-f]{10}' -or $issue -notmatch 'Rust \d+\.\d+\.\d+') { throw 'Missing build information' }
        if (!$saved.Contains('[0/11]') -or !$saved.Contains('[2c/11]') -or !$saved.Contains('IME\搜狗输入法')) { throw 'Incomplete export' }
        if (!$issue.Contains('### 复现步骤') -or !$issue.Contains('### 相关日志') -or !$issue.Contains('[6/11]')) { throw 'Incomplete Issue' }
        $withHints=$Sample + ([Environment]::NewLine+'提示  新提示')*16
        if (![SgSetup.LogReport]::new($withHints,$VER,$edition,'本次运行').Issue().Contains('Resource.dll')) { throw 'Important error lost' }
        $blocked=$false
        try { $report.Save($file) } catch [IO.IOException] { $blocked=$true }
        if (!$blocked -or [IO.File]::ReadAllText($file) -cne $saved) { throw 'Expected overwrite protection' }
    } finally { [IO.File]::Delete($file) }
}

function Test-RemovalDialog($id) {
    foreach ($purge in $false,$true) {
        $review=New-SgRemovalDialog $VER $DefDest $purge
        try {
            $review.StartPosition='Manual'
            $review.Location=$mainWindow.Location
            $review.Opacity=0
            $review.Show()
            if ($review.AcceptButton -ne $review.CancelButton -or $review.CancelButton.DialogResult -ne 'Cancel' -or
                $review.ActiveControl -ne $review.CancelButton) { throw 'Removal must default to cancel' }
            Check-SgLayout $review
            $name=if($purge){'purge'}else{'remove'}
            Save-Window $review "$id-$name"
            $review.AcceptButton.PerformClick()
            if ($review.DialogResult -ne 'Cancel') { throw 'Removal default response' }
        } finally { $review.Dispose() }
    }
}

function Test-LogWindow($id) {
    # 只用模拟内容，不读取本机日志，不点击导出或复制按钮。
    $sample = @(
        '[0/11] 正在解包内置安装文件…'
        '      解包完成'
        '[1/11] 核对安装位置，关闭本目录的搜狗程序…'
        '[2/11] 正在写入并校验所选程序和组件…'
        '[2c/11] 防更新占位...'
        '      更新程序不安装，关键路径已设只读占位'
        '[3/11] 写入已备份的系统文件并校验两个架构…'
        '[4/11] 正在配置并核对防火墙与 hosts…'
        '已写入本包规则。阻止入站 31 条、出站 26 条。'
        '      [提示] 经典布局注册返回空，不影响 TSF 主路径'
        '[5/11] 正在运行注册助手并复查输入服务…'
        '2026-12-28 11:36:22  [6/11] 准备皮肤目录…'
        '      皮肤目录已就绪，请将 .ssf 文件放到 C:\Program Files (x86)\SogouInput\Skins'
        '2026-12-28 11:36:25  提示  文件仍被占用，已保留 C:\Windows\System32\SogouTSF.ime'
        "[错误] 拒绝访问 C:\Program Files (x86)\SogouInput\$VER\Resource.dll"
        "2026-12-28 11:36:25  错误  读取文件失败 C:\Users\Demo\AppData\LocalLow\SogouPY\LOG\IME\搜狗输入法$($versionLabel)_AI魔改精简版（$edition）_4800.log"
    ) -join [Environment]::NewLine
    Test-LogExport $sample
    $viewer = New-SgLogWindow $sample '本次运行'
    try {
        $viewer.StartPosition='Manual'
        $viewer.Location=$mainWindow.Location
        $viewer.Opacity=0
        $viewer.ShowInTaskbar=$false
        $viewer.Show()
        $filters=@($viewer.Controls | Where-Object { $_.Kind -eq 'filter' } | Sort-Object Left)
        if ($filters.Count -ne 4 -or $filters[1].Text -ne '提示  2' -or $filters[2].Text -ne '错误  2') { throw 'Log counts' }
        Save-Window $viewer "$id-log"
        $filters[1].PerformClick()
        if ($viewer.Controls['LogCount'].Text -notlike '显示 2 *') { throw 'Log filtering' }
        $filters[2].PerformClick()
        $viewer.Size=$viewer.MinimumSize
        Check-SgLayout $viewer
        Save-Window $viewer "$id-log-errors"
        $search=$viewer.Controls.Find('LogSearch',$true)[0]
        $search.Text='resource.dll'
        if ($viewer.Controls['LogCount'].Text -notlike '显示 1 *') { throw 'Log search' }
        $filters[3].PerformClick()
        $original=$viewer.Controls['LogOriginal']
        if (!$original.Visible -or $original.Text -cne $sample) { throw 'Log original text' }
    } finally { $viewer.Dispose() }
    $empty=New-SgLogWindow '' '本次运行'
    try {
        if (@($empty.Controls | Where-Object { $_.Text -in '复制 Issue 摘要','导出日志' -and $_.Enabled }).Count) { throw 'Empty log actions' }
    } finally { $empty.Dispose() }
}

function Check-SgLayout($Control){
    $visible=@($Control.Controls|Where-Object Visible)
    for($i=0;$i -lt $visible.Count;$i++){
        $child=$visible[$i]
        if($child.Bottom -gt $Control.ClientSize.Height -or $child.Right -gt $Control.ClientSize.Width -or $child.Left -lt 0 -or $child.Top -lt 0){
            throw "Control outside parent: $($child.Text) $($child.Bounds) / $($Control.ClientRectangle)"
        }
        for($j=0;$j -lt $i;$j++){
            if($child.Bounds.IntersectsWith($visible[$j].Bounds)){throw "Controls overlap: $($child.Text) / $($visible[$j].Text) $($child.Bounds) $($visible[$j].Bounds)"}
        }
        if($child.Controls.Count){Check-SgLayout $child}
    }
}
function Test-Ui([string]$v,[string]$variant) {
    $path=Join-Path $root "build_tmp\variant$v\setup_gui_$($v)_$variant.ps1"
    $errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$null,[ref]$errors)
    if($errors){throw $errors[0].Message}
    $text=$ast.Extent.Text
    $start=$text.IndexOf('# This module is embedded into setup_gui.ps1')
    $end=$text.IndexOf('$mainWindow.ResumeLayout($true)',$start)
    if($start -lt 0 -or $end -lt 0){throw 'Missing UI boundaries'}
    # 预览只模拟内置核心的可用状态，不启动进程。
    $script:SgCoreImage = [byte[]]@(1)
    $script:phase='idle'
    $script:sgProbe=$null
    $script:runtimeWarning=''
    $script:policyHint=''
    $script:helpMap=@{}
    $script:disabledMap=@{}
    $script:modRequest=$null
    $script:wasStale=$false
    $isV11=$v -eq '11'
    $VER=if($isV11){'11.0.0.4909'}else{'16.11.0.6387'}
    $IsFull=$variant -eq 'full'
    $DefDest='C:\Program Files (x86)\SogouInput'
    $exePath=(Get-Process -Id $PID).Path
    $log=[Windows.Forms.TextBox]::new()
    $ui=$text.Substring($start,$end-$start)+'$mainWindow.ResumeLayout($true)'
    if ($ScreenHeight) {
        # 模拟可用工作区域，不更改系统分辨率，也不执行生成脚本的入口。
        $ui=$ui.Replace('[Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea',"[Drawing.Rectangle]::new(0,0,800,$ScreenHeight)")
    }
    . ([scriptblock]::Create($ui))
    foreach($name in 'Set-SgAction','Update-SgRemovalActions','Get-SgToolsHint','Update-SgInstallHeader','Update-EntryButtons','Update-SgOverview','Set-Working','Show-SgStep','Reset-SgDetection'){
        $fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
        . ([scriptblock]::Create($fn.Extent.Text))
    }
    function Resolve-DestPath($path){@{ok=$true;dest=$path}}
    function Get-SgStateRoot {return $preview}
    function Get-EntryPaths {if($script:sgProbe.Kind -eq 'Same'){@{Version=$VER;Dir=$DefDest;hand=(Join-Path $preview 'hand.exe');hasCloud=$false}}}
    $script:testRestart=$null
    function Get-SgInstallState($dir,$version,[switch]$PreferHistory) {
        if ($PreferHistory -and $script:testRestart) { return $script:testRestart }
        return [pscustomobject]@{Kind='None';Dir=$dir;Version='';Present=@();Reason=''}
    }
    $installPathBox.Add_TextChanged({Update-EntryButtons})
    # Check event targets without invoking any real action or the host startup code.
    foreach($statement in $ast.EndBlock.Statements){
        if($statement.Extent.StartOffset -lt $end){continue}
        if($statement.Extent.Text -notmatch '^\$(\w+)\.Add_(?:Click|LinkClicked|TextChanged)\('){continue}
        $target=$Matches[1]
        $control=Get-Variable -Name $target -ValueOnly -ErrorAction Stop
        if($control -isnot [Windows.Forms.Control]){throw "Missing event target $target"}
    }
    $id="${v}-$variant"
    if ($ScreenHeight) { $id+="-800x$ScreenHeight" }
    try {
        Update-EntryButtons
        $mainWindow.StartPosition='Manual'
        $mainWindow.ShowInTaskbar=$false
        $mainWindow.Location=[Drawing.Point]::new(-19000,-19000)
        $mainWindow.Opacity=0
        $mainWindow.Show()
        $tabInstall.Focus() | Out-Null
        if(!$installButton.Enabled -or !$top.Visible -or $foot.Visible -or $tools.Visible){throw 'Initial page'}
        if($IsFull -and [bool]$chkCloud.Checked -ne $isV11){throw 'Unexpected cloud default'}
        if ($title.GetPreferredSize([Drawing.Size]::Empty).Width -gt $title.Width) { throw 'Wrapped product title' }
        if ($ScreenHeight -and ($art.Visible -or !$compact -or $mainWindow.Width -gt 800 -or $mainWindow.Height -gt $ScreenHeight -or $mainPane.HorizontalScroll.Visible)) { throw "Narrow display layout: art=$($art.Visible), compact=$compact, size=$($mainWindow.Size), screen=$screen" }
        foreach ($pane in $mainPane,$art,$body,$barTop,$top,$foot,$tools,$flow) {
            if ($pane.BackColor -ne $mainWindow.BackColor) { throw 'Page background mismatch' }
        }
        if ($installPathBox.BackColor -ne [Drawing.Color]::White) { throw 'Directory field must stay white' }
        Save-View "$id-install"
        Test-LogWindow $id
        Test-RemovalDialog $id
        $script:SgCoreImage = $null
        Update-EntryButtons
        if ($installButton.Enabled -or $installNote.Text -notmatch '内置安装核心') { throw 'Missing engine not reported' }
        $script:SgCoreImage = [byte[]]@(1)
        Update-EntryButtons
        Check-SgLayout $body
        $guide=New-SgGuide
        try{
            $guide.StartPosition='Manual'
            $guide.Location=$mainWindow.Location
            $guide.Opacity=0
            $guide.Show()
            [Windows.Forms.Application]::DoEvents()
            $links=@($guide.Controls|Where-Object {$_.Tag -is [hashtable]})
            if($links.Count -ne 4){throw 'Missing help sections'}
            foreach($card in $links[0].Tag.Pane.Controls){Check-SgLayout $card}
            Save-Window $guide "$id-guide"
            $links[-1].PerformClick()
            if($links[-1].Tag.Pane.AutoScrollPosition.Y -ge 0){throw 'Help navigation'}
        }finally{$guide.Dispose()}
        if($IsFull){
            $chkCloud.Checked=!$chkCloud.Checked
            $chkHand.Checked=$true
            $chkOpt.Checked=$true
            Update-SgOverview
            if($summary.Text -notmatch '手写输入' -or $summary.Text -notmatch '颜文字'){throw 'Selection summary'}
            Save-View "$id-options"
        }
        $tabTools.PerformClick()
        if(!$tools.Visible -or $foot.Visible -or $top.Visible){throw 'Tools page'}
        Save-View "$id-tools"
        Check-SgLayout $body
        $testBox.Text='nihao'
        $clearTest.PerformClick()
        if($testBox.Text){throw 'Typing field did not clear'}
        $tabCare.PerformClick()
        if(!$foot.Visible -or $top.Visible -or $chkPurge.Checked -or $chkPurge.Enabled -or $btnRemove.Enabled){throw 'Uninstall safeguards'}
        Save-View "$id-care"
        Check-SgLayout $body
        $script:sgProbe=[pscustomobject]@{Kind='Same';Dir=$DefDest;Version=$VER;Reason=''}
        $script:policyHint='Restricted'
        Update-EntryButtons
        if(!$btnRepair.Enabled -or !$btnRemove.Enabled -or $chkPurge.Checked){throw 'Maintenance state'}
        Save-View "$id-installed"
        # 模拟向导重新启动，默认在 C 盘，但只在 D 盘找到经核实的清单。
        $script:testRestart = [pscustomobject]@{
            Kind='RemovalPending'; Dir='D:\tool\SogouInput'; Version=$VER
            Present=@("$VER\Resource.dll",'System32\SogouTSF.ime','System32\SogouPY.ime')
            Reason='上次卸载还有文件未移除。请关闭旧向导，在「维护管理」中选择「继续卸载」。'
        }
        $chkPurge.Checked = $true
        Reset-SgDetection $DefDest
        if ($installPathBox.Text -ne 'D:\tool\SogouInput' -or $retryPath.Text -ne $installPathBox.Text -or
            !$installPathBox.ReadOnly -or $browseFolderButton.Enabled) { throw 'Lost pending custom directory' }
        if (!$btnRemove.Enabled -or $btnRemove.Text -ne '继续卸载' -or $installButton.Enabled -or
            $chkPurge.Checked -or $chkPurge.Enabled -or $btnRepair.Enabled) { throw 'File-only retry safeguards' }
        Save-View "$id-removal"
        Check-SgLayout $body
        $tabInstall.PerformClick()
        Save-View "$id-removal-blocked"
        if (!$jumpCare.Visible -or $chkAsk.Visible) { throw 'Missing direct maintenance link' }
        $jumpCare.PerformClick()
        if (!$foot.Visible -or !$retryCard.Visible -or $chkPurge.Visible -or $careActions.Visible) { throw 'Retry layout' }
        $script:testRestart=[pscustomobject]@{Kind='None';Dir='D:\tool\SogouInput';Version='';Present=@();Reason=''}
        Reset-SgDetection $DefDest
        if ($installPathBox.Text -ne 'D:\tool\SogouInput' -or $installPathBox.ReadOnly -or !$browseFolderButton.Enabled -or
            $btnRemove.Enabled -or $retryCard.Visible) { throw 'Finished removal must only suggest a directory' }
        $script:testRestart=$null
        Reset-SgDetection $DefDest
        $script:sgProbe=[pscustomobject]@{Kind='Same';Dir=$DefDest;Version=$VER;Reason=''}
        Update-EntryButtons
        $script:policyHint='Restricted'
        Update-EntryButtons
        if ($toolsHint.Text -notlike '已阻止搜狗联网*') { throw 'Missing offline tools hint' }
        $script:runtimeWarning='测试重启提示'
        Update-EntryButtons
        if ($toolsHint.Text -notlike '请先重启*' -or $testBox.Enabled) { throw 'Restart hint must take priority' }
        $script:runtimeWarning=''
        $script:policyHint=''
        Update-EntryButtons
        if ($btnRemove.Text -ne '卸载') { throw 'Normal uninstall label not restored' }
        Check-SgLayout $body
        Set-Working $true
        $tabInstall.PerformClick()
        if(!$flow.Visible -or $progress.Style -ne 'Marquee'){throw 'Maintenance busy state'}
        Set-Working $false
        if(!$foot.Visible -or $script:busy){throw 'Maintenance return'}
        $tabInstall.PerformClick()
        $script:sgProbe=[pscustomobject]@{Kind='LegacyRust';Dir=$DefDest;Version=$VER;Reason='请用 SogouLite-Rust-x64.exe 选择「安装与维护」→「卸载」，重启后再安装。'}
        Update-EntryButtons
        if($installButton.Enabled -or $btnRemove.Enabled -or $btnRepair.Enabled -or $state.Text -notmatch '旧版 Rust' -or $installNote.Text -notmatch 'SogouLite-Rust'){throw 'Prototype guidance'}
        Save-View "$id-legacy"
        $script:sgProbe=[pscustomobject]@{Kind='Ambiguous';Dir=$DefDest;Version='';Reason='检测到多个安装位置，请先核对。'}
        Update-EntryButtons
        if($installButton.Enabled -or !$script:disabledMap[$installButton].Visible -or $installNote.Text -ne $script:sgProbe.Reason){throw 'Blocked setup'}
        Check-SgLayout $body
        $script:sgProbe=$null
        Update-EntryButtons
        $script:phase='running'
        $planTitle.Text='安装进度'
        Set-Working $true
        Show-SgStep '[4/11] 正在配置并核对防火墙与 hosts…'
        if(!$flow.Visible -or $backHome.Visible -or $barTop.Enabled -or $progress.Value -ne 4){throw 'Activity page'}
        Save-View "$id-progress"
        Check-SgLayout $body
        $script:phase='done'
        $stepInfo.Text='配置通过 · 请试打'
        $lastLine.Text='具体操作条目和自检结果请点「查看日志」。'
        $progress.Value=12
        Set-Working $false
        Update-EntryButtons
        if($planTitle.Text -ne '安装完成' -or $summary.Text -notmatch '试打'){throw 'Install result lost'}
        Check-SgLayout $body
        Save-View "$id-done"
        $backHome.PerformClick()
        if(!$tools.Visible -or $script:busy){throw 'Post-install test page'}
        foreach($phase in 'reboot','check','failed'){
            $tabInstall.PerformClick()
            $script:phase='running'
            Set-Working $true
            $script:phase=$phase
            $stepInfo.Text=if($phase -eq 'reboot'){'等待重启'}elseif($phase -eq 'check'){'自检未通过'}else{'安装中断'}
            $progress.Value=5
            Set-Working $false
            if(!$flow.Visible -or $backHome.Text -notmatch '维护'){throw "Missing maintenance action for $phase"}
            Check-SgLayout $body
            if($phase -eq 'failed'){Save-View "$id-failed"}
            $backHome.PerformClick()
            if(!$foot.Visible -or $chkPurge.Checked){throw 'Unexpected maintenance state'}
        }
        Write-Output "PASS $id pages, log export, Issue, controls, component defaults, maintenance, confirmation and progress"
    }finally{
        $mainWindow.Close()
        $art.BackgroundImage.Dispose()
        $mainWindow.Dispose()
        $tipEntry.Dispose()
        $log.Dispose()
    }
}
foreach($v in '11','16'){
    if($Major -ne 'all' -and $Major -ne $v){continue}
    foreach($variant in 'lite','full'){Test-Ui $v $variant}
}

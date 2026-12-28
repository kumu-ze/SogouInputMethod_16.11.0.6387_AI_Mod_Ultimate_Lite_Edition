#Requires -Version 5.1
# Render the presentation module in isolation. No installer entry points, probes or helper tools run.
param([ValidateSet('all','11','16')][string]$Major='all',[switch]$SaveImages)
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
    $f.Refresh()
    if(!$SaveImages){return}
    $bmp=[Drawing.Bitmap]::new($f.ClientSize.Width,$f.ClientSize.Height)
    try{
        $body.DrawToBitmap($bmp,$body.Bounds)
        if($art.Visible){$art.DrawToBitmap($bmp,$art.Bounds)}
        $bmp.Save((Join-Path $preview "$Name.png"),[Drawing.Imaging.ImageFormat]::Png)
    }finally{$bmp.Dispose()}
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
    $end=$text.IndexOf('$f.ResumeLayout($true)',$start)
    if($start -lt 0 -or $end -lt 0){throw 'Missing UI boundaries'}
    $script:SgCoreExe=Join-Path $root 'build_tmp\native\sg-r4-core.exe'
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
    . ([scriptblock]::Create($text.Substring($start,$end-$start)+'$f.ResumeLayout($true)'))
    foreach($name in 'Set-SgAction','Update-EntryButtons','Update-SgOverview','Set-Working','Show-SgStep'){
        $fn=$ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $name},$true)
        . ([scriptblock]::Create($fn.Extent.Text))
    }
    function Resolve-DestPath($path){@{ok=$true;dest=$path}}
    function Get-SgStateRoot {return $preview}
    function Get-EntryPaths {if($script:sgProbe.Kind -eq 'Same'){@{Version=$VER;Dir=$DefDest;hand=(Join-Path $preview 'hand.exe');hasCloud=$false}}}
    function Get-SgInstallState($dir,$version){[pscustomobject]@{Kind='None';Dir=$dir;Version='';Reason=''}}
    # Check event targets without invoking any real action or the host startup code.
    foreach($statement in $ast.EndBlock.Statements){
        if($statement.Extent.StartOffset -lt $end){continue}
        if($statement.Extent.Text -notmatch '^\$(\w+)\.Add_(?:Click|LinkClicked|TextChanged)\('){continue}
        $target=$Matches[1]
        $control=Get-Variable -Name $target -ValueOnly -ErrorAction Stop
        if($control -isnot [Windows.Forms.Control]){throw "Missing event target $target"}
    }
    $id="${v}-$variant"
    try {
        Update-EntryButtons
        $f.StartPosition='Manual'
        $f.ShowInTaskbar=$false
        $f.Location=[Drawing.Point]::new(-19000,-19000)
        $f.Opacity=0
        $f.Show()
        $tabInstall.Focus() | Out-Null
        if(!$btnGo.Enabled -or !$top.Visible -or $foot.Visible -or $tools.Visible){throw 'Initial page'}
        if($IsFull -and [bool]$chkCloud.Checked -ne $isV11){throw 'Unexpected cloud default'}
        Save-View "$id-install"
        $goodCore=$script:SgCoreExe
        $script:SgCoreExe=Join-Path $preview 'missing-engine.exe'
        Update-EntryButtons
        if($btnGo.Enabled -or $installNote.Text -notmatch 'sg-r4-core'){throw 'Missing engine not reported'}
        $script:SgCoreExe=$goodCore
        Update-EntryButtons
        Check-SgLayout $body
        $guide=New-SgGuide
        try{
            $guide.StartPosition='Manual'
            $guide.Location=$f.Location
            $guide.Opacity=0
            $guide.Show()
            [Windows.Forms.Application]::DoEvents()
            $links=@($guide.Controls|Where-Object {$_.Tag -is [hashtable]})
            if($links.Count -ne 4){throw 'Missing help sections'}
            foreach($card in $links[0].Tag.Pane.Controls){Check-SgLayout $card}
            if($SaveImages){
                $bmp=[Drawing.Bitmap]::new($guide.ClientSize.Width,$guide.ClientSize.Height)
                try{
                    $canvas=[Drawing.Graphics]::FromImage($bmp)
                    try{$canvas.Clear($guide.BackColor)}finally{$canvas.Dispose()}
                    foreach($control in $guide.Controls){$control.DrawToBitmap($bmp,$control.Bounds)}
                    $bmp.Save((Join-Path $preview "$id-guide.png"),[Drawing.Imaging.ImageFormat]::Png)
                }finally{$bmp.Dispose()}
            }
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
        Check-SgLayout $body
        Set-Working $true
        $tabInstall.PerformClick()
        if(!$flow.Visible -or $progress.Style -ne 'Marquee'){throw 'Maintenance busy state'}
        Set-Working $false
        if(!$foot.Visible -or $script:busy){throw 'Maintenance return'}
        $tabInstall.PerformClick()
        $script:sgProbe=[pscustomobject]@{Kind='LegacyRust';Dir=$DefDest;Version=$VER;Reason='请用 SogouLite-Rust-x64.exe 选择「安装与维护」→「卸载」，重启后再安装。'}
        Update-EntryButtons
        if($btnGo.Enabled -or $btnRemove.Enabled -or $btnRepair.Enabled -or $state.Text -notmatch '旧版 Rust' -or $installNote.Text -notmatch 'SogouLite-Rust'){throw 'Prototype guidance'}
        Save-View "$id-legacy"
        $script:sgProbe=[pscustomobject]@{Kind='Ambiguous';Dir=$DefDest;Version='';Reason='检测到多个安装位置，请先核对。'}
        Update-EntryButtons
        if($btnGo.Enabled -or !$script:disabledMap[$btnGo].Visible -or $installNote.Text -ne $script:sgProbe.Reason){throw 'Blocked setup'}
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
        Write-Output "PASS $id pages, controls, component defaults, maintenance and progress"
    }finally{
        $f.Close()
        $art.BackgroundImage.Dispose()
        $f.Dispose()
        $tipEntry.Dispose()
        $log.Dispose()
    }
}
foreach($v in '11','16'){
    if($Major -ne 'all' -and $Major -ne $v){continue}
    foreach($variant in 'lite','full'){Test-Ui $v $variant}
}

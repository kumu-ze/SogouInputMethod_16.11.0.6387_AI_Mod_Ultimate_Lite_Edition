# This module is embedded into setup_gui.ps1 by build_variants.py.
# It creates controls only. Installation, maintenance and data access stay in the host.
if (!('SgSetup.Action' -as [type])) {
    Add-Type -ReferencedAssemblies 'System.Windows.Forms','System.Drawing' -ErrorAction Stop -TypeDefinition @'
__CONTROLS_CS__
'@
}
function Ink([string]$hex){return [Drawing.ColorTranslator]::FromHtml('#'+$hex)}
function UiFont([single]$size,[bool]$bold=$false,[string]$face='Microsoft YaHei UI'){
    $style=if($bold){[Drawing.FontStyle]::Bold}else{[Drawing.FontStyle]::Regular}
    return [Drawing.Font]::new($face,$size,$style,[Drawing.GraphicsUnit]::Pixel)
}
function Part($parent,$kind,$x,$y,$w,$h,$title='',$sz=10,$color='22313F',$bold=$false){
    $c=switch($kind){
        'Button' { [SgSetup.Action]::new() }
        'CheckBox' { [SgSetup.Choice]::new() }
        'Surface' { [SgSetup.Surface]::new() }
        'ProgressBar' { [SgSetup.Meter]::new() }
        default { New-Object ('Windows.Forms.'+$kind) }
    }
    $c.SetBounds($x,$y,$w,$h)
    $c.ForeColor=Ink $color
    $c.Font=UiFont ($sz * 4/3) $bold
    if($kind -in 'Button','CheckBox'){$c.Accent=Ink $accent}
    if($kind -in 'Label','LinkLabel'){
        $c.TextAlign='MiddleLeft'
        $c.BackColor=[Drawing.Color]::Transparent
        $c.UseMnemonic=$false
    }
    if($kind -in 'Panel','Surface'){$c.BackColor=[Drawing.Color]::White}
    $c.Text=$title
    $parent.Controls.Add($c)
    return $c
}
function ActionButton($parent,$x,$y,$w,$h,$text,$style='outline',[int]$icon=0){
    $strong=$style -in 'primary','tab','tint'
    $b=Part $parent Button $x $y $w $h $text 10.5 '354553' $strong
    $b.Kind=$style
    $b.BackColor=[Drawing.Color]::White
    if($icon){$b.Glyph=[string][char]$icon}
    switch($style){
        'primary' {$b.BackColor=Ink $accent;$b.ForeColor=Ink 'FFFFFF';$b.Font=UiFont 16 $true}
        'quiet' {$b.ForeColor=Ink '566673';$b.Font=UiFont 13}
        'link' {$b.ForeColor=Ink $accent;$b.Font=UiFont 13.5}
        'tab' {$b.ForeColor=Ink '687681'}
        'tint' {$b.BackColor=Ink $tint;$b.ForeColor=Ink $accent}
        'danger' {$b.BackColor=Ink 'FCEEF0';$b.ForeColor=Ink 'AD3441'}
    }
    return $b
}
function UiGlyph($parent,[int]$x,[int]$y,[int]$size,[int]$code,[string]$color){
    $label=Part $parent Label $x $y ($size+8) ($size+8) ([string][char]$code) 10 $color
    $label.Font=UiFont $size $false 'Segoe MDL2 Assets'
    $label.TextAlign='MiddleCenter'
    $label.AccessibleRole='None'
}
function Separator($parent,[int]$x,[int]$y,[int]$width){
    $rule=Part $parent Panel $x $y $width 1
    $rule.BackColor=Ink 'E7ECEF'
}
function InputLine($parent,$x,$y,$w,$h,$sz,[int]$icon=0){
    $frame=Part $parent Surface $x $y $w $h
    $frame.Edge=Ink 'CFD9DF'
    $pad=15
    if($icon){UiGlyph $frame 11 ([int](($h-26)/2)) 18 $icon '778990';$pad=43}
    $tb=Part $frame TextBox $pad 0 ($w-$pad-14) ($h-10) '' $sz '223442'
    $tb.BorderStyle='None'
    $tb.AutoSize=$true
    $tb.Top=[int](($h-$tb.PreferredHeight)/2)
    $tb.Add_Enter({$this.Parent.Edge=Ink $accent;$this.Parent.Invalidate()})
    $tb.Add_Leave({$this.Parent.Edge=Ink 'CFD9DF';$this.Parent.Invalidate()})
    $frame.Add_Click({foreach($child in $this.Controls){if($child -is [Windows.Forms.TextBox]){[void]$child.Focus()}}})
    return $tb
}

$accent='__COLOR__'
$tint='__TINT__'
$edition=if($IsFull){'可加组件版'}else{'无组件版'}
$short='__LABEL__'
$creditURL='__URL__'
$screen=[Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea
$artWidth=[Math]::Min(328,($screen.Width-616))
if($artWidth -lt 246){$artWidth=0}
$contentWidth=576
$height=588
$f=[Windows.Forms.Form]::new()
$f.SuspendLayout()
$f.Text="搜狗拼音 $short  ·  安装与维护  ·  R4  ·  Rust 0.3"
$f.Font=UiFont 14
$f.StartPosition='CenterScreen'
$f.FormBorderStyle='FixedSingle'
$f.MaximizeBox=$false
$f.AutoScaleMode='None'
$f.AutoScroll=$true
$f.BackColor=Ink 'FFFFFF'
$f.ClientSize=[Drawing.Size]::new(($artWidth+$contentWidth),$height)
$f.Height=[math]::Min($f.Height,($screen.Height-8))
$bar=if($f.ClientSize.Height -lt $height){[Windows.Forms.SystemInformation]::VerticalScrollBarWidth}else{0}
$f.Width=[math]::Min(($f.Width+$bar),($screen.Width-8))
$f.AutoScrollMinSize=[Drawing.Size]::new(($artWidth+$contentWidth),$height)
try{$f.Icon=[Drawing.Icon]::ExtractAssociatedIcon($exePath)}catch{}

$art=Part $f Panel 0 0 ([Math]::Max(1,$artWidth)) $height
$art.Visible=($artWidth -gt 0)
$art.AccessibleName='冬日插画'
$art.TabIndex=4
$artStream=[IO.MemoryStream]::new([Convert]::FromBase64String('__ART__'))
$original=[Drawing.Bitmap]::new($artStream)
try{
    $art.BackgroundImage=[SgSetup.Artwork]::Cover($original,[Math]::Max(1,$artWidth),$height,([single]::Parse('__ANCHOR__',[Globalization.CultureInfo]::InvariantCulture)),(Ink '172634'))
    $art.BackgroundImageLayout='None'
}finally{$original.Dispose();$artStream.Dispose()}
$winter=Part $art Label 23 477 230 32 'WINTER   EDITION' 11 'FFFFFF' $true
$winter.Font=UiFont 15 $true 'Segoe UI'
$info=Part $art Label 23 505 258 26 "R4   /   $VER   /   Rust 0.3" 10 'FFFFFF'
$info.Font=UiFont 14 $false 'Segoe UI'
$credit=Part $art LinkLabel 23 543 270 25 '插画  __CREDIT__  ↗' 9
$credit.LinkColor=Ink 'E7EFF4'
$credit.ActiveLinkColor=Ink 'FFFFFF'
$credit.LinkBehavior='HoverUnderline'
$credit.Add_LinkClicked({try{Start-Process -FilePath $creditURL -ErrorAction Stop}catch{$status.Text=$_.Exception.Message}})

$body=Part $f Panel $artWidth 0 $contentWidth $height
$body.TabIndex=0
$barTop=Part $body Panel 0 0 576 65
$barTop.TabIndex=0
$tabInstall=ActionButton $barTop 29 4 81 60 '安装向导' tab
$tabTools=ActionButton $barTop 127 4 98 60 '试打与工具' tab
$tabCare=ActionButton $barTop 242 4 81 60 '维护管理' tab
$btnPlan=ActionButton $barTop 446 16 102 34 '安装说明' quiet 0xE897
Separator $barTop 0 64 576
$top=Part $body Panel 0 65 576 462
$top.TabIndex=1
$tools=Part $body Panel 0 65 576 462
$foot=Part $body Panel 0 65 576 462
$flow=Part $body Panel 0 65 576 462
$script:uiTabs=@($tabInstall,$tabTools,$tabCare)
$script:uiPages=@($top,$tools,$foot,$flow)
$script:uiPage=0
function Set-SgView([int]$Index){
    if($script:busy -and $Index -ne 3){return}
    $script:uiPage=$Index
    for($i=0;$i -lt $script:uiPages.Count;$i++){
        $script:uiPages[$i].Visible=($i -eq $Index)
        if($i -lt $script:uiTabs.Count){
            $script:uiTabs[$i].Active=($i -eq $Index)
            $script:uiTabs[$i].Invalidate()
        }
    }
    if($Index -eq 1 -and $testBox.Enabled){[void]$testBox.Focus()}
}
$tabInstall.Add_Click({Set-SgView 0})
$tabTools.Add_Click({Set-SgView 1})
$tabCare.Add_Click({Set-SgView 2})
$f.KeyPreview=$true
$f.Add_KeyDown({
    param($sender,$eventArgs)
    if($eventArgs.Control -and $eventArgs.KeyCode -eq 'Tab' -and !$script:busy){
        $jump=if($eventArgs.Shift){2}else{1}
        Set-SgView (($script:uiPage+$jump)%3)
        $eventArgs.SuppressKeyPress=$true
    }
})

# Installation
$title=Part $top Label 33 24 $(if($isV11){198}else{214}) 46 "搜狗拼音 $short" 21 '162936' $true
$badgeLeft=if($isV11){232}else{248}
$badge=Part $top Surface $badgeLeft 34 $(if($IsFull){94}else{82}) 27
$badge.BackColor=Ink $tint
$badge.Radius=13
$badgeText=Part $badge Label 6 2 ($badge.Width-12) 23 $edition 9.5 $accent $true
$badgeText.TextAlign='MiddleCenter'
$state=Part $top Label 35 74 350 25 '' 10 '617582'
$btnDetect=ActionButton $top 441 67 109 35 '重新检测' link 0xE72C
[void](Part $top Label 35 126 240 27 '安装位置' 11 '223541' $true)
$tbDest=InputLine $top 36 160 390 45 10.5 0xE8B7
$tbDest.Name='InstallDirectory'
$tbDest.AccessibleName='安装位置'
$tbDest.Text=$DefDest
$btnBr=ActionButton $top 438 160 102 45 '更改目录'
$feature=Part $top Surface 36 229 504 108
$feature.BackColor=Ink $tint
$feature.Radius=13
$chkCloud=$null;$chkOpt=$null;$chkHand=$null
if($IsFull){
    [void](Part $feature Label 14 7 240 25 '可选组件' 10.5 '233B46' $true)
    $chkCloud=Part $feature CheckBox 18 35 112 29 '云同步' 10.5
    $chkCloud.Checked=$isV11
    $chkHand=Part $feature CheckBox 151 35 126 29 '手写输入' 10.5
    $chkOpt=Part $feature CheckBox 305 35 174 29 '颜文字与富输入' 10.5
    $cloudHint=if($isV11){'云候选可能上传输入内容。4 个程序沿用系统联网策略。'}else{'云候选可能上传输入内容。5 个程序沿用系统联网策略，词库同步待验证。'}
    $offlineHint='不安装云组件时，会限制已知搜狗程序联网。'
    $optionHint=Part $feature Label 14 69 478 28 $(if($isV11){$cloudHint}else{$offlineHint}) 9.3 '475E69'
    $chkCloud.Add_CheckedChanged({$optionHint.Text=if($chkCloud.Checked){$cloudHint}else{$offlineHint}})
}else{
    UiGlyph $feature 17 14 23 0xEA18 $accent
    [void](Part $feature Label 55 13 414 32 '本地输入，限制联网' 11.5 $accent $true)
    [void](Part $feature Label 55 46 438 24 '保留拼音双引擎、设置和默认皮肤，不安装云同步等扩展。' 10 '405864')
    [void](Part $feature Label 55 70 438 24 '注册前会核对防火墙和 hosts 中的限制。' 10 '405864')
}
$installNote=Part $top Label 34 342 510 39 '' 9.5 '667885'
$installNote.AutoEllipsis=$true
$chkAsk=Part $top CheckBox 36 388 213 43 '逐步确认安装' 10.5 '485C68'
$btnGo=ActionButton $top 342 384 198 50 '开始安装' primary 0xE72A

# Typing test and shortcuts
$trial=Part $tools Panel 0 0 576 213
[void](Part $trial Label 33 20 338 44 '试试打字' 19 '162936' $true)
$clearTest=ActionButton $trial 458 28 89 30 '清空' quiet 0xE894
$testBox=InputLine $trial 36 80 504 60 17
$testBox.Name='TypingTest'
$testBox.AccessibleName='试打输入框'
$testBox.ImeMode='On'
$clearTest.Add_Click({$testBox.Clear();[void]$testBox.Focus()})
$testHint=Part $trial Label 35 148 503 50 '按 Win + 空格切换到搜狗，输入 nihao，再按空格选「你好」。' 10 '516977'
$testHint.AutoEllipsis=$true
Separator $tools 36 214 504
[void](Part $tools Label 34 228 136 30 '常用工具' 11 '223541' $true)
$editorLink=ActionButton $tools 402 226 144 34 '皮肤编辑器' link 0xE8A7
$btnOpenSet=ActionButton $tools 36 271 160 45 '输入法设置' outline 0xE713
$btnDict=ActionButton $tools 208 271 160 45 '导入词库' outline 0xE8B5
$localSkin=ActionButton $tools 380 271 160 45 '本地皮肤目录' outline 0xE8B7
$btnOpenCloud=$null;$btnHand=$null
if($IsFull){
    $btnSkins=ActionButton $tools 36 328 160 45 '皮肤官网' outline 0xE774
    $btnHand=ActionButton $tools 208 328 160 45 '打开手写' outline 0xEDC6
    $btnOpenCloud=ActionButton $tools 380 328 160 45 '登录云同步' outline 0xE753
}else{
    $btnSkins=ActionButton $tools 36 328 160 45 '导入 .ssf' outline 0xEB9F
    [void](Part $tools Label 208 327 334 47 '选择本地 .ssf 文件，应用新的输入法皮肤。' 9.8 '566D78')
}
$toolsHint=Part $tools Label 35 385 507 56 '' 10 '526977'
$toolsHint.AutoEllipsis=$true

# Maintenance: destructive actions are kept apart from installation and repair.
[void](Part $foot Label 33 17 221 45 '维护管理' 19 '162936' $true)
$btnReboot=ActionButton $foot 423 24 124 33 '重启电脑' quiet 0xE777
$status=Part $foot Label 34 64 509 47 '' 10 '526977'
$status.AutoEllipsis=$true
$btnRepair=ActionButton $foot 36 124 245 46 '一键修复' tint 0xE90F
$btnUndo=ActionButton $foot 295 124 245 46 '恢复中断' outline 0xE7A7
Separator $foot 36 193 504
[void](Part $foot Label 34 208 260 29 '联网与组件' 11 '223541' $true)
$btnRestrict=ActionButton $foot 36 251 245 44 '断网并清理' outline 0xE774
$btnNetwork=$null
if($IsFull){
    $btnNetwork=ActionButton $foot 295 251 245 44 '恢复联网' outline 0xE968
}else{
    [void](Part $foot Label 303 248 237 51 '如需恢复联网，请使用同一版本的可加组件安装包。' 9.5 '576D79')
}
Separator $foot 36 321 504
[void](Part $foot Label 34 338 300 32 '卸载输入法' 11 '223541' $true)
$btnRemove=ActionButton $foot 416 350 124 43 '卸载' danger 0xE74D
$chkPurge=Part $foot CheckBox 36 375 361 30 '同时删除本地词库、皮肤等个人资料' 10 'A13644'
$chkPurge.Checked=$false
$chkPurge.Enabled=$false
[void](Part $foot Label 34 407 506 31 '默认保留个人资料。清除资料需要再次确认。' 9.5 '657784')

# The activity view takes the place of the previous page until the operation ends.
$activityIcon=Part $flow Surface 255 49 66 66
$activityIcon.Radius=33
$activityIcon.BackColor=Ink $tint
UiGlyph $activityIcon 15 15 28 0xE896 $accent
function Set-ActivityIcon([int]$Code,[bool]$Warning=$false){
    $color=if($Warning){Ink 'AA4923'}else{Ink $accent}
    $activityIcon.BackColor=if($Warning){Ink 'FFF0E8'}else{Ink $tint}
    $activityIcon.Controls[0].ForeColor=$color
    $activityIcon.Controls[0].Text=[string][char]$Code
    $stepInfo.ForeColor=$color
    $progress.Accent=$color
    $progress.Invalidate()
}
$planTitle=Part $flow Label 34 130 508 43 '安装进度' 19 '162936' $true
$planTitle.TextAlign='MiddleCenter'
$stepInfo=Part $flow Label 36 181 504 31 '准备中' 11 $accent $true
$stepInfo.TextAlign='MiddleCenter'
$progress=Part $flow ProgressBar 50 230 476 8
$progress.Maximum=12
$progress.Accent=Ink $accent
$progress.AccessibleName='当前操作进度'
$progress.Style='Continuous'
$lastLine=Part $flow Label 40 254 496 70 '' 10.4 '425B68'
$lastLine.TextAlign='MiddleCenter'
$lastLine.AutoEllipsis=$true
$summary=Part $flow Label 36 326 504 42 '' 9.5 '647987'
$summary.TextAlign='MiddleCenter'
$summary.AutoEllipsis=$true
$backHome=ActionButton $flow 181 385 214 46 '返回安装向导' primary 0xE72A
$backHome.Add_Click({
    if(!$script:busy){
        if($script:phase -eq 'done'){Set-SgView 1}
        elseif($script:phase -in 'failed','reboot','check'){Set-SgView 2}
        else{Set-SgView 0}
    }
})

# Persistent commands
Separator $body 0 527 576
$btnLog=ActionButton $body 27 542 103 32 '查看日志' quiet 0xE8A5
$modCheck=ActionButton $body 271 542 144 32 '检查更新' quiet 0xE895
$repo=Part $body LinkLabel 428 542 112 32 'GitHub 仓库 ↗' 9.8
$repo.TextAlign='MiddleRight'
$repo.LinkColor=Ink '546875'
$repo.ActiveLinkColor=Ink $accent
$repo.LinkBehavior='HoverUnderline'
$tipEntry=New-Object Windows.Forms.ToolTip
# The current branch has different defaults and recovery steps from the original R4 guide.
function New-SgGuide {
    $network=if(!$IsFull){
        '无组件版不安装云同步、手写或富输入。安装时会限制已知程序和域名，并在注册前核对防火墙和 hosts。'
    }elseif($isV11){
        '本包默认勾选云同步。需要本地输入时，请先取消勾选。启用云候选可能上传输入内容，部分程序会沿用系统联网策略。'
    }else{
        '本包默认不勾选云同步。启用云候选可能上传输入内容，部分程序会沿用系统联网策略。16.11 的词库同步仍待验证。'
    }
    $sections=@(
        @{Title='安装前';Lines=@(
            '请将向导与 sg-r4-core.exe 放在同一目录。先保存工作，另存一份常用词库和皮肤。已有安装请点「重新检测」，核对版本和目录。遇到文件占用，关闭相关程序，必要时重启再试。'
            '安装会关闭搜狗进程，替换系统输入文件，更改默认输入法、防火墙和 hosts。需要逐项核对时，勾选「逐步确认安装」。'
        )}
        @{Title='联网与组件';Lines=@(
            $network
            '联网限制仅覆盖已知目标。如需恢复联网，请用同版本可加组件版打开「维护管理」。确认词库和皮肤已保存在本机后，才使用「断网并清理」移除联网组件和缓存。'
        )}
        @{Title='试打与修复';Lines=@(
            '按提示重启后，进入「试打与工具」，按 Win + 空格选搜狗，输入 nihao，按空格选「你好」。在记事本中再试一次，确认能显示候选并输入中文。'
            '若只能打英文，请检查 Caps Lock，轻按 Shift 切换中英文。仍有异常时，查看日志，再用同版本安装器打开「维护管理」中的「一键修复」。'
        )}
        @{Title='中断与卸载';Lines=@(
            '安装中断后先查看日志，保留备份。若检测到未完成的安装，使用「维护管理」中的「恢复中断」撤销未完成的操作。'
            '移除已完成的安装时请选择「卸载」。默认保留个人资料，勾选删除并再次确认后才会清理。请先备份需要保留的文件。'
        )}
    )
    $guide=[Windows.Forms.Form]::new()
    $guide.Text='安装说明'
    $guide.Icon=$f.Icon
    $guide.StartPosition='CenterParent'
    $guide.FormBorderStyle='FixedDialog'
    $guide.MaximizeBox=$false
    $guide.MinimizeBox=$false
    $guide.ShowInTaskbar=$false
    $guide.AutoScaleMode='None'
    $guide.BackColor=Ink 'FFFFFF'
    $screen=[Windows.Forms.Screen]::FromControl($f).WorkingArea
    $gw=[Math]::Min(668,$screen.Width-36)
    $gh=[Math]::Min(560,$screen.Height-72)
    $guide.ClientSize=[Drawing.Size]::new($gw,$gh)
    $headline="搜狗拼音 $short  ·  $edition"
    [void](Part $guide Label 23 10 ($gw-46) 40 $headline 15 '162936' $true)
    $viewport=Part $guide Panel 0 105 $gw ($gh-169)
    $viewport.BackColor=Ink 'F3F6F8'
    $viewport.AutoScroll=$true
    $viewport.TabStop=$true
    $viewport.SuspendLayout()
    $nw=[int][Math]::Floor(($gw-72)/4)
    $cw=$gw-48-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth
    $tw=$cw-40
    $y=16
    $all=@($headline,'')
    $i=0
    foreach($section in $sections){
        $jump=ActionButton $guide (24+($nw+8)*$i) 54 $nw 36 $section.Title tint
        $jump.Tag=@{Pane=$viewport;Offset=($y-16)}
        $jump.Add_Click({
            $this.Tag.Pane.AutoScrollPosition=[Drawing.Point]::new(0,$this.Tag.Offset)
            [void]$this.Tag.Pane.Focus()
        })
        $card=Part $viewport Surface 24 $y $cw 200
        [void](Part $card Label 18 10 $tw 32 $section.Title 12 $accent $true)
        $cy=50
        foreach($line in $section.Lines){
            $label=Part $card Label 18 $cy $tw 40 $line 10.5 '354B59'
            $label.TextAlign='TopLeft'
            $label.Height=$label.GetPreferredSize([Drawing.Size]::new(($tw-6),0)).Height+4
            $cy+=$label.Height+8
        }
        $card.Height=$cy+5
        $y+=$card.Height+12
        $all+=$section.Title
        $all+=$section.Lines
        $all+=''
        $i++
    }
    $viewport.AutoScrollMinSize=[Drawing.Size]::new(0,($y+4))
    $viewport.ResumeLayout($true)
    $copy=ActionButton $guide 20 ($gh-51) 120 38 '复制说明' quiet
    $copy.Tag=$all -join [Environment]::NewLine
    $copy.Add_Click({
        try{[Windows.Forms.Clipboard]::SetText($this.Tag);$this.Text='已复制'}
        catch{$this.Text='复制失败，重试'}
    })
    $dismiss=ActionButton $guide ($gw-134) ($gh-51) 110 38 '关闭' primary
    $dismiss.DialogResult='Cancel'
    $guide.CancelButton=$dismiss
    return $guide
}
$btnPlan.Add_Click({
    $guide=New-SgGuide
    try{[void]$guide.ShowDialog($f)}finally{$guide.Dispose()}
})

$script:busy=$false
Set-SgView 0
$f.ResumeLayout($true)

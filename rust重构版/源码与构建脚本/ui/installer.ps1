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
function Part($parent,$kind,$x,$y,$width,$height,$title='',$fontSize=10,$color='22313F',$bold=$false){
    $control=switch($kind){
        'Button' { [SgSetup.Action]::new() }
        'CheckBox' { [SgSetup.Choice]::new() }
        'Symbol' { [SgSetup.Symbol]::new() }
        'Keycap' { [SgSetup.Keycap]::new() }
        'Surface' { [SgSetup.Surface]::new() }
        'ProgressBar' { [SgSetup.Meter]::new() }
        default { New-Object ('Windows.Forms.'+$kind) }
    }
    $control.SetBounds($x,$y,$width,$height)
    $control.ForeColor=Ink $color
    $control.Font=UiFont ($fontSize * 4/3) $bold
    if($kind -in 'Button','CheckBox'){$control.Accent=Ink $accent}
    if($kind -in 'Label','LinkLabel'){
        $control.TextAlign='MiddleLeft'
        $control.BackColor=[Drawing.Color]::Transparent
        $control.UseMnemonic=$false
    }
    # 页面继承窗口底色，表单输入区和卡片保留白底。
    if($kind -eq 'Panel'){$control.BackColor=$parent.BackColor}
    if($kind -eq 'Surface'){$control.BackColor=[Drawing.Color]::White}
    $control.Text=$title
    $parent.Controls.Add($control)
    return $control
}
function ActionButton($parent,$x,$y,$width,$height,$text,$style='outline',[int]$icon=0){
    $strong=$style -in 'primary','tab','tint'
    $button=Part $parent Button $x $y $width $height $text 10.5 '354553' $strong
    $button.Kind=$style
    $button.BackColor=[Drawing.Color]::White
    if($icon){$button.Glyph=[string][char]$icon}
    switch($style){
        'primary' {$button.BackColor=Ink $accent;$button.ForeColor=Ink 'FFFFFF';$button.Font=UiFont 16 $true}
        'quiet' {$button.ForeColor=Ink '566673';$button.Font=UiFont 13}
        'link' {$button.ForeColor=Ink $accent;$button.Font=UiFont 13.5}
        'tab' {$button.ForeColor=Ink '687681'}
        'tint' {$button.BackColor=Ink $tint;$button.ForeColor=Ink $accent}
        'danger' {$button.BackColor=Ink 'FCEEF0';$button.ForeColor=Ink 'AD3441'}
    }
    return $button
}
function UiGlyph($parent,[int]$x,[int]$y,[int]$size,[int]$code,[string]$color){
    $label=Part $parent Symbol $x $y ($size+8) ($size+8) ([string][char]$code) 10 $color
    $label.BackColor=[Drawing.Color]::Transparent
    $label.Font=UiFont $size $false 'Segoe MDL2 Assets'
    $label.TextAlign='MiddleCenter'
    $label.AccessibleRole='None'
}
function Separator($parent,[int]$x,[int]$y,[int]$width){
    $rule=Part $parent Panel $x $y $width 1
    $rule.BackColor=[SgSetup.Outlines]::Divider
}
function InputLine($parent,$x,$y,$width,$height,$fontSize,[int]$icon=0){
    $frame=Part $parent Surface $x $y $width $height
    $frame.Edge=[SgSetup.Outlines]::Field
    $frame.Radius=12
    $leftPadding=15
    if ($icon) {
        UiGlyph $frame 12 ([int](($height-26)/2)) 18 $icon $accent
        $leftPadding = 45
    }
    $textBox=Part $frame TextBox $leftPadding 0 ($width-$leftPadding-14) ($height-10) '' $fontSize '223442'
    $textBox.BorderStyle='None'
    $textBox.BackColor=$frame.BackColor
    $textBox.AutoSize=$true
    $textBox.Top=[int](($height-$textBox.PreferredHeight)/2)
    $textBox.Add_Enter({$this.Parent.Edge=Ink $accent;$this.Parent.Invalidate()})
    $textBox.Add_Leave({$this.Parent.Edge=[SgSetup.Outlines]::Field;$this.Parent.Invalidate()})
    $frame.Add_Click({foreach($child in $this.Controls){if($child -is [Windows.Forms.TextBox]){[void]$child.Focus()}}})
    return $textBox
}

$accent='__COLOR__'
$tint='__TINT__'
$edition=if($IsFull){'可加组件版'}else{'无组件版'}
$versionLabel='__LABEL__'
$creditURL='__URL__'
$screen=[Windows.Forms.Screen]::FromPoint([Windows.Forms.Cursor]::Position).WorkingArea
# 小屏先收起插画，再缩减导航和页脚留白，保留全部操作和键盘焦点。
$contentWidth = 604
$artWidth = [Math]::Min(384, $screen.Width - $contentWidth - 48)
if ($artWidth -lt 250) { $artWidth=0 }
$compact = $screen.Height -lt 656
$navHeight = if ($compact) { 54 } else { 78 }
$footerHeight = if ($compact) { 42 } else { 64 }
$pageHeight = 492
$height = $navHeight + $pageHeight + $footerHeight
$mainWindow=[SgSetup.Window]::new($false,$true)
$mainWindow.BackColor=Ink '__PAPER__'
$mainWindow.SuspendLayout()
$mainWindow.Text="搜狗拼音 $versionLabel · 安装与维护"
$mainWindow.Font=UiFont 14
$mainWindow.StartPosition='CenterScreen'
$mainWindow.AutoScaleMode='None'
# 小屏滚动条留在内容面板内，窗口外的阴影交给 Windows 绘制。
$viewHeight=[Math]::Min($height,$screen.Height-10)
$scrollbarWidth=if($viewHeight -lt $height){[Windows.Forms.SystemInformation]::VerticalScrollBarWidth}else{0}
$viewWidth=[Math]::Min(($artWidth+$contentWidth+$scrollbarWidth),($screen.Width-10))
$mainWindow.Size=[Drawing.Size]::new(($viewWidth+2),($viewHeight+2))
$mainPane=Part $mainWindow Panel 1 1 $viewWidth $viewHeight
$mainPane.AutoScroll=$true
$mainPane.AutoScrollMinSize=[Drawing.Size]::new(($artWidth+$contentWidth),$height)
try{$mainWindow.Icon=[Drawing.Icon]::ExtractAssociatedIcon($exePath)}catch{}

$art=Part $mainPane Panel 0 0 ([Math]::Max(1,$artWidth)) $height
$art.Visible=($artWidth -gt 0)
$art.AccessibleName='冬日限定插画'
$art.TabIndex=4
$artStream=[IO.MemoryStream]::new([Convert]::FromBase64String('__ART__'))
$original=[Drawing.Bitmap]::new($artStream)
try {
    $anchor=[single]::Parse('__ANCHOR__',[Globalization.CultureInfo]::InvariantCulture)
    $art.BackgroundImage=[SgSetup.Artwork]::Cover($original,$artWidth,$height,$anchor,(Ink $accent),$mainWindow.BackColor)
    $art.BackgroundImageLayout='None'
} finally { $original.Dispose(); $artStream.Dispose() }
$posterTextWidth=[Math]::Max(202,$artWidth-42)
$info=Part $art Label 28 ($height-88) $posterTextWidth 22 "R4    /    $VER" 10 'FFFFFF'
$info.Font=UiFont 13 $true 'Segoe UI'
$info.TextAlign='MiddleCenter'
$mainWindow.EnableDrag($art)
$mainWindow.EnableDrag($info)
$credit=Part $art LinkLabel 28 ($height-60) $posterTextWidth 24 '插画  __CREDIT__  ↗' 9
$credit.TextAlign='MiddleCenter'
$credit.LinkColor=Ink 'E7EFF4'
$credit.ActiveLinkColor=Ink 'FFFFFF'
$credit.LinkBehavior='HoverUnderline'
$credit.Add_LinkClicked({try{Start-Process -FilePath $creditURL -ErrorAction Stop}catch{$status.Text=$_.Exception.Message}})

# 导航和窗口按钮分开，在安装期间仍允许最小化。关闭操作继续经过 FormClosing。
$body=Part $mainPane Panel $artWidth 0 $contentWidth $height
$body.TabIndex=0
$mainWindow.EnableDrag($body)
$barTop=Part $body Panel 0 0 502 $navHeight
$barTop.TabIndex=0
$mainWindow.EnableDrag($barTop)
$barCenter=[int]($navHeight/2)
$tabs=Part $barTop Surface 36 ($barCenter-23) 348 46
$tabs.BackColor=Ink 'F1F4F8'
$tabs.Radius=11
$tabInstall=ActionButton $tabs 4 4 108 38 '安装向导' tab 0xE896
$tabTools=ActionButton $tabs 112 4 124 38 '试打与工具' tab 0xE765
$tabCare=ActionButton $tabs 236 4 108 38 '维护管理' tab 0xE90F
$btnPlan=ActionButton $barTop 397 ($barCenter-18) 98 36 '安装说明' quiet 0xE897
$divider=Part $body Panel 502 ($barCenter-9) 1 18
$divider.BackColor=[SgSetup.Outlines]::Divider
$mainWindow.AddCaptionButtons($body,20,($barCenter-17))
$top=Part $body Panel 0 $navHeight $contentWidth $pageHeight
$top.TabIndex=1
$tools=Part $body Panel 0 $navHeight $contentWidth $pageHeight
$foot=Part $body Panel 0 $navHeight $contentWidth $pageHeight
$flow=Part $body Panel 0 $navHeight $contentWidth $pageHeight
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
$mainWindow.KeyPreview=$true
$mainWindow.Add_KeyDown({
    param($sender,$eventArgs)
    if($eventArgs.Control -and $eventArgs.KeyCode -eq 'Tab' -and !$script:busy){
        $jump=if($eventArgs.Shift){2}else{1}
        Set-SgView (($script:uiPage+$jump)%3)
        $eventArgs.SuppressKeyPress=$true
    }
})

# 安装页保持 36 像素左右边距。版本和包型共用首行，下一行展示本机状态。
$left = 36
$rowWidth = $top.Width - 2 * $left
# 不写死版本号的文字宽度，避免字体替换后标题折行或被包型标签挡住。
$brand = Part $top Keycap $left 13 62 65 '' 10 $accent
$brand.AccessibleName = '拼音'
$title = Part $top Label 109 4 300 46 "搜狗拼音 $versionLabel" 22 '17283E' $true
$title.Width = $title.GetPreferredSize([Drawing.Size]::Empty).Width + 4
$badgeWidth = if ($IsFull) { 100 } else { 86 }
$badge = Part $top Surface ($title.Right + 6) 15 $badgeWidth 28
$badge.BackColor = Ink $tint
$badge.Radius = 12
$badgeText = Part $badge Label 6 2 ($badge.Width-12) 24 $edition 9.5 $accent $true
$badgeText.TextAlign = 'MiddleCenter'
$stateDot = Part $top Surface 114 61 8 8
$stateDot.Radius = 4
$state = Part $top Label 128 50 330 31 '' 10 '576B81'
$btnDetect = ActionButton $top 460 47 115 36 '重新检测' link 0xE72C
foreach ($grip in $top,$brand,$title,$badgeText,$state) { $mainWindow.EnableDrag($grip) }

[void](Part $top Label 34 103 240 26 '安装位置' 11.4 '22334A' $true)
$installPathBox = InputLine $top $left 137 $rowWidth 50 10.6 0xE8B7
$installPathBox.Name = 'InstallDirectory'
$installPathBox.AccessibleName = '安装位置'
$installPathBox.Text = $DefDest
$installPathBox.Width = $rowWidth-164
$pathRule = Part $installPathBox.Parent Panel ($rowWidth-109) 14 1 22
$pathRule.BackColor = [SgSetup.Outlines]::Divider
$browseFolderButton = ActionButton $installPathBox.Parent ($rowWidth-103) 6 96 38 '更改目录' link

# 两种包型共用相同的下方提示区。组件保留系统复选框行为，整块都可点。
$chkCloud=$null;$chkOpt=$null;$chkHand=$null
if ($IsFull) {
    [void](Part $top Label 34 208 200 26 '可选组件' 11.4 '22334A' $true)
    $componentCount=Part $top Label 414 208 155 26 '' 9.7 '657683'
    $componentCount.TextAlign='MiddleRight'
    $chkCloud=Part $top CheckBox 36 244 170 82 '云同步' 10.6 '24354E' $true
    $chkCloud.Glyph=[char]0xE753
    $chkCloud.Checked=$isV11
    $chkHand=Part $top CheckBox 217 244 170 82 '手写输入' 10.6 '24354E' $true
    $chkHand.Glyph=[char]0xEDC6
    $chkOpt=Part $top CheckBox 398 244 170 82 '颜文字与富输入' 10.6 '24354E' $true
    $chkOpt.Glyph=[char]0xE899
    $cloudHint=if($isV11){'云候选可能上传输入内容。4 个程序沿用系统联网策略。'}else{'云候选可能上传输入内容。5 个程序沿用系统联网策略，词库同步待验证。'}
    $offlineHint='不选云同步时，会限制已知搜狗程序联网。'
    UiGlyph $top 34 340 16 0xEA18 '61768A'
    $optionHint=Part $top Label 61 330 510 44 '' 9.7 '536B78'
    function Update-SgComponentHint {
        $count = [int]$chkCloud.Checked + [int]$chkHand.Checked + [int]$chkOpt.Checked
        $componentCount.Text = "已选 $count / 3"
        $optionHint.Text = if ($chkCloud.Checked) { $cloudHint } else { $offlineHint }
    }
    foreach ($choice in $chkCloud,$chkHand,$chkOpt) { $choice.Add_CheckedChanged({Update-SgComponentHint}) }
    Update-SgComponentHint
} else {
    $feature = Part $top Surface $left 216 $rowWidth 144
    $feature.BackColor = Ink $tint
    $feature.Radius = 16
    $feature.Landscape = Ink $accent
    UiGlyph $feature 16 18 22 0xEA18 $accent
    [void](Part $feature Label 54 16 288 34 '本地输入，限制联网' 12.5 $accent $true)
    [void](Part $feature Label 18 59 352 25 '保留拼音双引擎、输入法设置和默认皮肤。' 10.3 '3E5865')
    [void](Part $feature Label 18 85 352 25 '不安装云同步、手写或富输入组件。' 10.3 '3E5865')
    [void](Part $feature Label 18 110 352 25 '注册前会检查防火墙规则和 hosts 设置。' 10.3 '3E5865')
}
Separator $top $left 377 $rowWidth
# 给旧版冲突、来源待核实等原因保留两行，长提示也能通过悬停查看全文。
$installNote = Part $top Label 34 381 538 43 '' 9.9 '667885'
$installNote.AutoEllipsis = $true
$chkAsk = Part $top CheckBox $left 430 205 44 '逐步确认安装' 10.5 '485C68'
$jumpCare = ActionButton $top $left 429 196 46 '前往维护管理' tint 0xE90F
$jumpCare.Visible = $false
$jumpCare.Add_Click({ Set-SgView 2 })
$installButton = ActionButton $top 306 425 262 54 '开始安装' primary 0xE72A

# 试打与工具
$trial=Part $tools Panel 0 0 $contentWidth 201
$testTitle=Part $trial Label 33 8 338 46 '试试打字' 20 '17283E' $true
$mainWindow.EnableDrag($testTitle)
$clearTest=ActionButton $trial 477 17 95 32 '清空' quiet 0xE894
$testBox=InputLine $trial 36 69 $rowWidth 67 17 0xE765
$testBox.Name='TypingTest'
$testBox.AccessibleName='试打输入框'
$testBox.ImeMode='On'
$clearTest.Add_Click({$testBox.Clear();[void]$testBox.Focus()})
$testHint=Part $trial Label 34 141 536 53 '按 Win + 空格切换到搜狗，输入 nihao，再按空格选「你好」。' 10.3 '516977'
$testHint.AutoEllipsis=$true
Separator $tools $left 202 $rowWidth
[void](Part $tools Label 34 222 136 32 '常用工具' 11.8 '223541' $true)
$editorLink=ActionButton $tools 434 222 139 32 '皮肤编辑器' link 0xE8A7
$btnOpenSet=ActionButton $tools 36 271 170 58 '输入法设置' outline 0xE713
$btnDict=ActionButton $tools 217 271 170 58 '导入词库' outline 0xE8B5
$localSkin=ActionButton $tools 398 271 170 58 '本地皮肤目录' outline 0xE8B7
$btnOpenCloud=$null;$btnHand=$null
if($IsFull){
    $btnSkins=ActionButton $tools 36 341 170 58 '皮肤官网' outline 0xE774
    $btnHand=ActionButton $tools 217 341 170 58 '打开手写' outline 0xEDC6
    $btnOpenCloud=ActionButton $tools 398 341 170 58 '登录云同步' outline 0xE753
}else{
    $btnSkins=ActionButton $tools 36 341 170 58 '导入 .ssf' outline 0xEB9F
    [void](Part $tools Label 224 341 344 58 '选择本地 .ssf 文件，应用新的输入法皮肤。' 10 '566D78')
}
$toolsHint=Part $tools Label 34 409 536 66 '' 10.2 '526977'
$toolsHint.AutoEllipsis=$true

function New-CareAction($Parent, [int]$X, [int]$Y, $Title, $Note, [int]$Icon) {
    $button=ActionButton $Parent $X $Y 259 79 $Title outline $Icon
    $button.Font=UiFont 15 $true
    $button.Subtitle=$Note
    $button.AccessibleDescription=$Note
    return $button
}

# 维护页只有检测到残留时才显示文件列表。重试不提供删除资料的选项。
$careHeading = Part $foot Label 33 8 358 46 '维护管理' 20 '17283E' $true
$mainWindow.EnableDrag($careHeading)
$btnReboot=ActionButton $foot 446 14 130 35 '重启电脑' quiet 0xE777
$status=Part $foot Label 34 56 535 48 '' 10.3 '526977'
$status.AutoEllipsis=$true
$careActions=Part $foot Panel 36 124 $rowWidth 199
$btnRepair=New-CareAction $careActions 0 0 '一键修复' '修复输入服务和程序文件' 0xE90F
$btnUndo=New-CareAction $careActions 273 0 '恢复中断' '撤销上次未完成的安装' 0xE7A7
$btnRestrict=New-CareAction $careActions 0 95 '断网并清理' '限制联网，移除云组件和缓存' 0xE774
$btnNetwork=$null
if($IsFull){
    $btnNetwork=New-CareAction $careActions 273 95 '恢复联网' '补回云组件并恢复联网' 0xE968
}else{
    $localOnly=Part $careActions Surface 273 95 259 79
    $localOnly.BackColor=Ink $tint
    [void](Part $localOnly Label 16 9 226 60 '需要恢复联网时，请打开同版本的可加组件安装包。' 10.2 '3E5865')
}
$retryCard=Part $foot Surface $left 113 $rowWidth 211
$retryCard.BackColor=Ink 'F4F7FA'
$retryCard.Radius=15
$retryCard.Visible=$false
$retryTitle=Part $retryCard Label 17 12 192 29 '待核对的文件' 11 '223541' $true
$retryPath=Part $retryCard Label 211 12 302 29 '' 10 '42556A'
$retryPath.TextAlign='MiddleRight'
$retryPath.AutoEllipsis=$true
$pendingRows=@()
foreach($offset in 50,101,152){
    $row=Part $retryCard Surface 16 $offset 500 44
    $row.Radius=9
    UiGlyph $row 9 9 16 0xE8A5 $accent
    $name=Part $row Label 43 0 438 44 '' 10.2 '324D5F'
    $name.AutoEllipsis=$true
    $pendingRows+=$name
}
$removeBox=Part $foot Surface 36 345 $rowWidth 122
$removeBox.BackColor=Ink 'FFF5F5'
$removeBox.Radius=14
$removeTitle=Part $removeBox Label 18 13 324 28 '卸载输入法' 11 '792E3E' $true
$btnRemove=ActionButton $removeBox 377 36 135 50 '卸载' danger 0xE74D
$btnRemove.BackColor=Ink 'FFE4E8'
$chkPurge=Part $removeBox CheckBox 20 44 344 30 '同时删除本地词库、皮肤等个人资料' 10 '863546'
$chkPurge.Checked=$false
$chkPurge.Enabled=$false
$removeNote=Part $removeBox Label 18 78 345 28 '默认保留个人资料，清除前会再次确认。' 9.5 '657784'

function Set-SgRemovalView([bool]$Retry, $Present, [bool]$Interrupted, [string]$Directory) {
    $retryPath.Text = $Directory
    $tipEntry.SetToolTip($retryPath,$Directory)
    $jumpCare.Visible = $Retry -or $Interrupted
    $chkAsk.Visible = !$jumpCare.Visible -and !$Retry -and !$Interrupted
    $showList = $Retry -and !$Interrupted
    $careActions.Visible = !$showList
    $retryCard.Visible = $showList
    $chkPurge.Visible = !$Retry
    $careHeading.Text = if ($showList) { '完成上次卸载' } else { '维护管理' }
    $removeBox.BackColor = if ($Retry) { Ink $tint } else { Ink 'FFF5F5' }
    $removeTitle.ForeColor = if ($Retry) { Ink $accent } else { Ink '792E3E' }
    $btnRemove.Kind = if ($Retry) { 'primary' } else { 'danger' }
    $btnRemove.BackColor = if ($Retry) { Ink $accent } else { Ink 'FFE4E8' }
    $btnRemove.ForeColor = if ($Retry) { Ink 'FFFFFF' } else { Ink 'A52F43' }
    $btnRemove.Glyph = if ($Retry) { [char]0xE72A } else { [char]0xE74D }
    $btnRemove.Invalidate()
    if (!$Retry) {
        $removeTitle.Text = '卸载输入法'
        $removeNote.SetBounds(18,78,345,28)
        $removeNote.Text = '默认保留个人资料，清除前会再次确认。'
        return
    }
    $removeTitle.Text = '仅清理已核实的安装文件'
    $removeNote.SetBounds(18,45,338,57)
    $removeNote.Text = '先核对清单，确认后再移除文件。保留个人词库、皮肤和日志。'
    $entries = @($Present | Where-Object { $_ })
    $retryTitle.Text = if ($entries.Count) { "待核对的文件   ·   $($entries.Count) 项" } else { '待核对的卸载清单' }
    if (!$entries.Count) { $entries = @('SGAI-files.json') }
    for ($i=0; $i -lt $pendingRows.Count; $i++) {
        $item = $pendingRows[$i]
        $item.Parent.Visible = $i -lt $entries.Count
        $item.Text = if ($i -eq 2 -and $entries.Count -gt 3) { "另有 $($entries.Count-2) 项，继续卸载时查看详情" }
            elseif ($i -lt $entries.Count) { $entries[$i] } else { '' }
    }
}

# The activity view takes the place of the previous page until the operation ends.
$activityIcon=Part $flow Surface 263 54 78 78
$activityIcon.Radius=39
$activityIcon.BackColor=Ink $tint
UiGlyph $activityIcon 19 19 32 0xE896 $accent
function Set-ActivityIcon([int]$Code,[bool]$Warning=$false){
    $color=if($Warning){Ink 'AA4923'}else{Ink $accent}
    $activityIcon.BackColor=if($Warning){Ink 'FFF0E8'}else{Ink $tint}
    $activityIcon.Controls[0].ForeColor=$color
    $activityIcon.Controls[0].Text=[string][char]$Code
    $stepInfo.ForeColor=$color
    $progress.Accent=$color
    $progress.Invalidate()
}
$planTitle=Part $flow Label 36 145 532 43 '安装进度' 19 '162936' $true
$planTitle.TextAlign='MiddleCenter'
$stepInfo=Part $flow Label 36 196 532 31 '准备中' 11 $accent $true
$stepInfo.TextAlign='MiddleCenter'
$progress=Part $flow ProgressBar 54 248 496 10
$progress.Maximum=12
$progress.Accent=Ink $accent
$progress.AccessibleName='当前操作进度'
$progress.Style='Continuous'
$lastLine=Part $flow Label 36 268 532 70 '' 10.4 '425B68'
$lastLine.TextAlign='MiddleCenter'
$lastLine.AutoEllipsis=$true
$summary=Part $flow Label 36 341 532 42 '' 9.5 '647987'
$summary.TextAlign='MiddleCenter'
$summary.AutoEllipsis=$true
$backHome=ActionButton $flow 190 406 224 48 '返回安装向导' primary 0xE72A
$backHome.Add_Click({
    if(!$script:busy){
        if($script:phase -eq 'done'){Set-SgView 1}
        elseif($script:phase -in 'failed','reboot','check'){Set-SgView 2}
        else{Set-SgView 0}
    }
})

# 页脚的三个入口各自保留键盘焦点。
$footer = $navHeight + $pageHeight
$linkY = $footer + [int](($footerHeight-32)/2)
$btnLog=ActionButton $body 23 $linkY 110 32 '查看日志' quiet 0xE8A5
$modCheck=ActionButton $body 312 $linkY 126 32 '检查更新' quiet 0xE895
$repo=Part $body LinkLabel 450 $linkY 119 32 'GitHub 仓库 ↗' 9.8
$repo.TextAlign='MiddleRight'
$repo.LinkColor=Ink '546875'
$repo.ActiveLinkColor=Ink $accent
$repo.LinkBehavior='HoverUnderline'
$tipEntry=New-Object Windows.Forms.ToolTip
# 这里只创建确认窗口。返回值由宿主判断，预览和关闭窗口都不触发卸载。
function New-SgRemovalDialog([string]$Version, [string]$Dir, [bool]$Purge) {
    $dlg=[SgSetup.Window]::new($false,$false)
    $dlg.Text=if($Purge){'确认卸载并删除数据'}else{'确认卸载'}
    $dlg.Icon=$mainWindow.Icon
    $dlg.BackColor=$mainWindow.BackColor
    $dlg.StartPosition='CenterParent'
    $dlg.ShowInTaskbar=$false
    $dlg.ClientSize=[Drawing.Size]::new(562,326)
    $dlg.AddCaptionButtons($dlg,16,15)
    $heading=Part $dlg Label 23 13 472 38 $dlg.Text 15 '192A3E' $true
    $dlg.EnableDrag($heading)
    [void](Part $dlg Label 24 58 510 26 "已安装搜狗拼音  $Version" 11 '24384C' $true)
    $location=Part $dlg Label 24 84 510 22 $Dir 10 '566678'
    $location.AutoEllipsis=$true
    $panel=Part $dlg Surface 24 120 514 122
    $panel.Radius=14
    if($Purge){
        $panel.BackColor=Ink 'FFF1F0'
        $tone='B3142C'
        $warning='词库和个人设置将被删除，无法撤销'
        $detail='卸载程序并删除当前用户的本地词库、设置、皮肤、缓存及本输入法的共享资料。保留历史皮肤备份。其他用户的个人目录、外部自存文件和云端数据不受影响。'
    }else{
        $panel.BackColor=Ink $tint
        $tone=$accent
        $warning='保留个人词库和默认皮肤目录中的皮肤'
        $detail='将关闭搜狗、移除本版程序、输入法登记和本项目的网络规则。请先保存工作，卸载后重启电脑。'
    }
    UiGlyph $panel 13 13 19 $(if($Purge){0xE7BA}else{0xE946}) $tone
    [void](Part $panel Label 49 12 451 28 $warning 11 $tone $true)
    $explanation=Part $panel Label 49 45 446 70 $detail 10 '42556A'
    $explanation.TextAlign='TopLeft'
    $no=ActionButton $dlg 258 262 104 42 '取消'
    $yes=ActionButton $dlg 374 262 164 42 $(if($Purge){'确认卸载并删除'}else{'确认卸载'}) danger 0xE74D
    $no.DialogResult='Cancel'
    $yes.DialogResult='Yes'
    # 回车与 Esc 都默认取消。删除资料必须由用户主动选择确认。
    $dlg.CancelButton=$no
    $dlg.AcceptButton=$no
    $dlg.ActiveControl=$no
    return $dlg
}

function New-SgLogWindow([string]$Content, [string]$Source) {
    $work = [Windows.Forms.Screen]::FromControl($mainWindow).WorkingArea
    $size = [Drawing.Size]::new([Math]::Min(792,$work.Width-36), [Math]::Min(568,$work.Height-40))
    $window = [SgSetup.LogWindow]::new($Content, $VER, $edition, $Source, (Ink $accent), $size)
    $window.Icon = $mainWindow.Icon
    $window.BackColor = $mainWindow.BackColor
    return $window
}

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
            '安装核心已内置，直接打开安装包即可。先保存工作，另存一份常用词库和皮肤。已有安装请点「重新检测」，核对版本和目录。遇到文件占用，关闭相关程序，必要时重启再试。'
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
            '遇到文件占用时关闭向导，重启后打开同一版本的安装包，选择「继续卸载」。这一步不删除个人资料。'
            '移除已完成的安装时请选择「卸载」。默认保留个人资料，勾选删除并再次确认后才会清理。请先备份需要保留的文件。'
        )}
    )
    $guide=[SgSetup.Window]::new($false,$false)
    $guide.Text='安装说明'
    $guide.Icon=$mainWindow.Icon
    $guide.StartPosition='CenterParent'
    $guide.MaximizeBox=$false
    $guide.MinimizeBox=$false
    $guide.ShowInTaskbar=$false
    $guide.AutoScaleMode='None'
    $guide.BackColor=$mainWindow.BackColor
    $screen=[Windows.Forms.Screen]::FromControl($mainWindow).WorkingArea
    $gw=[Math]::Min(668,$screen.Width-36)
    $gh=[Math]::Min(560,$screen.Height-72)
    $guide.ClientSize=[Drawing.Size]::new($gw,$gh)
    $headline="搜狗拼音 $versionLabel  ·  $edition"
    $guide.AddCaptionButtons($guide,16,10)
    $head=Part $guide Label 22 9 ($gw-83) 40 $headline 15 '162936' $true
    $guide.EnableDrag($head)
    $viewport=Part $guide Panel 1 105 ($gw-2) ($gh-169)
    $viewport.BackColor=Ink 'F3F6F8'
    $viewport.AutoScroll=$true
    $viewport.TabStop=$true
    $viewport.SuspendLayout()
    $nw=[int][Math]::Floor(($gw-72)/4)
    $cw=$viewport.Width-48-[Windows.Forms.SystemInformation]::VerticalScrollBarWidth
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
    try{[void]$guide.ShowDialog($mainWindow)}finally{$guide.Dispose()}
})

$script:busy=$false
Set-SgView 0
$mainWindow.ResumeLayout($true)

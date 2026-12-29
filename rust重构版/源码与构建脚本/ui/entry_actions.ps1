# 只根据检测状态刷新操作入口。点击时由 setup_gui.ps1 重新检查目标和权限。
# 换目录或换版本时取消上次的资料清理选择。继续卸载始终只处理程序文件。
function Update-SgRemovalActions($detected, [bool]$canMaintain, [bool]$pendingInstall, [bool]$missingCore) {
    $kind = $detected.Kind
    $purgeTarget=$detected.Version+'|'+$detected.Dir
    $canPurge=($canMaintain -and [IO.File]::Exists((Join-Path $detected.Dir 'SGAI-files.json')))
    if(!$canPurge -or $script:lastPurgeTarget -ne $purgeTarget){$chkPurge.Checked=$false}
    $script:lastPurgeTarget=$purgeTarget
    $chkPurge.Enabled=[bool]$canPurge
    $retry = $kind -eq 'RemovalPending'
    $btnRemove.Text = if ($retry) { '继续卸载' } else { '卸载' }
    # 清理时路径和清单绑定，避免界面显示的位置与实际核对的目录不一致。
    $installPathBox.ReadOnly = $retry
    $browseFolderButton.Enabled = !$retry
    if ($retry -and $installPathBox.Text -ne $detected.Dir) { $installPathBox.Text = $detected.Dir }
    Set-SgRemovalView $retry $detected.Present $pendingInstall $detected.Dir
    $removeWhy = if ($missingCore -and $kind -in 'Same','OtherMod','RemovalPending') { '内置安装核心不可用，请重新获取完整安装包。' }
        elseif ($kind -eq 'LegacyRust') { $detected.Reason }
        elseif ($retry -and $pendingInstall) { '请先在本页恢复中断的安装。' }
        elseif ($kind -notin 'Same','Official','OtherMod','Ambiguous','RemovalPending') { '未找到可卸载的搜狗版本。' }
        else { '' }
    Set-SgAction $btnRemove $removeWhy
}

# 按优先级返回一条提示，避免多次覆盖按钮旁的文字和悬停说明。
function Get-SgToolsHint($kind, $installedVersion, $blockReason, $restartWarning, $hasEntry, $missingComponent) {
    if ($restartWarning -and $kind -eq 'Same') { return '请先重启电脑再试打或修复。仍可查看日志或断网并清理。' }
    if ($blockReason) { return $blockReason }
    if ($kind -eq 'OtherMod') { return "当前 $installedVersion 精简版。设置和卸载针对当前版本，换装 $versionLabel 后请重启。" }
    if ($kind -eq 'Official') { return '已识别官方版。转换时会隔离推广、升级器和已知模型，保留用户数据。' }
    if ($kind -eq 'Same' -and $script:policyHint -eq 'Restricted') {
        if (!$IsFull) { return '已阻止搜狗联网。可导入 .ssf，恢复联网请使用同版可加组件安装器。' }
        return '已阻止搜狗联网。点「恢复联网」补回云组件，再点「登录云同步」。'
    }
    if ($kind -eq 'Same' -and $script:policyHint -eq 'Cloud') {
        return '已检测到云联网配置。登录、核对词库并下载皮肤后，请关闭设置并点「断网并清理」。'
    }
    if (!$hasEntry) { return '安装后可打开设置和试打。灰色项目可点击查看启用方法。' }
    if ($IsFull -and $missingComponent) { return '云组件可点「恢复联网」补回。添加手写请勾选后重新安装。' }
    return '可打开设置检查候选和外观，或在上方直接试打。'
}

# 让安装按钮、提示文字和状态圆点使用同一份检测结果。
function Update-SgInstallHeader($detected, $installedVersion, $hasEntry, $blockReason, $restartWarning, $pendingInstall) {
    $kind = $detected.Kind
    $stateDot.BackColor = if ($blockReason -or $restartWarning) { Ink 'D87539' } else { Ink $accent }
    $state.Text=switch($kind){
        'Official' {"已装官方版  $installedVersion"}
        'Same' {"已装精简版  $installedVersion"}
        'OtherMod' {"已装精简版  $installedVersion"}
        'RemovalPending' {"卸载待完成  $installedVersion"}
        'LegacyRust' {"旧版 Rust 安装记录  $installedVersion"}
        'Ambiguous' {"来源待核实  $installedVersion"}
        'Trace' {'仅检测到历史记录'}
        default {if($hasEntry){"已找到  $versionLabel"}else{'未检测到搜狗输入法，可全新安装'}}
    }
    # 禁用时直接说明下一步，避免只显示灰色的「开始安装」。
    $installButton.Text = if ($pendingInstall) { '请先恢复中断' }
        elseif ($kind -eq 'RemovalPending') { '请先完成卸载' }
        elseif ($kind -eq 'LegacyRust') { '请先处理旧版' }
        elseif ($kind -eq 'Ambiguous') { '请先核实来源' }
        elseif ($kind -eq 'Official') { "转为 $versionLabel 精简版" }
        elseif ($kind -eq 'Same') { '重新安装' }
        elseif ($kind -eq 'OtherMod') { "安装 $versionLabel" }
        else { '开始安装' }
    $tipEntry.SetToolTip($state,($state.Text+'  '+$detected.Version+[Environment]::NewLine+$detected.Dir+[Environment]::NewLine+$detected.Reason))
    Set-SgAction $installButton $blockReason
    $installNote.ForeColor=if($blockReason -or $restartWarning){Ink 'A34423'}else{Ink '617482'}
    $installNote.Text=if($blockReason){$blockReason}elseif($restartWarning){$restartWarning}
        elseif($kind -eq 'Official'){'将保留个人词库和皮肤，并备份已识别的旧版组件。'}
        elseif($kind -eq 'OtherMod'){'换装前请另存个人词库和皮肤，完成后重启电脑。'}
        elseif($kind -eq 'Same'){'重装会移除未选择的组件，保留个人词库和皮肤。'}
        else{'安装将修改系统输入服务，并把搜狗设为当前账户的默认输入法。'}
    $tipEntry.SetToolTip($installNote,$installNote.Text)
}

function Update-EntryButtons {
    if($script:busy){return}
    $destination = Resolve-DestPath $installPathBox.Text
    # 已登记的安装只认原目录。仅当上次结果允许手动选址时才按新路径重新检测。
    $pathChanged = $script:sgProbe.Kind -in 'None','Trace','Ambiguous' -and
                   $destination.dest -ne $script:sgProbe.Dir
    if ($destination.ok -and (!$script:sgProbe -or $pathChanged)) {
        $script:sgProbe = Get-SgInstallState $destination.dest $VER
    }
    $detected=$script:sgProbe
    $entryPaths=Get-EntryPaths
    $kind=$detected.Kind
    $installedVersion=if($detected.Version){($detected.Version.Split('.')[0..1] -join '.')}else{''}
    $blockReason=''
    if(!$destination.ok){$blockReason=$destination.why}
    elseif($kind -eq 'OtherMod' -and $detected.Version -notin '11.0.0.4909','16.11.0.6387'){$blockReason='该版本未验证，请先用原版卸载程序卸载。'}
    elseif($kind -in 'Ambiguous','LegacyRust','RemovalPending'){$blockReason=$detected.Reason}
    elseif($kind -in 'Same','Official','OtherMod' -and $destination.dest -ne $detected.Dir){$blockReason='请点击「重新检测」回到已登记的安装位置。'}
    $restartWarning=if($kind -in 'Same','Trace','None' -and $script:runtimeWarning){$script:runtimeWarning}else{''}
    if(!$blockReason -and $restartWarning -and $script:phase -eq 'reboot'){$blockReason=$restartWarning}
    $missingCore = $null -eq $script:SgCoreImage
    if ($missingCore) { $blockReason = '内置安装核心不可用，请重新获取完整安装包。' }
    $pendingInstall=[IO.File]::Exists((Join-Path (Get-SgStateRoot) 'active.json'))
    if(!$blockReason -and $pendingInstall){$blockReason='上次安装尚未结束，请先在「维护管理」中选择「恢复中断」。'}
    Update-SgInstallHeader $detected $installedVersion ([bool]$entryPaths) $blockReason $restartWarning $pendingInstall

    $prerequisiteReason = if ($blockReason) { $blockReason }
        elseif (!$entryPaths) { "需要先安装 $versionLabel，或选择已有的 SogouInput 目录。" }
        else { '' }
    $cloudReason = if ($prerequisiteReason) { $prerequisiteReason }
        elseif (!$entryPaths.hasCloud -or ![IO.File]::Exists($entryPaths.sg)) {
            '本机尚无登录组件，请先使用同版可加组件安装器点「恢复联网」。'
        } else { '' }
    $handReason = if ($prerequisiteReason) { $prerequisiteReason }
        elseif (!(Test-Path -LiteralPath $entryPaths.hand -PathType Leaf)) {
            '没有安装手写。请勾选「手写输入」并重新安装。'
        } else { '' }
    $repairWhy = if ($kind -eq 'OtherMod') { "当前 $installedVersion 的修复文件在同版本安装器内。" }
        elseif ($kind -eq 'Official') { '当前为官方版，请先在安装向导中转为精简版。' }
        else { $prerequisiteReason }
    $entryWhy=if($entryPaths){''}else{'尚未找到安装目录。请先安装或点「重新检测」。'}
    Set-SgAction $btnOpenSet $entryWhy
    Set-SgAction $btnOpenCloud $cloudReason
    Set-SgAction $btnHand $handReason
    Set-SgAction $btnDict $entryWhy
    $testBox.Enabled=!$restartWarning
    Set-SgAction $localSkin $restartWarning
    if($restartWarning){
        $testHint.Text=$restartWarning
        $testHint.ForeColor=Ink '9A4008'
    }elseif($script:wasStale){
        $testHint.Text='在这里和新开的记事本中分别切换搜狗，输入 nihao，按空格选「你好」。'
        $testHint.ForeColor=Ink '4B6779'
    }
    $script:wasStale=[bool]$restartWarning
    $canMaintain = $kind -in 'Same','OtherMod' -and $entryPaths -and $detected.Version -in '11.0.0.4909','16.11.0.6387'
    Set-SgAction $btnRestrict $(if($canMaintain){''}else{'请先确认本机安装的是本项目精简版。'})
    Set-SgAction $btnRepair $(if($missingCore){$blockReason}else{$repairWhy})
    $networkReason = if ($kind -eq 'OtherMod') { "请用 $installedVersion 可加组件版恢复联网。" }
        elseif ($kind -ne 'Same' -or !$entryPaths) { '请先安装本版精简版。' }
        else { '' }
    Set-SgAction $btnNetwork $networkReason
    $retry = $kind -eq 'RemovalPending'
    Update-SgRemovalActions $detected $canMaintain $pendingInstall $missingCore
    Set-SgAction $btnUndo $(if($missingCore){$blockReason}elseif(!$pendingInstall){'未发现中断的安装。'})
    Set-SgAction $btnSkins $(if($IsFull){''}else{$entryWhy})
    $missingComponent = [bool]($handReason -or $cloudReason)
    $toolsHint.Text = Get-SgToolsHint $kind $installedVersion $blockReason $restartWarning ([bool]$entryPaths) $missingComponent
    $tipEntry.SetToolTip($toolsHint,$toolsHint.Text)
    if($blockReason){$status.Text=$blockReason;$tipEntry.SetToolTip($status,$blockReason)}
    elseif($script:phase -eq 'idle' -and !$log.TextLength){$status.Text=if($kind -eq 'Same'){'打字异常时，请点「一键修复」。修复只使用本安装器内置文件。'}else{'尚未检测到可维护的安装。可在安装向导中重新检测。'}}
    if ($retry -and !$pendingInstall -and !$missingCore) {
        $status.Text='有些文件可能仍被输入法占用。请先关闭旧向导并重启 Windows，再继续卸载。'
        $tipEntry.SetToolTip($status,$status.Text)
    }
    Update-SgOverview
}

#Requires -Version 5.1
# Test the local Rust build in a scratch tree. Never run the wizard or payload programs.
param(
    [Parameter(Mandatory=$true)][string]$Package,
    [ValidateSet('11','16')][string]$Major,
    [ValidateSet('full','lite')][string]$Variant
)
$ErrorActionPreference='Stop'
[Console]::OutputEncoding=[Text.Encoding]::UTF8
$root=Split-Path $PSScriptRoot -Parent
$source=Join-Path $root '源码与构建脚本'
$stage=Join-Path $source "pkg_stage_$Major"
$version=if($Major -eq '11'){'11.0.0.4909'}else{'16.11.0.6387'}
function Read-Ast([string]$File){
    $errors=$null
    $ast=[Management.Automation.Language.Parser]::ParseFile($File,[ref]$null,[ref]$errors)
    if($errors){throw "$File $($errors[0].Message)"}
    return $ast
}
function Find-Function($Ast,[string]$Name){
    $fn=$Ast.Find({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -eq $Name},$true)
    if(!$fn){throw "Missing function $Name"}
    return $fn.Extent.Text
}
function Assert-Order([string]$Text,[string[]]$Steps){
    $pos=-1
    foreach($step in $Steps){
        $next=$Text.IndexOf($step,[StringComparison]::Ordinal)
        if($next -le $pos){throw "Missing or out-of-order step $step"}
        $pos=$next
    }
}
function Log {}
$gui=Read-Ast (Join-Path $root "build_tmp\variant$Major\setup_gui_$($Major)_$Variant.ps1")
foreach($file in Get-ChildItem -LiteralPath $Package -Filter '*.ps1' -File){
    [void](Read-Ast $file.FullName)
}
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $source 'shared\ime_support.ps1'))))
# Only load the locally built Rust engine. Require byte-identical code in the CLI and GUI.
$local=Join-Path $root 'build_tmp\native\install_safety.ps1'
if((Get-FileHash -LiteralPath $local).Hash -ne (Get-FileHash -LiteralPath (Join-Path $Package 'install_safety.ps1')).Hash){throw 'Unexpected CLI core'}
$script:SgCoreExe=Join-Path (Split-Path $local -Parent) 'sg-r4-core.exe'
$nativeText=[IO.File]::ReadAllText($local)
if(!$gui.Extent.Text.Replace("`r",'').Contains($nativeText.Replace("`r",''))){throw 'Unexpected GUI core'}
. ([scriptblock]::Create($nativeText))
foreach($name in 'Get-SgExpanded','Get-SgRelative'){
    . ([scriptblock]::Create((Find-Function $gui $name)))
}
$uninstall = Read-Ast (Join-Path $Package 'uninstall.ps1')
Assert-Order $uninstall.Extent.Text @("Op='PlanRemoval'", "Op='Detach'", "Op='RemoveFiles'")
$catalog = [IO.File]::ReadAllText((Join-Path $root 'native\src\removal\catalog.json')) | ConvertFrom-Json
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $stage "repair_$Major.ps1"))))
$profile=Get-RepairSources $Package
$system=@(Get-SgSystemFiles $Package $Package)
$hashes=@{}
foreach($property in $catalog.$version.system.PSObject.Properties){$hashes[$property.Name]=$property.Value}
if($hashes.Count -ne 8 -or $system.Count -ne 8){throw 'Expected eight system files'}
foreach($pair in $system){
    $rel=$pair.Dst.Substring($Package.Length+1)
    if($hashes[$rel] -ne (Get-SgDigest $pair.Src) -or $hashes[$rel] -ne $profile.Files[$rel].Hash){
        throw "Install, repair and uninstall disagree on $rel"
    }
}
$sandbox=Join-Path (Split-Path $Package -Parent) 'empty-fixture'
if([IO.Directory]::Exists($sandbox)){throw 'Unexpected test fixture'}
function Get-SgStateRoot {Join-Path $sandbox 'state'}
function Assert-SgQueueClear {}
try{
    $tx=New-SgTransaction (Join-Path $sandbox 'SogouInput') $version
    $runtime=@(New-SgRuntimePlan $tx $Package ($Variant -eq 'full') $sandbox $sandbox)
    $expectedRuntime=if($Major -eq '11'){0}elseif($Variant -eq 'full'){13}else{1}
    if($runtime.Count -ne $expectedRuntime){throw "Unexpected runtime plan $($runtime.Count)"}
    $known=Get-SogouKnownPrograms (Join-Path $sandbox 'SogouInput')
    $knownSystem=@(Get-SgSystemFiles $Package $env:SystemRoot)
    foreach($helper in $knownSystem){
        if($helper.Dst.EndsWith('.exe') -and !$known.ContainsKey($helper.Dst)){throw "Missing system helper rule $($helper.Dst)"}
    }
    $selections=if($Variant -eq 'full'){0..7}else{0}
    $target=Join-Path $sandbox 'SogouInput'
    foreach($mask in $selections){
        $cloud=[bool]($mask -band 1)
        $opt=[bool]($mask -band 2)
        $hand=[bool]($mask -band 4)
        if($hand){Assert-SogouHand $Package}
        $items=@(Get-SgCopyList $Package $target $version $cloud $opt $hand)
        $nativePlan=@(New-SgFilePlan $tx $items)
        if($nativePlan.Count -ne $items.Count){throw 'Rust file plan count mismatch'}
        $seen=@{}
        foreach($item in $items){
            if(!$item.Dst.StartsWith($target+'\') -or $seen.ContainsKey($item.Dst) -or ![IO.File]::Exists($item.Src)){
                throw "Bad source or destination $($item.Dst)"
            }
            if($item.Dst -like '*.exe' -and $item.Dst -ne "$target\sg-r4-core.exe" -and !$known.ContainsKey($item.Dst)){throw "Missing program rule $($item.Dst)"}
            $seen[$item.Dst]=$true
        }
        if(!$seen["$target\sg-r4-core.exe"] -or !$seen["$target\$version\Install64.exe"] -or
            $cloud -ne [bool]$seen["$target\$version\PersonalCenter.cupf"] -or
            $opt -ne [bool]$seen["$target\$version\SGKaomoji.exe"] -or
            $hand -ne [bool]$seen["$target\Components\HandInput\1.1.0.3449\handinput.exe"]){
            throw "Unexpected optional components for selection $mask"
        }
    }
    $sequence=@('Start-SgInstallPolicy','Invoke-SgRegistration','ImmInstallIME','Invoke-SgInstallHelpers','Complete-SgTransaction')
    Assert-Order (Find-Function $gui 'Invoke-SgSelectedInstall') $sequence
    Assert-Order ([IO.File]::ReadAllText((Join-Path $Package 'install.ps1'))) $sequence
    Assert-Order (Find-Function $gui 'Invoke-SgRepairPlan') @('Assert-SgNetwork','Invoke-SgRegistration','Invoke-SgHelper','Assert-SgRegistration')
    if($gui.Extent.Text -match 'MoveFileEx|SGAIInstall\\Backup|# INSERT_'){throw 'Legacy installation path or missing generated module'}
    Write-Output "PASS $Major $Variant | $(@($selections).Count) selections | 8 system digests | repair sources | helper order | PowerShell syntax"
    # Exercise the last combination (all available components) for each variant.
    # All destinations including both Windows directories must be under the fixture.
    $fakeWindows=Join-Path $sandbox 'Windows'
    $sysPairs=@(Get-SgSystemFiles $Package $fakeWindows)
    $sysPlan=@(New-SgFilePlan $tx $sysPairs)
    $changes=@($nativePlan)+@($runtime)+@($sysPlan)
    foreach($change in $changes){
        if(![IO.Path]::GetFullPath($change.Dst).StartsWith($sandbox+'\',[StringComparison]::OrdinalIgnoreCase) -or $change.Before){
            throw "Unexpected test destination $($change.Dst)"
        }
    }
    Install-SgFiles $tx $changes
    Assert-SgFiles @($changes | Select-Object Src,Dst)
    # 用实际安装函数生成清单并交给 Rust 只读预览，防止打包规则与卸载清单不一致。
    $extras = @("$version\PinyinUp.exe","$version\SGDownload.exe",'SogouExe\SogouSvc.exe','SogouExe\HWSignatureEx.dll')
    foreach ($name in $extras) { New-SgPlaceholder $tx (Join-Path $target $name) }
    Save-SgFileRecord $target $version $items $extras -Transaction $tx
    $plan = Invoke-SgCore $null @{
        Op='PlanRemoval'; Target=@{Directory=$target;Version=$version}; Registered=$false
    }
    $expected = @($items | Where-Object { $_.Dst -notmatch '\.(scel|ssf|bak|txt)$' } | ForEach-Object { $_.Dst })
    $expected += @($extras | ForEach-Object { Join-Path $target $_ })
    foreach ($file in $expected) {
        if ($file -notin $plan.Preview.Ready) { throw "Missing in Rust removal preview $file" }
    }
    Write-Output "PASS $Major $Variant | $($expected.Count) program files in real uninstall manifest"

    Stop-SgCore
    Resume-SgRollback
    if ([IO.File]::Exists((Join-Path $target 'SGAI-files.json'))) { throw 'Manifest rollback failed' }
    foreach($change in $changes){
        if([IO.File]::Exists($change.Dst)){throw "Fixture rollback incomplete $($change.Dst)"}
    }
    Write-Output "PASS $Major $Variant | $($changes.Count) real files staged, verified and recovered by a new Rust process"
}finally{
    Stop-SgCore
}

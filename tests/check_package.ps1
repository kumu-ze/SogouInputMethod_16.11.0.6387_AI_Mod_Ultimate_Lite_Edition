#Requires -Version 5.1
# Read-only package test. Do not run the wizard or any payload program.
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
foreach($name in 'ime_support.ps1','install_safety.ps1'){
    . ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $source "shared\$name"))))
}
foreach($name in 'Get-SgExpanded','Get-SgRelative'){
    . ([scriptblock]::Create((Find-Function $gui $name)))
}
$uninstall=Read-Ast (Join-Path $stage 'uninstall.ps1')
. ([scriptblock]::Create((Find-Function $uninstall 'Get-SgSystemHashes')))
. ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path $stage "repair_$Major.ps1"))))
$profile=Get-RepairSources $Package
$system=@(Get-SgSystemFiles $Package $Package)
$hashes=Get-SgSystemHashes
if($hashes.Count -ne 8 -or $system.Count -ne 8){throw 'Expected eight system files'}
foreach($pair in $system){
    $rel=$pair.Dst.Substring($Package.Length+1)
    if($hashes[$rel] -ne (Get-SgDigest $pair.Src) -or $hashes[$rel] -ne $profile.Files[$rel].Hash){
        throw "Install, repair and uninstall disagree on $rel"
    }
}
$sandbox=Join-Path (Split-Path $Package -Parent) 'empty-fixture'
if([IO.Directory]::Exists($sandbox)){throw 'Unexpected test fixture'}
$tx=[pscustomobject]@{Info=[pscustomobject]@{Version=$version}}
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
    $seen=@{}
    foreach($item in $items){
        if(!$item.Dst.StartsWith($target+'\') -or $seen.ContainsKey($item.Dst) -or ![IO.File]::Exists($item.Src)){
            throw "Bad source or destination $($item.Dst)"
        }
        if($item.Dst -like '*.exe' -and !$known.ContainsKey($item.Dst)){throw "Missing program rule $($item.Dst)"}
        $seen[$item.Dst]=$true
    }
    if(!$seen["$target\$version\Install64.exe"] -or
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

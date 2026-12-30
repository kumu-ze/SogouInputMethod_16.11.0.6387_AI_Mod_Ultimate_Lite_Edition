#Requires -Version 5.1
# 只读取生成的向导函数。使用本地工具构造微型 7z，不启动安装程序或输入法。
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$build = Join-Path $root 'build_tmp'
$tool = (Get-Item -LiteralPath $env:SEVEN_R).FullName
$packer = (Get-Item -LiteralPath $env:SEVEN_ZIP).FullName
$work = Join-Path $build ('test unpack ' + [guid]::NewGuid().ToString('N'))
$sample = Join-Path $work 'sample.bin'
$archive = Join-Path $work 'sample.7z'
$hasRust = Test-Path -LiteralPath (Join-Path $root 'native/Cargo.toml')

function New-TestPackage([switch]$Damaged, [switch]$Legacy) {
    $writer = [IO.BinaryWriter]::new([IO.File]::Create($sample))
    try {
        $writer.Write([byte]1)
        function Write-Block([string]$Marker, [byte[]]$Bytes) {
            $writer.Write($Bytes)
            $writer.Write([long]$Bytes.Length)
            $writer.Write([Text.Encoding]::ASCII.GetBytes($Marker))
        }
        if ($hasRust) { Write-Block 'SGPKGRS1' ([byte[]]@(1)) }
        Write-Block 'SGPKGAI1' ([IO.File]::ReadAllBytes($archive))
        if (!$Legacy) {
            $bytes = [IO.File]::ReadAllBytes($tool)
            if ($Damaged) { $bytes[0] = 0 }
            Write-Block 'SGPKGAX1' $bytes
        }
    } finally { $writer.Dispose() }
}

function Test-Wizard([string]$Wizard) {
    $errors = $null
    $ast = [Management.Automation.Language.Parser]::ParseFile($Wizard, [ref]$null, [ref]$errors)
    if ($errors) { throw $errors[0] }
    $names = @('Read-Blob','Assert-SgLocalFile','Get-SgDigest','Invoke-SgExtractor',
               'Remove-SgAttempt','Expand-SgArchive','Extract-Payload')
    if ($hasRust) { $names += 'Read-SgPackageBlock','Get-SgPackageLayout' }
    foreach ($name in $names) {
        $fn = $ast.Find({param($node)
            $node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
        }, $false)
        if (!$fn) { throw "Missing function $name" }
        . ([scriptblock]::Create($fn.Extent.Text))
    }

    $exePath = $sample
    $runTool = (Get-Command Invoke-SgExtractor).ScriptBlock
    # 记录调用顺序。模拟主工具已写出部分文件后失败，备用工具仍用真实系统 tar。
    function Invoke-SgExtractor([string]$Tool, [string[]]$Arguments) {
        $name = [IO.Path]::GetFileName($Tool)
        $calls.Add($name)
        if ($name -eq '7zr.exe' -and $case -in 'fallback','both','fallbackFull') {
            $outDir = $Arguments[2].Substring(2)
            [void][IO.Directory]::CreateDirectory("$outDir\pkg")
            [IO.File]::WriteAllText("$outDir\pkg\partial.txt",'partial')
            throw 'simulated 7zr failure'
        }
        if ($name -eq 'tar.exe' -and $case -in 'primary','both') { throw 'simulated tar failure' }
        & $runTool $Tool $Arguments
    }

    $cases = @('primary','primarySkip','fallback','fallbackFull','both','tampered','nonempty')
    if (!$hasRust) { $cases += 'legacy' }
    foreach ($case in $cases) {
        New-TestPackage -Damaged:($case -eq 'tampered') -Legacy:($case -eq 'legacy')
        $dest = Join-Path $work ([IO.Path]::GetRandomFileName())
        $calls = [Collections.Generic.List[string]]::new()
        if ($case -eq 'nonempty') {
            [void][IO.Directory]::CreateDirectory($dest)
            [IO.File]::WriteAllText("$dest\keep.txt",'keep')
        }
        $failure = ''
        $skipCef = $case -in 'primarySkip','fallback'
        try { $pkg = Extract-Payload $dest $skipCef }
        catch { $failure = $_.Exception.Message }
        $order = $calls -join ','
        switch ($case) {
            { $_ -in 'primary','primarySkip' } { if ($order -ne '7zr.exe') { throw "Expected only 7zr, got $order $failure" } }
            { $_ -in 'fallback','fallbackFull' } { if ($order -ne '7zr.exe,tar.exe') { throw "Fallback order $order $failure" } }
            'legacy'   { if ($order -ne 'tar.exe') { throw "Legacy order $order $failure" } }
            'both' {
                if ($order -ne '7zr.exe,tar.exe' -or $failure -notlike '*simulated 7zr failure*simulated tar failure*') {
                    throw "Missing diagnostics $order $failure"
                }
            }
            'tampered' { if ($order -or $failure -notlike '*7zr.exe 校验失败*') { throw "Unsafe executable $order $failure" } }
            'nonempty' {
                if ($order -or !$failure -or [IO.File]::ReadAllText("$dest\keep.txt") -ne 'keep') {
                    throw 'Existing files not protected'
                }
            }
        }
        if ($case -eq 'nonempty') { continue }
        if ($case -in 'both','tampered') {
            if ([IO.Directory]::GetFileSystemEntries($dest).Length) { throw "Left partial output $case" }
            continue
        }
        if ($failure) { throw "$case $failure" }
        if ($pkg -ne "$dest\pkg" -or [IO.File]::ReadAllText("$pkg\ok.txt") -ne 'ok' -or
            [IO.File]::Exists("$pkg\partial.txt") -or [IO.Directory]::GetFileSystemEntries($dest).Length -ne 1) {
            throw "Unexpected output in $case"
        }
        if ([IO.File]::Exists("$pkg\CEFRuntime\cef.txt") -eq $skipCef) { throw "CEF filter $case" }
    }
    Write-Output "PASS $([IO.Path]::GetFileName($Wizard)) $cases"
}

[void][IO.Directory]::CreateDirectory("$work\pkg\CEFRuntime")
try {
    [IO.File]::WriteAllText("$work\pkg\ok.txt",'ok')
    [IO.File]::WriteAllText("$work\pkg\CEFRuntime\cef.txt",'cef')
    Push-Location -LiteralPath $work
    try {
        & $packer a -t7z -m0=BCJ -m1=LZMA2 $archive pkg | Out-Null
        if ($LASTEXITCODE) { throw 'Failed to build sample' }
    } finally { Pop-Location }
    foreach ($major in '11','16') {
        foreach ($kind in 'lite','full') {
            Test-Wizard "$build\variant$major\setup_gui_${major}_$kind.ps1"
        }
    }
} finally {
    if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($work)) -eq $build -and
        [IO.Path]::GetFileName($work) -match '^test unpack [a-f0-9]{32}$') {
        Remove-Item -LiteralPath $work -Recurse -Force
    }
}

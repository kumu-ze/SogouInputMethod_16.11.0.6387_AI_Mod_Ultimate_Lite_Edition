# 单文件布局从左至右是向导、Rust 核心、安装载荷和 7zr。
# 每块末尾的 16 字节为正文长度与标记。先验证边界，再分配内存或写文件。
function Read-SgPackageBlock([IO.FileStream]$Stream, [long]$End, [string]$Marker) {
    if ($End -le 16 -or $End -gt $Stream.Length) { throw '安装包尾部不完整。' }

    $trailer = [byte[]]::new(16)
    $Stream.Position = $End - 16
    if ($Stream.Read($trailer, 0, 16) -ne 16) { throw '无法读取安装包标记。' }

    $length = [BitConverter]::ToInt64($trailer, 0)
    $tag = [Text.Encoding]::ASCII.GetString($trailer, 8, 8)
    if ($tag -cne $Marker -or $length -le 0 -or $length -ge ($End - 16)) {
        throw "安装包数据损坏，请重新获取完整安装包。($Marker)"
    }
    return [pscustomobject]@{ Offset = $End - 16 - $length; Length = $length }
}

function Get-SgPackageLayout([IO.FileStream]$Stream) {
    $extractor = Read-SgPackageBlock $Stream $Stream.Length 'SGPKGAX1'
    $payload = Read-SgPackageBlock $Stream $extractor.Offset 'SGPKGAI1'
    $worker = Read-SgPackageBlock $Stream $payload.Offset 'SGPKGRS1'
    return [pscustomobject]@{ Extractor = $extractor; Payload = $payload; Worker = $worker }
}

# 向导打开时只读取核心。安装文件可能很大，等用户确认后再解包。
function Read-SgEmbeddedWorker([string]$Path) {
    $ErrorActionPreference = 'Stop'
    $stream = [IO.File]::OpenRead($Path)
    try {
        $block = (Get-SgPackageLayout $stream).Worker
        if ($block.Length -gt 16MB) { throw '内置安装核心大小异常。' }
        $stream.Position = $block.Offset
        $reader = [IO.BinaryReader]::new($stream)
        try { $image = $reader.ReadBytes([int]$block.Length) }
        finally { $reader.Dispose() }
    } finally { $stream.Dispose() }

    $sha = [Security.Cryptography.SHA256]::Create()
    try { $digest = [BitConverter]::ToString($sha.ComputeHash($image)).Replace('-', '') }
    finally { $sha.Dispose() }
    if ($image.Length -ne $block.Length -or $digest -cne $script:SgCoreHash) {
        throw '内置安装核心校验失败，请重新获取完整安装包。'
    }
    return ,$image
}

# 禁止覆盖同名文件。命令行解包与图形向导使用相同的写入和回读检查。
function Write-SgWorker([string]$Directory) {
    $ErrorActionPreference = 'Stop'
    $path = Assert-SgLocalFile (Join-Path $Directory 'sg-r4-core.exe')
    $out = [IO.File]::Open($path, 'CreateNew', 'Write', 'None')
    try {
        try { $out.Write($script:SgCoreImage, 0, $script:SgCoreImage.Length) }
        finally { $out.Dispose() }
        if ((Get-SgDigest $path) -cne $script:SgCoreHash) { throw '写入安装核心后校验失败。' }
    } catch {
        [IO.File]::Delete($path)
        throw
    }
    return $path
}

# 提权后只在 Program Files 下的安装状态目录运行核心，不从下载目录或用户 TEMP 加载。
# 随机子目录隔离本次会话与中断恢复记录。启动前 Start-SgCore 会锁定文件并再次核对摘要。
function Get-SgSessionWorker {
    $ErrorActionPreference = 'Stop'
    if ($script:SgSessionWorker) { return $script:SgSessionWorker }
    $root = Assert-SgLocalFile (Get-SgStateRoot)
    $dir = Assert-SgLocalFile (Join-Path $root ('worker-' + [guid]::NewGuid().ToString('N')))
    [void][IO.Directory]::CreateDirectory($dir)
    try {
        $script:SgSessionWorker = Write-SgWorker $dir
        return $script:SgSessionWorker
    } catch {
        try { [IO.Directory]::Delete($dir, $false) } catch { Write-Warning $_.Exception.Message }
        throw
    }
}

function Remove-SgSessionWorker {
    $ErrorActionPreference = 'Stop'
    if (!$script:SgSessionWorker) { return }
    $path = Assert-SgLocalFile $script:SgSessionWorker
    $dir = [IO.Path]::GetDirectoryName($path)
    # 只移除自己写出的原始文件和空目录。用户新增的文件、事务日志和备份原样保留。
    if ([IO.Path]::GetDirectoryName($dir) -ne (Get-SgStateRoot) -or
        [IO.Path]::GetFileName($dir) -notmatch '^worker-[a-f0-9]{32}$' -or
        [IO.Path]::GetFileName($path) -ne 'sg-r4-core.exe' -or
        (Get-SgDigest $path) -cne $script:SgCoreHash) {
        throw '临时安装核心发生变化，已保留现场。'
    }
    [IO.File]::Delete($path)
    $script:SgSessionWorker = $null
    [IO.Directory]::Delete($dir, $false)
}

"""对照本地 R4 发布档核对两版安装器源码。只读取 EXE，不启动安装器。"""
import argparse
import hashlib
import os
from pathlib import Path
import struct
import subprocess
import sys
import tarfile
import tempfile

HERE = Path(__file__).resolve().parent
TAR = Path(os.environ["SystemRoot"]) / "System32" / "tar.exe"
ARCHIVES = {
    "11": "8909c41d2db7888383b59511f12e38623f82ce32145acf59dfd78265dcb7744f",
    "16": "52413bbe977cb200b98b54cbfa2aaf940291f62c619d7d0512b7be8b74d64cc4",
}


def members(path):
    # 用系统 tar 将 7z 转为数据流，路径从不作为本地写入目标。
    with subprocess.Popen([TAR, "-cf", "-", "--format=pax", "@" + str(path)],
                          stdout=subprocess.PIPE) as proc:
        with tarfile.open(fileobj=proc.stdout, mode="r|", bufsize=256 * 1024) as archive:
            for item in archive:
                if item.isfile():
                    yield item.name, archive.extractfile(item)
        proc.stdout.read()
        if proc.wait():
            raise ValueError(f"读取失败 {path.name}")


def split_installer(exe):
    # R4 结构为 ps2exe 向导、7z 载荷、7zr，每个附加块以长度和标记结尾。
    for expected in (b"SGPKGAX1", b"SGPKGAI1"):
        size, marker = struct.unpack("<Q8s", exe[-16:])
        if marker != expected or not 0 < size < len(exe) - 16:
            raise ValueError("安装包尾部格式不符")
        part, exe = exe[-16-size:-16], exe[:-16-size]
    prefix = b"\xef\xbb\xbf# Sogou IME "
    if exe.count(prefix) != 1:
        raise ValueError("未找到唯一的向导资源")
    offset = exe.index(prefix)
    size, = struct.unpack_from("<I", exe, offset - 4)
    if offset + size > len(exe):
        raise ValueError("向导资源长度不符")
    return exe[offset:offset+size], part


def verify_payload(path, version, variant):
    other = "16" if version == "11" else "11"
    stage = HERE / f"pkg_stage_{version}"
    expected = {"pkg/" + p.name: p for p in stage.glob("*.ps1")}
    expected["pkg/uninstall_other.ps1"] = HERE / f"pkg_stage_{other}/uninstall.ps1"
    for name in ("cloud_inventory.json", "cloud_maintenance.ps1", "ime_support.ps1", "network_cache.ps1"):
        expected["pkg/" + name] = HERE / "shared" / name
    if variant == "full":
        expected["pkg/Optional/RichInput/SgDaily.html"] = HERE / "shared" / "SgDaily.html"
    for name, stream in members(path):
        if name.startswith("pkg/RepairTools/"):
            raise ValueError(f"发现旧版修复工具 {name}")
        if name.endswith((".ps1", ".json", ".html")):
            source = expected.pop(name, None)
            if source is None or stream.read() != source.read_bytes():
                raise ValueError(f"随包文件不一致，请核对内容和换行 {name}")
    if expected:
        raise ValueError(f"发布包缺少文件 {sorted(expected)}")


def verify(path, version):
    with path.open("rb") as archive:
        if hashlib.file_digest(archive, "sha256").hexdigest() != ARCHIVES[version]:
            raise ValueError(f"与 R4 发布档摘要不符 {path}")
    subprocess.run([sys.executable, "-I", "-B", HERE / f"build_variants_{version}.py"],
                   check=True)
    variants = {"full", "lite"}
    with tempfile.TemporaryDirectory() as work:
        inner = Path(work) / "payload.7z"
        for name, stream in members(path):
            gui, payload = split_installer(stream.read())
            kinds = [v for v in variants if f"$BuildVariant = '{v}'".encode() in gui]
            if len(kinds) != 1:
                raise ValueError(f"无法确定包型或包型重复 {name}")
            variant = kinds[0]
            variants.remove(variant)
            generated = HERE.parent / f"build_tmp/variant{version}/setup_gui_{version}_{variant}.ps1"
            if generated.read_bytes() != gui:
                raise ValueError(f"向导与 R4 内嵌脚本不一致 {name}")
            inner.write_bytes(payload)
            verify_payload(inner, version, variant)
            print(f"R4 {version} {variant} 核对通过，向导 SHA-256 {hashlib.sha256(gui).hexdigest()}")
    if variants:
        raise ValueError(f"缺少包型 {sorted(variants)}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("archive11", type=Path, metavar="11.0.7z")
    cli.add_argument("archive16", type=Path, metavar="16.11.7z")
    args = cli.parse_args()
    verify(args.archive11.resolve(), "11")
    verify(args.archive16.resolve(), "16")

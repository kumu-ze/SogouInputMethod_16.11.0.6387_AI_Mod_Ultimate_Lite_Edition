"""核对 R4 发布档与修复分支的差异，--stage 同时比对所有非脚本文件。只读取 EXE，不启动安装器。"""
import argparse
import hashlib
import importlib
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


def verify_payload(path, version, variant, builder):
    from build_variants import script_hashes

    # These scripts intentionally differ. New files outside the explicit list remain errors.
    changed = set(script_hashes(version)) | {"install.ps1", "undo_install.ps1"}
    same = {n: HERE / "shared" / n for n in ("cloud_inventory.json", "cloud_maintenance.ps1", "network_cache.ps1")}
    if variant == "full":
        same["Optional/RichInput/SgDaily.html"] = HERE / "shared/SgDaily.html"
    original = {}
    for name, stream in members(path):
        if not name.startswith("pkg/") or name.startswith("pkg/RepairTools/") or name[4:] in original:
            raise ValueError(f"发布包路径或重复项异常 {name}")
        rel = name[4:]
        original[rel] = hashlib.file_digest(stream, "sha256").hexdigest()
        if rel in same:
            if hashlib.sha256(same.pop(rel).read_bytes()).hexdigest() != original[rel]:
                raise ValueError(f"应保留的文件内容不同 {name}")
        elif rel.endswith((".ps1", ".json", ".html")) and rel not in changed:
            raise ValueError(f"未预期的脚本或资源 {name}")
    if same or changed - original.keys():
        raise ValueError(f"缺少文件 {sorted(same.keys() | (changed - original.keys()))}")
    if builder is None:
        return
    full = variant == "full"
    with tempfile.TemporaryDirectory(prefix="sg_diff_", dir=HERE.parent / "build_tmp") as temp:
        pkg, _ = builder.stage(full, temp)
        want = builder.check_content(pkg, full)
        powershell = TAR.parent / "WindowsPowerShell/v1.0/powershell.exe"
        # A Python process started in pwsh can inherit PS7-only module paths.
        env = {k: v for k, v in os.environ.items() if k.upper() != 'PSMODULEPATH'}
        subprocess.run([powershell, "-NoProfile", "-NonInteractive", "-File",
                        HERE.parent / "tests/check_package.ps1", "-Package", pkg,
                        "-Major", version, "-Variant", variant], check=True, env=env)
        expected = original.keys() | {"install_safety.ps1"}
        if set(want) != expected:
            raise ValueError(f"文件清单不匹配 {sorted(set(want) ^ expected)}")
        for rel in original.keys() - changed:
            if builder.sha256(Path(pkg) / rel) != original[rel]:
                raise ValueError(f"未预期的文件改动 {rel}")
        print(f"  已比对 {len(original) - len(changed)} 个原文件，另有 {len(changed)} 个调整脚本和 1 个新模块")


def verify(path, version, stage=False):
    from build_variants import PROFILES, script_hashes
    builder = None
    if stage:
        module = importlib.import_module(f'build_{version}_packages')
        builder = module.base if version == '16' else module
    with path.open("rb") as archive:
        if hashlib.file_digest(archive, "sha256").hexdigest() != ARCHIVES[version]:
            raise ValueError(f"与 R4 发布档摘要不符 {path}")
    subprocess.run([sys.executable, "-X", "utf8", "-I", "-B", HERE / f"build_variants_{version}.py"],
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
            text = generated.read_text(encoding="utf-8-sig")
            if f"$BuildVariant = '{variant}'" not in text or f"$VER = '{PROFILES[version][0]}'" not in text:
                raise ValueError(f"向导版本或包型错误 {name}")
            for script, digest in script_hashes(version).items():
                if f"'{script}'='{digest}'" not in text:
                    raise ValueError(f"向导未校验脚本 {script}")
            inner.write_bytes(payload)
            verify_payload(inner, version, variant, builder)
            print(f"R4 {version} {variant} 差异检查通过，原向导 SHA-256 {hashlib.sha256(gui).hexdigest()}")
    if variants:
        raise ValueError(f"缺少包型 {sorted(variants)}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("archive11", type=Path, metavar="11.0.7z")
    cli.add_argument("archive16", type=Path, metavar="16.11.7z")
    cli.add_argument('--stage', action='store_true', help='需要本地构建输入，核对完整组装清单和未修改文件')
    args = cli.parse_args()
    sys.path.insert(0, str(HERE))
    verify(args.archive11.resolve(), "11", args.stage)
    verify(args.archive16.resolve(), "16", args.stage)

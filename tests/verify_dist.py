"""Check both programs of every assembled 0.3 variant, without starting an installer."""
from pathlib import Path
import argparse
import hashlib
import struct
import sys

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "源码与构建脚本"))
from build_core import WORKER, checked_module
from verify_r4 import split_installer


def x64(path):
    data = path.read_bytes()
    pe, = struct.unpack_from("<I", data, 60)
    if data[:2] != b"MZ" or data[pe:pe+6] != b"PE\0\0\x64\x86":
        raise ValueError(f"Expected x64 PE: {path.name}")
    return data


def verify(directory):
    core = directory / WORKER.name
    worker = x64(core)
    if worker != WORKER.read_bytes():
        raise ValueError("Unexpected Rust core")
    digest = hashlib.sha256(worker).hexdigest().upper()
    module = checked_module().read_text(encoding="utf-8-sig").encode("utf8")
    lines = [f"{digest.lower()}  {core.name}"]
    for major, version in (("11", "11.0"), ("16", "16.11")):
        for kind, label in (("lite", "无组件"), ("full", "可加组件")):
            path = directory / f"搜狗输入法{version}_AI魔改精简版（{label}）.exe"
            data = x64(path)
            gui, payload = split_installer(data)
            expected = ROOT / f"build_tmp/variant{major}/setup_gui_{major}_{kind}.ps1"
            if gui != expected.read_bytes() or module not in gui or digest.encode("ascii") not in gui:
                raise ValueError(f"Build mismatch for {path.name}")
            if not payload.startswith(b"7z\xbc\xaf\x27\x1c"):
                raise ValueError(f"Invalid payload: {path.name}")
            lines.append(f"{hashlib.sha256(data).hexdigest()}  {path.name}")
            print(f"PASS {version} {kind}: x64, GUI, worker and payload header")
    return lines


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("--write-checksums", action="store_true")
    opts = parser.parse_args()
    lines = verify(opts.directory)
    if opts.write_checksums:
        (opts.directory / "SHA256SUMS.txt").write_text("\n".join(lines) + "\n", encoding="utf8")

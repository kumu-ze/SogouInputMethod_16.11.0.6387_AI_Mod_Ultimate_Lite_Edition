"""Compile the standalone Windows x64 Rust worker. The script contains only its SHA-256."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import struct
import subprocess

HERE = Path(__file__).resolve().parent
NATIVE = HERE.parent / 'native'
OUT = HERE.parent / 'build_tmp' / 'native'
SAFETY = HERE / 'shared' / 'install_safety.ps1'
MODULE = OUT / 'install_safety.ps1'
WORKER = OUT / 'sg-r4-core.exe'


def inputs():
    sources = [NATIVE / 'Cargo.toml', NATIVE / 'Cargo.lock', Path(__file__).resolve(),
               SAFETY, *sorted((NATIVE / 'src').rglob('*.rs'))]
    return {p.relative_to(HERE.parent).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sources}


def checked_module():
    try:
        meta = json.loads((OUT / 'build.json').read_text('utf-8'))
        if (inputs() == meta['sources']
                and hashlib.sha256(WORKER.read_bytes()).hexdigest().upper() == meta['worker']
                and MODULE.read_bytes() == render(meta['worker'])):
            return MODULE
    except (FileNotFoundError, KeyError, ValueError):
        pass
    raise RuntimeError('缺少匹配的 Rust 模块，请先运行 python -X utf8 -I -B 源码与构建脚本/build_core.py')


def render(digest):
    token = b'__RUST_SHA256__'
    raw = SAFETY.read_bytes()
    if raw.count(token) != 1:
        raise ValueError('Expected a single worker digest')
    return raw.replace(token, digest.encode('ascii'))


def copy_worker(directory):
    checked_module()
    dest = Path(directory) / WORKER.name
    if dest.exists():
        if dest.read_bytes() != WORKER.read_bytes():
            raise FileExistsError('目标文件夹已包含另一版 Rust 核心，请使用新的输出目录。')
        return
    with WORKER.open('rb') as source, dest.open('xb') as out:
        shutil.copyfileobj(source, out)
    if dest.read_bytes() != WORKER.read_bytes():
        raise ValueError('Rust core copy mismatch')


def build():
    before = inputs()
    cache = os.environ.get('CARGO_TARGET_DIR') or (HERE.parent / 'build_tmp' / 'cargo')
    built = subprocess.run(['cargo', 'build', '--manifest-path', NATIVE / 'Cargo.toml',
                            '--target-dir', cache, '--release', '--locked', '--message-format=json'],
                           stdout=subprocess.PIPE, check=True)
    paths = [Path(msg['executable']) for msg in map(json.loads, built.stdout.splitlines())
             if msg.get('reason') == 'compiler-artifact' and msg.get('executable')
             and msg['target']['name'] == 'sg-r4-core']
    if len(paths) != 1:
        raise RuntimeError(f'Expected one Rust worker, got {paths}')
    data = paths[0].read_bytes()
    pe = struct.unpack_from('<I', data, 60)[0]
    if data[:2] != b'MZ' or data[pe:pe+6] != b'PE\0\0\x64\x86':
        raise RuntimeError('The compiler must produce a Windows x64 executable')
    digest = hashlib.sha256(data).hexdigest().upper()
    if before != inputs():
        raise RuntimeError('Inputs changed during build')
    OUT.mkdir(parents=True, exist_ok=True)
    WORKER.write_bytes(data)
    MODULE.write_bytes(render(digest))
    meta = {'sources': before, 'worker': digest}
    (OUT / 'build.json').write_text(json.dumps(meta, indent=2), encoding='utf-8')
    print(f'Rust x64 {len(data)} bytes SHA256 {digest}')
    print(checked_module())


if __name__ == '__main__':
    build()

"""Compile the standalone Windows x64 Rust worker. The script contains only its SHA-256."""
import hashlib
import json
import os
from pathlib import Path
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
               SAFETY, HERE / 'shared/uninstall_host.ps1', HERE / 'embedded_core.ps1',
               NATIVE / 'src/removal/catalog.json',
               *sorted((NATIVE / 'src').rglob('*.rs')),
               *(HERE / f'pkg_stage_{major}' / name for major in ('11', '16')
                 for name in ('uninstall.ps1', 'undo_install.ps1'))]
    return {p.relative_to(HERE.parent).as_posix(): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in sources}


def checked_module():
    try:
        meta = json.loads((OUT / 'build.json').read_text('utf-8'))
        if (inputs() == meta['sources']
                and hashlib.sha256(WORKER.read_bytes()).hexdigest().upper() == meta['worker']
                and MODULE.read_bytes() == render(meta['worker'])
                and all(path.read_bytes() == data for path, data in maintenance(meta['worker']))):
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


def maintenance(digest):
    """独立卸载脚本只携带共用通信函数与核心摘要，程序本体仍由单文件容器提供。"""
    safety = render(digest).decode('utf-8-sig').replace('\r\n', '\n')
    embedded = (HERE / 'embedded_core.ps1').read_text(encoding='utf-8-sig')
    bridge = '\n'.join([
        safety[safety.index('function Get-SgStateRoot'):safety.index('function Get-SgLegacyRust')],
        safety[safety.index('$script:SgCoreImage ='):safety.index('function New-SgTransaction')],
        embedded[embedded.index('function Write-SgWorker'):],
    ]).replace('\n', '\r\n').encode('utf-8')
    host = (HERE / 'shared/uninstall_host.ps1').read_bytes().removeprefix(b'\xef\xbb\xbf')
    versions = json.loads((NATIVE / 'src/removal/catalog.json').read_text('utf-8'))
    for version in versions:
        major = version.split('.')[0]
        stage = f'pkg_stage_{major}'
        template = (HERE / stage / 'uninstall.ps1').read_bytes()
        undo = (HERE / stage / 'undo_install.ps1').read_bytes()
        before = hashlib.sha256(template).hexdigest().encode('ascii')
        prefix, _, marker = template.rstrip().rpartition(b'\r\n')
        if not marker.endswith(b'# INSERT_REMOVAL_HOST') or undo.count(before) != 1:
            raise ValueError(f'{stage} 卸载模板或回退摘要未更新')
        if host.count(b'# INSERT_REMOVAL_BRIDGE') != 1 or host.count(b'__VERSION__') != 1 or host.count(b'__MAJOR__') != 2:
            raise ValueError('共用卸载脚本的构建标记不完整')
        body = host.replace(b'__VERSION__', version.encode('ascii')).replace(b'__MAJOR__', major.encode('ascii'))
        script = prefix + b'\r\n' + body.replace(b'# INSERT_REMOVAL_BRIDGE', bridge)
        after = hashlib.sha256(script).hexdigest().encode('ascii')
        yield OUT / stage / 'uninstall.ps1', script
        yield OUT / stage / 'undo_install.ps1', undo.replace(before, after)


def checked_worker():
    """读取与向导固定摘要匹配的核心，打包后不再依赖输出目录旁的文件。"""
    module = checked_module()
    worker = WORKER.read_bytes()
    digest = hashlib.sha256(worker).hexdigest().upper()
    if module.read_bytes() != render(digest):
        raise ValueError('打包期间核心已变化，请重新编译')
    return worker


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
    for path, content in maintenance(digest):
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
    meta = {'sources': before, 'worker': digest}
    (OUT / 'build.json').write_text(json.dumps(meta, indent=2), encoding='utf-8')
    print(f'Rust x64 {len(data)} bytes SHA256 {digest}')
    print(checked_module())


if __name__ == '__main__':
    build()

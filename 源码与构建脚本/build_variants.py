"""Expand both R4 installer editions from one template. No installer is executed."""
from pathlib import Path
import base64
import hashlib
import os
import re
import sys

HERE = Path(__file__).resolve().parent
SHARED = HERE / 'shared'
PROFILES = {
    '11': ('11.0.0.4909', '11.0'),
    '16': ('16.11.0.6387', '16.11'),
}
ART = {
    '11': {
        'full': dict(anchor=.48, tone='216682', tint='EAF4FA', art='11_full.jpg',
                     credit='Pixiv 153612548', url='https://www.pixiv.net/artworks/153612548'),
        'lite': dict(anchor=.74, tone='A33E5C', tint='FCF0F3', art='11_lite.jpg',
                     credit='Pixiv 153634557', url='https://www.pixiv.net/artworks/153634557'),
    },
    '16': {
        'full': dict(anchor=.5, tone='A42F42', tint='FCF0F1', art='16_full.jpg',
                     credit='X @SeKZpeODgeODjg', url='https://x.com/SeKZpeODgeODjg/status/2136138823830745162'),
        'lite': dict(anchor=.48, tone='087764', tint='E9F6F1', art='16_lite.jpg',
                     credit='Pixiv 153682876', url='https://www.pixiv.net/artworks/153682876'),
    },
}


def source(path):
    return path.read_text(encoding='utf-8-sig')


def image(name):
    return base64.b64encode((HERE / 'holiday' / name).read_bytes()).decode('ascii')


def insert(text, marker, value):
    if text.count(marker) != 1:
        raise ValueError(f'模板插入点缺失或重复 {marker}')
    return text.replace(marker, value)


def script_hashes(major):
    other = '11' if major == '16' else '16'
    stage = HERE / f'pkg_stage_{major}'
    files = {
        'ime_support.ps1': SHARED / 'ime_support.ps1',
        'apply_reg.ps1': stage / 'apply_reg.ps1',
        f'repair_{major}.ps1': stage / f'repair_{major}.ps1',
        'uninstall.ps1': stage / 'uninstall.ps1',
        'undo_install.ps1': stage / 'undo_install.ps1',
        'uninstall_other.ps1': HERE / f'pkg_stage_{other}' / 'uninstall.ps1',
    }
    return {key: hashlib.sha256(path.read_bytes()).hexdigest() for key, path in files.items()}


def build(major):
    version, label = PROFILES[major]
    dest = HERE.parent / 'build_tmp' / f'variant{major}'
    dest.mkdir(parents=True, exist_ok=True)
    sys.path.insert(0, str(HERE))
    from build_core import checked_module
    template = source(HERE / 'setup_gui.ps1')
    ui = source(HERE / 'ui' / 'installer.ps1')
    ui = insert(ui, '__CONTROLS_CS__', source(HERE / 'ui' / 'Controls.cs'))
    template = insert(template, '# INSERT_SETUP_UI', ui)
    hashes = ';'.join(f"'{key}'='{value}'" for key, value in script_hashes(major).items())
    template = insert(template, '__SCRIPT_HASHES__', '@{' + hashes + '}')
    template = insert(template, '# INSERT_INSTALL_SAFETY', source(checked_module()))
    tools = [source(SHARED / name) for name in ('ime_support.ps1', 'cloud_maintenance.ps1', 'network_cache.ps1')]
    tools.append("$script:SgCloudInventory=@'\n" + source(SHARED / 'cloud_inventory.json') + "\n'@")
    template = insert(template, '        # INSERT_CLOUD_TOOLS', '\n'.join(tools))
    common = dict(VERSION=version, MAJOR=major, LABEL=label)
    for kind, config in ART[major].items():
        values = dict(common, ANCHOR=str(config['anchor']), COLOR=config['tone'], TINT=config['tint'], CREDIT=config['credit'],
                      URL=config['url'], ART=image(config['art']))
        text = insert(template, "$BuildVariant = 'full'", f"$BuildVariant = '{kind}'")
        out = re.sub(r'__([A-Z][A-Z0-9]*)__', lambda m: values[m.group(1)], text)
        path = dest / f'setup_gui_{major}_{kind}.ps1'
        tmp = path.with_suffix('.ps1.new')
        tmp.write_text(out, encoding='utf-8-sig', newline='\n')
        os.replace(tmp, path)
        print(f'生成 {path}')


if __name__ == '__main__':
    for major in sys.argv[1:] or PROFILES:
        build(major)

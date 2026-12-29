"""单文件向导的二进制布局。Windows 端读取逻辑见 embedded_core.ps1。"""
from struct import Struct

TRAILER = Struct("<Q8s")
CORE = b"SGPKGRS1"
PAYLOAD = b"SGPKGAI1"
EXTRACTOR = b"SGPKGAX1"


def assemble(wizard, worker, payload, extractor):
    """核心位于两个旧数据块之前，保留原有 R4 的载荷定位方式。"""
    parts = [wizard]
    for data, marker in ((worker, CORE), (payload, PAYLOAD), (extractor, EXTRACTOR)):
        if not data:
            raise ValueError(f"安装包数据块为空 {marker!r}")
        parts.extend((data, TRAILER.pack(len(data), marker)))
    return b"".join(parts)


def read_blocks(data):
    """从文件尾反向定位三个块。返回只读视图，避免重复复制大体积载荷。"""
    view = memoryview(data)
    end = len(view)
    blocks = {}
    for expected in (EXTRACTOR, PAYLOAD, CORE):
        trailer = end - TRAILER.size
        if trailer <= 0:
            raise ValueError("安装包尾部不完整")
        size, marker = TRAILER.unpack_from(view, trailer)
        if marker != expected or not 0 < size < trailer:
            raise ValueError(f"安装包数据块异常 {expected!r}")
        end = trailer - size
        blocks[marker] = view[end:trailer]
    return blocks

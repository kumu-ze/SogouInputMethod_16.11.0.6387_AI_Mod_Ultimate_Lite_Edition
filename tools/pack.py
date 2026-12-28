"""Build pinned, offline Rust inputs using Windows' tar. Never launch an upstream binary."""
import hashlib
import os
from pathlib import Path
import subprocess
import tempfile
import zlib

ROOT = Path(__file__).resolve().parents[1]
TAR = Path(os.environ["SystemRoot"]) / "System32" / "tar.exe"
RELEASE = "https://github.com/splanternQAQ/SogouInputMethod_16.11.0.6387_AI_Mod_Ultimate_Lite_Edition/releases/download/R4_%E4%BF%AEbug%E5%90%84%E7%A7%8Dbug%EF%BC%8C%E5%88%A0%E9%99%A4%E4%B8%80%E4%BA%9B%E6%8C%89%E9%92%AE%EF%BC%8C%E9%87%8D%E5%86%99%E4%BA%86%E5%AE%89%E8%A3%85%E8%AF%B4%E6%98%8E"
ASSETS = {
    "11": ("11.0.7z", "8909c41d2db7888383b59511f12e38623f82ce32145acf59dfd78265dcb7744f",
           "10949c0fbe92d28aa899467fc88b2b1b7a092976464ecba32cef97213bf28774"),
    "16": ("16.11.7z", "52413bbe977cb200b98b54cbfa2aaf940291f62c619d7d0512b7be8b74d64cc4",
           "760cb35231a2444fae01b2ace40e705eff83604d526e2d710314a507903093e2"),
}


def check(blob, digest):
    if hashlib.sha256(blob).hexdigest() != digest:
        raise ValueError(f"SHA-256 mismatch, expected {digest}")


def prepare(v, work):
    name, outer, inner = ASSETS[v]
    archive = ROOT / ".local" / (v + ".7z")
    if not archive.is_file():
        raise FileNotFoundError(f"Save {RELEASE}/{name} as {archive}")
    data = archive.read_bytes()
    check(data, outer)
    # The pinned outer archives contain full followed by lite. Read only the
    # final payload, never the appended extractor or ps2exe program.
    (work / "outer.7z").write_bytes(data)
    blob = subprocess.check_output([TAR, "-xOf", "outer.7z"], cwd=work)
    for marker in (b"SGPKGAX1", b"SGPKGAI1"):
        size = int.from_bytes(blob[-16:-8], "little")
        if blob[-8:] != marker or not 0 < size <= len(blob) - 16:
            raise ValueError("unexpected overlay")
        part, blob = blob[-16-size:-16], blob[:-16-size]
    check(part, inner)
    (work / "payload.7z").write_bytes(part)
    subprocess.run([TAR, "-xf", "payload.7z", "pkg/ProgramFiles",
                    "pkg/System32", "pkg/SysWOW64"], cwd=work, check=True)
    # Only committed names and hashes. No automatic trust-on-first-build.
    output = ROOT / "build_tmp" / (v + ".z")
    output.parent.mkdir(exist_ok=True)
    compressor = zlib.compressobj(6)
    manifest = ROOT / "manifests" / (v + ".tsv")
    with output.with_suffix(".tmp").open("wb") as out:
        for row in manifest.read_text(encoding="utf8").splitlines():
            digest, length, path = row.split("\t")
            source = work / "pkg" / path
            if path == "SysWOW64/IME/SogouPY/SogouImeBroker.exe":
                source = work / "pkg/System32/IME/SogouPY/SogouImeBroker.exe"
            content = source.read_bytes()
            check(content, digest)
            if len(content) != int(length):
                raise ValueError(path)
            out.write(compressor.compress(content))
        out.write(compressor.flush())
    os.replace(output.with_suffix(".tmp"), output)
    print(v, output.stat().st_size, "bytes")


if __name__ == "__main__":
    for version in ASSETS:
        with tempfile.TemporaryDirectory(dir=ROOT / ".local") as tmp:
            prepare(version, Path(tmp))

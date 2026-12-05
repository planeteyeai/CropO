"""Replace Git LFS pointer image files with tiny valid placeholders."""
from __future__ import annotations

import pathlib
import struct
import zlib

ROOT = pathlib.Path(__file__).resolve().parents[1] / "assets"


def is_lfs_pointer(path: pathlib.Path) -> bool:
    try:
        with open(path, "rb") as f:
            return f.read(20).startswith(b"version ")
    except OSError:
        return False


def png_bytes(w: int = 64, h: int = 64, rgb=(46, 125, 50)) -> bytes:
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack(">I", len(data))
            + tag
            + data
            + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )


def gif_bytes(rgb=(46, 125, 50)) -> bytes:
    r, g, b = rgb
    # Minimal 1x1 GIF87a
    return bytes.fromhex(
        "47494638396101000100800000"
        + f"{r:02x}{g:02x}{b:02x}"
        + "00000021f90401000000002c000000000100010000020144003b"
    )


def jpeg_bytes() -> bytes:
    # Tiny valid 1x1 JPEG
    return bytes.fromhex(
        "ffd8ffe000104a46494600010100000100010000"
        "ffdb004300080606070605080707070909080a0c140d0c0b0b0c1912130f141d1a1f1e1d1a1c1c20242e2720222c231c1c2837292c30313434341f27393d38323c2e333432"
        "ffdb0043010909090c0b0c180d0d1832211c213232323232323232323232323232323232323232323232323232323232323232323232323232323232323232323232323232"
        "ffc00011080001000103011100021101031101"
        "ffc4001500010100000000000000000000000000000008"
        "ffc40014100100000000000000000000000000000000"
        "ffda000c0301000210031000003f00bf8000ffd9"
    )


BUILDERS = {
    ".png": lambda: png_bytes(),
    ".jpg": jpeg_bytes,
    ".jpeg": jpeg_bytes,
    ".gif": gif_bytes,
}


def main() -> None:
    fixed = 0
    skipped = 0
    for path in ROOT.rglob("*"):
        if not path.is_file():
            continue
        builder = BUILDERS.get(path.suffix.lower())
        if builder is None:
            continue
        if not is_lfs_pointer(path):
            skipped += 1
            continue
        path.write_bytes(builder())
        fixed += 1
    print(f"fixed={fixed} already_ok={skipped}")
    sample = ROOT / "images" / "asko_chatbot.gif"
    if sample.exists():
        print("asko_header", sample.read_bytes()[:6])


if __name__ == "__main__":
    main()

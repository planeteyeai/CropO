"""Convert GIF assets to high-quality animated WebP.

Preserves original frame timing (no FPS inflation) and only keeps the WebP
when it is smaller than the source GIF. Does not downscale.
"""
from __future__ import annotations

import subprocess
import sys
from pathlib import Path

SRC_ROOT = Path(r"C:\Users\Tukaram.Tanpure\Downloads\CropO")
DST_ROOT = Path(__file__).resolve().parents[1]

# High visual quality without the size blow-up of near-100 encodings on
# palette GIFs. Combined with frame passthrough this typically beats GIF.
QUALITY = "90"

GIFS = [
    "assets/images/CropO GIF.gif",
    "assets/images/asko_chatbot.gif",
    "assets/images/asko_bot.gif",
    "assets/images/farmer_walk.gif",
    "assets/images/farmer_hi.gif",
    "assets/animations/farmer.gif",
    "assets/animations/warehouse.gif",
    "assets/animations/wholesaler.gif",
    "assets/animations/logistics.gif",
    "assets/images/animals/male_chicken.gif",
    "assets/images/animals/female_chicken.gif",
    "assets/images/animals/duck.gif",
    "assets/images/animals/lamb.gif",
    "assets/images/animals/rabbit.gif",
    "assets/images/animals/sheep.gif",
]


def convert(rel: str) -> None:
    src = SRC_ROOT / rel
    if not src.exists():
        src = DST_ROOT / rel
    if not src.exists():
        print(f"SKIP missing {rel}")
        return

    rel_webp = rel.rsplit(".", 1)[0] + ".webp"
    dst = DST_ROOT / rel_webp
    dst.parent.mkdir(parents=True, exist_ok=True)

    # fps_mode passthrough is critical: without it ffmpeg can inflate GIF
    # frame counts (warehouse went 7 MB -> 122 MB at q95).
    cmd = [
        "ffmpeg",
        "-y",
        "-i",
        str(src),
        "-fps_mode",
        "passthrough",
        "-c:v",
        "libwebp",
        "-quality",
        QUALITY,
        "-compression_level",
        "6",
        "-loop",
        "0",
        "-an",
        str(dst),
    ]
    print(" ".join(cmd))
    subprocess.run(cmd, check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    before = src.stat().st_size
    after = dst.stat().st_size
    before_mb = before / (1024 * 1024)
    after_mb = after / (1024 * 1024)
    if after >= before:
        dst.unlink(missing_ok=True)
        print(
            f"KEEP_GIF {rel}: WebP {after_mb:.2f} MB >= GIF {before_mb:.2f} MB"
        )
        return
    saved = (1 - after / before) * 100
    print(f"OK {rel_webp}: {before_mb:.2f} MB -> {after_mb:.2f} MB ({saved:.0f}% smaller)")


def main() -> int:
    for rel in GIFS:
        try:
            convert(rel)
        except subprocess.CalledProcessError as e:
            print(f"FAIL {rel}: {e}", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

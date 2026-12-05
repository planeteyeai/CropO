"""Compute CropO package weight after WebP conversion."""
from __future__ import annotations

import re
from collections import defaultdict
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MB = 1024 * 1024


def human(n: int) -> str:
    if n >= MB:
        return f"{n / MB:.2f} MB"
    if n >= 1024:
        return f"{n / 1024:.1f} KB"
    return f"{n} B"


def iter_listed_assets() -> list[Path]:
    pub = (ROOT / "pubspec.yaml").read_text(encoding="utf-8")
    rels = re.findall(r"(?m)^\s+-\s+(assets/.+)$", pub)
    files: list[Path] = []
    for rel in rels:
        p = ROOT / rel.strip()
        if p.is_file():
            files.append(p)
        elif p.is_dir():
            files.extend(f for f in p.rglob("*") if f.is_file())
        else:
            print(f"MISSING from disk: {rel.strip()}")
    return files


def main() -> None:
    files = iter_listed_assets()
    by_ext: dict[str, int] = defaultdict(int)
    by_group: dict[str, int] = defaultdict(int)
    rows: list[tuple[int, str]] = []

    for f in files:
        size = f.stat().st_size
        ext = f.suffix.lower() or "(none)"
        by_ext[ext] += size
        rel = f.relative_to(ROOT).as_posix()
        rows.append((size, rel))

        if "CropO GIF" in f.name or "cropo_hero" in f.name.lower():
            by_group["hero_onboarding"] += size
        elif "asko" in f.name.lower():
            by_group["asko"] += size
        elif "/animals/" in rel or "\\animals\\" in rel:
            by_group["animals"] += size
        elif "/animations/" in rel:
            by_group["role_animations"] += size
        elif "/crops/" in rel:
            by_group["crop_pngs"] += size
        elif f.name.startswith("farmer_"):
            by_group["farmer_clips"] += size
        else:
            by_group["other_assets"] += size

    total = sum(s for s, _ in rows)
    print("=== Bundled Flutter assets (pubspec) ===")
    print(f"Files: {len(files)}")
    print(f"TOTAL: {human(total)}")
    print()
    print("--- by extension ---")
    for ext, size in sorted(by_ext.items(), key=lambda x: -x[1]):
        pct = 100 * size / total if total else 0
        print(f"  {ext:8} {human(size):>10}  ({pct:5.1f}%)")
    print()
    print("--- by group ---")
    for g, size in sorted(by_group.items(), key=lambda x: -x[1]):
        pct = 100 * size / total if total else 0
        print(f"  {g:18} {human(size):>10}  ({pct:5.1f}%)")
    print()
    print("--- largest 15 ---")
    for size, rel in sorted(rows, reverse=True)[:15]:
        print(f"  {human(size):>10}  {rel}")

    # GIF vs WebP savings vs original CropO GIFs
    src_root = Path(r"C:\Users\Tukaram.Tanpure\Downloads\CropO")
    pairs = [
        ("assets/images/CropO GIF.gif", "assets/images/CropO GIF.webp"),
        ("assets/images/asko_chatbot.gif", "assets/images/asko_chatbot.webp"),
        ("assets/images/asko_bot.gif", "assets/images/asko_bot.webp"),
        ("assets/images/farmer_walk.gif", "assets/images/farmer_walk.webp"),
        ("assets/images/farmer_hi.gif", "assets/images/farmer_hi.webp"),
        ("assets/animations/farmer.gif", "assets/animations/farmer.webp"),
        ("assets/images/animals/male_chicken.gif", "assets/images/animals/male_chicken.webp"),
        ("assets/images/animals/female_chicken.gif", "assets/images/animals/female_chicken.webp"),
        ("assets/images/animals/duck.gif", "assets/images/animals/duck.webp"),
        ("assets/images/animals/lamb.gif", "assets/images/animals/lamb.webp"),
        ("assets/images/animals/rabbit.gif", "assets/images/animals/rabbit.webp"),
        ("assets/images/animals/sheep.gif", "assets/images/animals/sheep.webp"),
    ]
    kept_gif = [
        "assets/animations/warehouse.gif",
        "assets/animations/wholesaler.gif",
        "assets/animations/logistics.gif",
    ]

    print()
    print("=== GIF -> WebP delta (converted clips) ===")
    old = new = 0
    for g, w in pairs:
        gp = src_root / g
        if not gp.exists():
            gp = ROOT / g
        wp = ROOT / w
        if not gp.exists() or not wp.exists():
            print(f"  skip {w}")
            continue
        gs, ws = gp.stat().st_size, wp.stat().st_size
        old += gs
        new += ws
        saved = (1 - ws / gs) * 100 if gs else 0
        print(f"  {human(gs):>10} -> {human(ws):>10}  ({saved:+.0f}%)  {w}")

    kept = 0
    for g in kept_gif:
        p = src_root / g
        if not p.exists():
            p = ROOT / g
        if p.exists():
            kept += p.stat().st_size
            print(f"  KEEP GIF {human(p.stat().st_size):>10}  {g}")

    print()
    print(f"Converted set: {human(old)} GIF -> {human(new)} WebP  (saved {human(old - new)})")
    print(f"Still GIF (role clips that grew as WebP): {human(kept)}")

    # Rough APK/AAB estimate
    # Native libs + dart code + resources historically ~25-45 MB for this app
    # Play listing payload suggested ~43 MB download for published build.
    print()
    print("=== Rough install / store estimate ===")
    print(f"  Flutter assets in AAB:           {human(total)}")
    print(f"  + Dart/native/resources (est.):  25-40 MB")
    print(f"  Estimated APK/AAB payload:       {human(total + 25 * MB)} - {human(total + 40 * MB)}")
    print(f"  If hero offloaded via CDN URL:   {human(total - by_group['hero_onboarding'] + 25 * MB)}"
          f" - {human(total - by_group['hero_onboarding'] + 40 * MB)}")


if __name__ == "__main__":
    main()

"""Translate missing farm-report / UI strings into assets/i18n catalogs via Gemini."""
from __future__ import annotations

import json
import os
import re
import urllib.parse
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
I18N = ROOT / "assets" / "i18n"
# Prefer backend .env next to crop_market
ENV_CANDIDATES = [
    ROOT.parents[1] / "backend" / ".env",
    ROOT / "backend" / ".env",
]

STRINGS = [
    "CropO 2D Farm Structure Report",
    "Plot area (Measure method)",
    "Area (acres)",
    "Row spacing",
    "Plant spacing",
    "Plant footprint",
    "Estimated rows",
    "Plants per row (avg)",
    "Total plants (grid)",
    "Density",
    "(suggested for crop)",
    "(your setting)",
    "m2 per plant",
    "plants / acre",
    "m2",
    "acres",
    "ha",
    "2D crop arrangement (schematic)",
    "Each dot is one plant position from row x plant spacing inside the plot footprint. This is a planning layout, not a GPS survey of every stem.",
    "Notes",
    "Area uses the same equirectangular shoelace method as Measure > Area.",
    "Spacing shown includes CropO suggestions where you have not set custom values.",
    "Spacing uses the values saved for this plot.",
    "Total plants = plants that fit a rectangular grid of the plot area at the chosen spacing.",
    "Plot",
    "Farmer",
    "Generated",
    "(preview capped)",
    "Showing",
    "of",
    "grid",
    "My Lands",
    "Language",
    "Download 2D farm structure",
    "Download 2D farm structure PDF",
    "Edit plot details",
    "Preparing 2D farm structure PDF…",
    "2D farm report saved to {folder}",
    "Could not save the 2D farm report. Please try again.",
    "Downloads",
    "Download/CropO",
    "CropO_Reports",
]

LANGS = {
    "hi": "Hindi",
    "mr": "Marathi",
    "ta": "Tamil",
    "te": "Telugu",
    "kn": "Kannada",
    "or": "Odia",
    "ml": "Malayalam",
    "gu": "Gujarati",
}


def load_key() -> tuple[str, str]:
    key = os.environ.get("GEMINI_API_KEY", "").strip()
    model = os.environ.get("GEMINI_MODEL", "gemini-2.5-flash").strip()
    for path in ENV_CANDIDATES:
        if not path.is_file():
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line.startswith("GEMINI_API_KEY=") and not key:
                key = line.split("=", 1)[1].strip()
            if line.startswith("GEMINI_MODEL="):
                model = line.split("=", 1)[1].strip() or model
    if not key:
        raise SystemExit("GEMINI_API_KEY missing")
    return key, model


def call_gemini(api_key: str, model: str, prompt: str) -> str:
    url = (
        "https://generativelanguage.googleapis.com/v1beta/models/"
        f"{model}:generateContent?key={urllib.parse.quote(api_key)}"
    )
    body = json.dumps(
        {
            "contents": [{"role": "user", "parts": [{"text": prompt}]}],
            "generationConfig": {
                "temperature": 0.2,
                "responseMimeType": "application/json",
            },
        }
    ).encode("utf-8")
    req = urllib.request.Request(
        url, data=body, headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=120) as resp:
        data = json.loads(resp.read().decode("utf-8"))
    return data["candidates"][0]["content"]["parts"][0]["text"]


def extract_json(text: str) -> dict:
    text = (text or "").strip()
    candidates = [text]
    m = re.search(r"```(?:json)?\s*([\s\S]*?)```", text)
    if m:
        candidates.append(m.group(1).strip())
    start, end = text.find("{"), text.rfind("}")
    if start >= 0 and end > start:
        candidates.append(text[start : end + 1])
    for c in candidates:
        try:
            return json.loads(c)
        except json.JSONDecodeError:
            # Common Gemini glitch: unescaped newlines inside strings
            fixed = re.sub(r'(":\s*")(.*?)(")', lambda mo: mo.group(1) + mo.group(2).replace("\n", "\\n").replace("\r", "") + mo.group(3), c, flags=re.S)
            try:
                return json.loads(fixed)
            except json.JSONDecodeError:
                continue
    raise ValueError("no json")


def translate_batch(api_key: str, model: str, lang_code: str, lang_name: str, missing: list[str]) -> dict[str, str]:
    # Ask for list of {en, tr} to avoid key-escaping issues with long English keys.
    prompt = f"""
Translate these English UI strings into {lang_name} ({lang_code}) for CropO farmer app.
Keep brand CropO unchanged. Keep placeholders like {{folder}} exactly.
Keep unit tokens m2, ha, acres unless a standard local word exists.
Return ONLY JSON: {{"items":[{{"en":"...","tr":"..."}}]}} with one object per input string, same order.

INPUT STRINGS:
{json.dumps(missing, ensure_ascii=False, indent=2)}
""".strip()
    raw = call_gemini(api_key, model, prompt)
    parsed = extract_json(raw)
    items = parsed.get("items") if isinstance(parsed, dict) else None
    out: dict[str, str] = {}
    if isinstance(items, list):
        for i, src in enumerate(missing):
            if i < len(items) and isinstance(items[i], dict):
                tr = items[i].get("tr")
                if isinstance(tr, str) and tr.strip():
                    out[src] = tr.strip()
                    continue
            out[src] = src
        return out
    # Fallback: object map keyed by English
    if isinstance(parsed, dict):
        for k in missing:
            v = parsed.get(k)
            out[k] = v.strip() if isinstance(v, str) and v.strip() else k
        return out
    return {k: k for k in missing}


def main() -> None:
    api_key, model = load_key()
    en_path = I18N / "en.json"
    en = json.loads(en_path.read_text(encoding="utf-8"))
    added_en = 0
    for s in STRINGS:
        if s not in en:
            en[s] = s
            added_en += 1
    en_path.write_text(json.dumps(en, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
    print(f"en: +{added_en} keys, total {len(en)}")

    for code, name in LANGS.items():
        path = I18N / f"{code}.json"
        cat = json.loads(path.read_text(encoding="utf-8"))
        missing = [s for s in STRINGS if s not in cat or not str(cat.get(s, "")).strip()]
        if not missing:
            print(f"{code}: already complete")
            continue
        print(f"{code}: translating {len(missing)} strings…")
        # Chunk to keep prompts small
        merged: dict[str, str] = {}
        for i in range(0, len(missing), 12):
            chunk = missing[i : i + 12]
            try:
                merged.update(translate_batch(api_key, model, code, name, chunk))
            except Exception as exc:
                print(f"  chunk failed ({code} {i}): {exc}; retrying once")
                merged.update(translate_batch(api_key, model, code, name, chunk))
        cat.update(merged)
        path.write_text(json.dumps(cat, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"{code}: wrote {len(merged)} keys, total {len(cat)}")


if __name__ == "__main__":
    main()

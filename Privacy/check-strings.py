#!/usr/bin/env python3
"""Lists strings the app shows that have no Simplified Chinese translation.

Usage: check-strings.py <derived-data-dir>

Xcode writes one .stringsdata file per Swift file with every localizable key the
compiler found. This compares those keys with the string catalogues.
"""
import json
import pathlib
import re
import sys

root = pathlib.Path(__file__).resolve().parent.parent
catalogues = [p for d in ("Mobile", "LiveActivity") for p in (root / "App" / d).rglob("Localizable.xcstrings")]
translated = set()
for path in catalogues:
    for key, entry in json.loads(path.read_text(encoding="utf-8"))["strings"].items():
        if entry.get("shouldTranslate") is False or "zh-Hans" in entry.get("localizations", {}):
            translated.add(key)

data_files = list(pathlib.Path(sys.argv[1]).rglob("*.stringsdata"))
if not data_files:
    sys.exit("Error: no .stringsdata files found. Build with SWIFT_EMIT_LOC_STRINGS=YES first.")

missing = {}
for path in data_files:
    data = json.loads(path.read_text(encoding="utf-8"))
    for item in data.get("tables", {}).get("Localizable", []):
        key = item["key"]
        words = re.sub(r"%(\d+\$)?(lld|ld|d|@|lf|f|\.\d+f|%)", "", key)
        if key not in translated and re.search(r"[^\W\d_]", words):
            missing.setdefault(key, set()).add(pathlib.Path(data.get("source", path.name)).name)

for key in sorted(missing):
    print(f"{', '.join(sorted(missing[key]))}: {key!r}")
print(f"{len(data_files)} files checked, {len(missing)} strings without zh-Hans")
sys.exit(1 if missing else 0)

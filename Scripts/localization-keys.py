#!/usr/bin/env python3
"""Lists every text the app shows (the English keys) and checks the translations.

    python3 Scripts/localization-keys.py            # print all keys
    python3 Scripts/localization-keys.py --check    # report keys missing in de.lproj
"""
import pathlib, re, sys

root = pathlib.Path(__file__).resolve().parent.parent
src = "\n".join(p.read_text(encoding="utf-8") for p in sorted((root / "Sources").rglob("*.swift")))

string = r'"((?:[^"\\]|\\.)*)"'
keys = set(re.findall(r'\bL\(' + string, src))
# Display names in tables: first entry of Aliases.symbols / Aliases.combos
for table in ("symbols", "combos"):
    m = re.search(r'static let ' + table + r': \[String: \[String\]\] = \[(.*?)\n    \]', src, re.S)
    keys |= set(re.findall(r':\s*\[' + string, m.group(1)))

def unescape(s):
    return s.replace('\\"', '"').replace("\\\\", "\\")

keys = sorted(unescape(k) for k in keys)
if "--check" not in sys.argv:
    print("\n".join(keys))
    sys.exit()

status = 0
for lang in sorted((root / "Resources").glob("*.lproj")):
    if lang.name == "en.lproj":
        continue
    text = (lang / "Localizable.strings").read_text(encoding="utf-8")
    have = {unescape(k) for k in re.findall(r'^' + string + r'\s*=', text, re.M)}
    missing = [k for k in keys if k not in have]
    unused = sorted(have - set(keys))
    print(f"{lang.name}: {len(keys) - len(missing)}/{len(keys)} translated")
    for k in missing:
        print("  missing:", k)
        status = 1
    for k in unused:
        print("  unused: ", k)
sys.exit(status)

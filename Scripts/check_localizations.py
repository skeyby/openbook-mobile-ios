#!/usr/bin/env python3
"""Check manual String Catalog coverage, plural forms and Swift format arguments."""
import json
import plistlib
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LANGUAGES = {"en", "fi", "it"}
errors = []


def catalog(name):
    data = json.loads((ROOT / "Localization" / f"{name}.xcstrings").read_text())
    if data["sourceLanguage"] != "en":
        errors.append(f"{name}: expected English source")
    # Xcode also extracts nonlinguistic SwiftUI interpolation and the app name.
    automatic = {"", "%@%@", "+%@"} if name == "Localizable" else {"CFBundleName", "CFBundleDisplayName"}
    return {key: entry for key, entry in data["strings"].items()
            if key not in automatic or entry.get("extractionState") == "manual"}


def check(key, entry, plural=False):
    translations = entry.get("localizations", {})
    if set(translations) != LANGUAGES:
        errors.append(f"{key}: expected {sorted(LANGUAGES)}")
    arities = set()
    for lang, value in translations.items():
        forms = value.get("variations", {}).get("plural", {}) if plural else {"text": value}
        if plural and set(forms) != {"one", "other"}:
            errors.append(f"{key}/{lang}: expected one and other")
        for form, item in forms.items():
            unit = item.get("stringUnit", {})
            text = unit.get("value", "")
            if not text.strip() or unit.get("state") != "translated":
                errors.append(f"{key}/{lang}/{form}: incomplete translation")
            token = "%lld" if plural else "%@"
            arities.add(text.count(token))
            if "%" in text.replace(token, "") or (plural and text.count(token) != 1):
                errors.append(f"{key}/{lang}/{form}: invalid format")
    if len(arities) != 1:
        errors.append(f"{key}: inconsistent argument counts")
    return next(iter(arities), 0)


def argument_count(source, start):
    # Count commas at call depth, ignoring arguments of nested Swift calls.
    depth = count = 0
    for char in source[start:]:
        if char == "(":
            depth += 1
        elif char == ")":
            if depth == 0:
                return count
            depth -= 1
        elif char == "," and depth == 0:
            count += 1
    raise ValueError("Unterminated localization call")


strings = catalog("Localizable")
calls = {}
for folder in ("App", "Sources/OpenBookCore"):
    for path in (ROOT / folder).rglob("*.swift"):
        source = path.read_text()
        for match in re.finditer(r'L10n\.(text|count)\("([^"]+)"', source):
            method, key = match.groups()
            calls.setdefault(key, set()).add((method, argument_count(source, match.end())))
for key in strings.keys() ^ calls.keys():
    errors.append(f"{key}: {'unused' if key in strings else 'missing'} key")
for key, entry in strings.items():
    plural = "variations" in entry.get("localizations", {}).get("en", {})
    arity = check(key, entry, plural)
    if calls.get(key) != {("count" if plural else "text", arity)}:
        errors.append(f"{key}: incorrect accessor or argument count")

info = catalog("InfoPlist")
plist = plistlib.loads((ROOT / "App/Info.plist").read_bytes())
for key in {k for k in plist if k.endswith("UsageDescription")} | info.keys():
    entry = info.get(key, {})
    if check(key, entry) or entry.get("localizations", {}).get("en", {}).get("stringUnit", {}).get("value") != plist.get(key):
        errors.append(f"{key}: English permission text differs from Info.plist")
if errors:
    raise SystemExit("\n".join(sorted(errors)))
print(f"Verified {len(strings)} app strings and {len(info)} permission strings in {', '.join(sorted(LANGUAGES))}.")

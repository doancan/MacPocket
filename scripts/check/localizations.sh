#!/bin/bash
# Extracts every localizable key the compiler sees (LocalizedStringKey / LocalizedStringResource literals,
# String(localized:), Text, Button, Label, …) and fails when one has no English translation.
#   scripts/check/localizations.sh              check, list missing keys per source file
#   scripts/check/localizations.sh --stub FILE  also write missing keys to FILE as an English stub to translate
# Environment: MACPOCKET_LOC_EXTRA=<a.strings:b.json> extra English tables (.strings, or .json
# {"key": {"one": "...", "other": "..."}}); MACPOCKET_LOC_ONLY=<regex> report only source paths matching it.
#
# The ordinary debug build writes the keys of each source file next to its object (`defaultLocalization` in
# Package.swift turns that on), so after a build or a test run there is nothing left to compile here.
set -euo pipefail
macpocket_root="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$macpocket_root"
macpocket_stub=""
while [ $# -gt 0 ]; do
    case "$1" in
        --stub) macpocket_stub="$2"; shift ;;
        *) echo "error: unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done
swift build --product MacPocket >&2
macpocket_intermediates="$(swift build --show-bin-path)/../../Intermediates.noindex"
/usr/bin/python3 -I - "$macpocket_intermediates" "$macpocket_root/Resources" "$macpocket_stub" "${MACPOCKET_LOC_EXTRA:-}" "${MACPOCKET_LOC_ONLY:-}" <<'PY'
import glob, json, os, re, subprocess, sys

intermediates, resources, stub, extra, only = sys.argv[1:6]
sources = os.path.join(os.path.dirname(resources), "Sources")
source_roots = [sources, os.path.join(os.path.dirname(resources), "Packages", "SSHConfigKit", "Sources")]
# Programs of their own next to the app, with the module only they use. They do not read the app's tables.
separate_programs = {"MacPocketHelper", "MacPocketNetworkFilter", "MacPocketProbe", "MacPocketWidget", "MacPocketWidgetUI"}
app_files = {os.path.realpath(os.path.join(folder, name))
             for root in source_roots for folder, _, files in os.walk(root) for name in files
             if name.endswith(".swift") and os.path.relpath(folder, root).split(os.sep)[0] not in separate_programs}

def load_table(path):
    if not os.path.exists(path):
        return {}
    if path.endswith(".json"):
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    with open(path, encoding="utf-8") as handle:
        text = handle.read()
    if not re.sub(r"/\*.*?\*/|//[^\n]*", "", text, flags=re.S).strip():
        return {}
    result = subprocess.run(["plutil", "-convert", "json", "-o", "-", path], capture_output=True)
    if result.returncode != 0:
        sys.exit(f"Okunamayan tablo: {path}\n{result.stderr.decode()}")
    return json.loads(result.stdout)

keys = {}
extracted = set()
for path in sorted(glob.glob(os.path.join(intermediates, "*.build", "Debug", "*.build", "Objects-normal", "*", "*.stringsdata"))):
    with open(path, encoding="utf-8") as handle:
        document = json.load(handle)
    source = document.get("source", "")
    if os.path.realpath(source) not in app_files:  # a test, another program, or a file that is gone
        continue
    extracted.add(os.path.realpath(source))
    if only and not re.search(only, source):
        continue
    for entry in document.get("tables", {}).get("Localizable", []):
        keys.setdefault(entry["key"], set()).add((os.path.relpath(source, os.path.dirname(resources)), entry["location"]["startingLine"]))

# Without this, a build that stopped writing the keys would pass with nothing checked.
unread = sorted(os.path.relpath(path, os.path.realpath(os.path.dirname(resources))) for path in app_files - extracted)
if not app_files:
    sys.exit("localizations: no source files found")
if unread:
    sys.exit(f"localizations: the build wrote no keys for {len(unread)} source files: " + ", ".join(unread[:10]))

english = load_table(os.path.join(resources, "en.lproj", "Localizable.strings"))
english_plurals = load_table(os.path.join(resources, "en.lproj", "Localizable.stringsdict"))
for path in filter(None, extra.split(":")):
    table = load_table(path)
    if path.endswith(".json"):
        english_plurals.update(table)
    else:
        english.update({k: v for k, v in table.items() if k not in english})
specifier = re.compile(r"%(?:\d+\$)?(?:lld|ld|lu|llu|d|i|u|@|f|\.\d+f|lf|s)")

def needs_translation(key):
    # Keys without letters once format specifiers are removed ("%@", "%lld", "—") need no entry.
    return re.search(r"[^\W\d_]", specifier.sub("", key)) is not None

missing = sorted(k for k in keys if needs_translation(k) and k not in english and k not in english_plurals)
mismatched = []
for key, value in english.items():
    if key in keys and sorted(re.sub(r"\d+\$", "", s) for s in specifier.findall(key)) != \
            sorted(re.sub(r"\d+\$", "", s) for s in specifier.findall(value)):
        mismatched.append(key)
unused = sorted(k for k in english if k not in keys)

by_file = {}
for key in missing:
    for path, line in sorted(keys[key]):
        by_file.setdefault(path, []).append((line, key))
for path in sorted(by_file):
    print(f"{path}:")
    for line, key in sorted(by_file[path]):
        print(f"  {line}: {key}")
for key in mismatched:
    print(f"format specifier mismatch: {key!r} -> {english[key]!r}")
if stub and missing:
    def escape(text):
        return text.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")
    with open(stub, "w", encoding="utf-8") as handle:
        for key in missing:
            handle.write(f'"{escape(key)}" = "{escape(key)}";\n')
print(f"{len(keys)} keys, {len(missing)} missing English, {len(mismatched)} format mismatches, {len(unused)} unused translations")
shortcut_localizations = os.path.join(os.path.dirname(resources), "Packages", "KeyboardShortcuts", "Sources", "KeyboardShortcuts", "Localization")
shortcut_en = load_table(os.path.join(shortcut_localizations, "en.lproj", "Localizable.strings"))
shortcut_tr = load_table(os.path.join(shortcut_localizations, "tr.lproj", "Localizable.strings"))
shortcut_missing = sorted(set(shortcut_en) - set(shortcut_tr))
shortcut_mismatched = sorted(k for k in shortcut_en if k in shortcut_tr and
    sorted(specifier.findall(shortcut_en[k])) != sorted(specifier.findall(shortcut_tr[k])))
for key in shortcut_missing:
    print(f"shortcut recorder: missing Turkish translation: {key}")
for key in shortcut_mismatched:
    print(f"shortcut recorder: format specifier mismatch: {key}")
print(f"shortcut recorder: {len(shortcut_en)} keys, {len(shortcut_missing)} missing Turkish, {len(shortcut_mismatched)} format mismatches")
# Plural rules come from a .stringsdict; without a Turkish one, a Turkish UI falls back to the English plural
# ("16 items"). Turkish has one form, so each entry is its own key.
english_plural_file = load_table(os.path.join(resources, "en.lproj", "Localizable.stringsdict"))
turkish_plurals = load_table(os.path.join(resources, "tr.lproj", "Localizable.stringsdict"))
plural_gaps = sorted(set(english_plural_file) ^ set(turkish_plurals))
for key in plural_gaps:
    print(f"Turkish plural table out of step with English: {key!r}")
print(f"plurals: {len(english_plural_file)} English, {len(turkish_plurals)} Turkish, {len(plural_gaps)} out of step")
# A relative date ("last week") formatted without the app's locale follows the system language, not the one chosen
# in MacPocket, so a Turkish window can show English dates.
# Every target, since feature modules show dates too.
app_sources = os.path.join(os.path.dirname(resources), "Sources")
unlocalized_dates = []
for folder, _, files in os.walk(app_sources):
    for name in sorted(files):
        if not name.endswith(".swift"):
            continue
        path = os.path.join(folder, name)
        with open(path, encoding="utf-8") as handle:
            for number, line in enumerate(handle, 1):
                if re.search(r"\.relative\(presentation: \.\w+\)(?!\.locale\()", line):
                    unlocalized_dates.append(f"{os.path.relpath(path, os.path.dirname(resources))}:{number}")
for location in unlocalized_dates:
    print(f"relative date without the app locale (.locale(AppLocale.current)): {location}")
print(f"relative dates: {len(unlocalized_dates)} without the app locale")
sys.exit(1 if missing or mismatched or shortcut_missing or shortcut_mismatched or plural_gaps or unlocalized_dates else 0)
PY

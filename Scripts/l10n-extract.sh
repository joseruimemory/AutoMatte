#!/bin/bash
# Lists the strings the code shows that the .strings tables lack. It builds the app with the compiler's string
# extraction (type-checked keys, the same as Xcode's) and compares the keys with Resources/en.lproj/Localizable.strings.
# AutoMatte keeps .strings files with English keys, so nothing is synced: add each key it prints to both
# Resources/en.lproj and Resources/pt-PT.lproj (LocalizationCoverageTests fails while a key is absent;
# LocalizationStringsTests keeps the two tables in step). Needs Xcode's command-line tools: ./Scripts/l10n-extract.sh
set -euo pipefail
cd "$(dirname "$0")/.."

PRODUCT=AutoMatteApp
OUT="$(mktemp -d)"
BUILD="$(mktemp -d)"
trap 'rm -rf "$OUT" "$BUILD"' EXIT

swift build --build-path "$BUILD" --product "$PRODUCT" \
  -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT"
plutil -convert json -o "$OUT/en.json" Resources/en.lproj/Localizable.strings
python3 -I - "$OUT" <<'PY'
import json, os, re, sys
out = sys.argv[1]
norm = lambda k: re.sub(r'%(\d+\$)?(arg|lld|llu|ld|lu|d|u|@|lf|f|\.\d+f)', '%', k)
known = {norm(k) for k in json.load(open(os.path.join(out, 'en.json')))}
keys = set()
for name in os.listdir(out):
    if name.endswith('.stringsdata'):
        for table in json.load(open(os.path.join(out, name))).get('tables', {}).values():
            keys.update(entry['key'] for entry in table)
missing = sorted(k for k in keys if norm(k) not in known)
for key in missing:
    print(f'missing: "{key}"')
print(f'{len(keys)} keys in the code, {len(missing)} missing from the tables.')
sys.exit(1 if missing else 0)
PY

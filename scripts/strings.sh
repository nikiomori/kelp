#!/bin/zsh
# Kelp's translations (Resources/Localizable.xcstrings, a String Catalog).
#   scripts/strings.sh sync              add the strings the code uses now (a build that emits them; slow, run when text changes)
#   scripts/strings.sh sort              put the strings in order, after adding some by hand (a test wants them so)
#   scripts/strings.sh install <dir>     compile the catalog into <dir> (an app's Contents/Resources, or .build/debug)
set -euo pipefail
cd "$(dirname "$0")/.."
CAT=Resources/Localizable.xcstrings
# By the key as the file writes it. Added at the end instead, the strings of two branches stood in the same place, and
# the branches couldn't be merged.
sorted() {
    python3 - "$CAT" <<'PY'
import json, sys
catalog = json.load(open(sys.argv[1], encoding="utf-8"))
catalog["strings"] = dict(sorted(catalog["strings"].items(), key=lambda entry: json.dumps(entry[0], ensure_ascii=False)))
text = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
open(sys.argv[1], "w", encoding="utf-8").write(text)
PY
}
case "${1:-}" in
  sync)
    OUT=$(mktemp -d)
    swift build --product KelpApp --scratch-path .build/strings -Xswiftc -emit-localized-strings -Xswiftc -emit-localized-strings-path -Xswiftc "$OUT"
    xcrun xcstringstool sync "$CAT" --stringsdata "$OUT"/*.stringsdata
    sorted
    echo "Synced; new strings need translations in $CAT" ;;
  sort) sorted ;;
  install)
    DIR=${2:?usage: strings.sh install <dir>}
    xcrun xcstringstool compile "$CAT" --output-directory "$DIR"
    mkdir -p "$DIR/en.lproj"   # English is the text in the code; the folder says Kelp speaks it
    [ -f "$DIR/en.lproj/Localizable.strings" ] || echo '/* English: the keys */' > "$DIR/en.lproj/Localizable.strings" ;;
  *) echo "usage: scripts/strings.sh sync | sort | install <dir>"; exit 2 ;;
esac

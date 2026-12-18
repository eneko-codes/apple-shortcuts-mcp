#!/bin/bash
set -euo pipefail

ROOT="${CHECK_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"

FOUND="$(grep -rnE 'ScriptingBridge|ShortcutsBridge|SBApplication|SBObject|SBElementArray' "$ROOT/Sources" "$ROOT/Package.swift" || true)"

OBJECTIVE_C="$(find "$ROOT/Sources" \( -name '*.m' -o -name '*.mm' -o -name '*.h' \) 2>/dev/null || true)"
if [ -n "$OBJECTIVE_C" ]; then
  FOUND="$FOUND"$'\n'"$OBJECTIVE_C"
fi

if [ -n "${FOUND//[$'\n']/}" ]; then
  echo "$FOUND" >&2
  echo "!! ScriptingBridge is not used in this repository: it turns a refused read into an empty value, hides the error number of an event, and raises Objective-C exceptions that cannot be caught from Swift." >&2
  echo "!! Send Apple events through ShortcutsConnection (Sources/ShortcutsMCPCore/AppleEvents.swift), build them from ShortcutsTerms (ShortcutsDictionary.swift) and read replies through ShortcutsSession (ShortcutsSession.swift)." >&2
  exit 1
fi

echo "    no ScriptingBridge"

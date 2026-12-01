#!/usr/bin/env bash
# Compile tests/flute_pure_test.sp with SourceMod's spcomp and run it in spshell (the bare SourcePawn VM).
#   SPCOMP=/path/to/spcomp SPSHELL=/path/to/spshell tools/run-pure-tests.sh
# spshell is not shipped with SourceMod: build it from github.com/alliedmodders/sourcepawn (AMBuild).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${OUT:-$ROOT/build}"
mkdir -p "$OUT"
"${SPCOMP:?set SPCOMP}" "$ROOT/scripting/tests/flute_pure_test.sp" -i"$ROOT/scripting" -o"$OUT/flute_pure_test.smx" >/dev/null
RESULT="$("${SPSHELL:?set SPSHELL}" "$OUT/flute_pure_test.smx" 2>&1 || true)"
echo "$RESULT"
grep -q "ALL PASS" <<<"$RESULT"

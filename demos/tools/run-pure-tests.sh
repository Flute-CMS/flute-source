#!/usr/bin/env bash
# Compile tests/demos_pure_test.sp with SourceMod's spcomp and run it in spshell (the bare SourcePawn VM).
#   SPCOMP=/path/to/spcomp SPSHELL=/path/to/spshell tools/run-pure-tests.sh
# spshell is not shipped with SourceMod: build it from github.com/alliedmodders/sourcepawn (AMBuild), see CI.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="${OUT:-$ROOT/build}"
mkdir -p "$OUT"
"${SPCOMP:?set SPCOMP}" "$ROOT/scripting/tests/demos_pure_test.sp" -i"$ROOT/scripting" -i"$ROOT/../connect/scripting" -E -o"$OUT/demos_pure_test.smx"
RESULT="$("${SPSHELL:?set SPSHELL}" "$OUT/demos_pure_test.smx" 2>&1 || true)"
echo "$RESULT"
grep -q "ALL PASS" <<<"$RESULT"

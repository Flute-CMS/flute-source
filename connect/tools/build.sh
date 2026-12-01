#!/usr/bin/env bash
# Builds plugins/flute_connect.smx with SourceMod's spcomp (Linux; macOS spcomp works too).
#   tools/build.sh                     # downloads SourceMod 1.12 + RIPExt includes into .tools/
#   SM_BRANCH=1.11 tools/build.sh
#   SPCOMP=/path/to/spcomp tools/build.sh
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TOOLS="$ROOT/.tools"
SM_BRANCH="${SM_BRANCH:-1.12}"
mkdir -p "$TOOLS" "$ROOT/plugins"
source "$ROOT/../tools/pins.sh"

if [[ -z "${SPCOMP:-}" ]]; then
  SPCOMP="$(fetch_spcomp "$TOOLS" "$SM_BRANCH")"
fi

RIPEXT_DIR="$TOOLS/ripext-$RIPEXT_VERSION"
fetch "$RIPEXT_URL" "$TOOLS/ripext-$RIPEXT_VERSION.zip" "$RIPEXT_SHA256"
if [[ ! -f "$RIPEXT_DIR/addons/sourcemod/scripting/include/ripext.inc" ]]; then
  mkdir -p "$RIPEXT_DIR"
  unzip -oq "$TOOLS/ripext-$RIPEXT_VERSION.zip" -d "$RIPEXT_DIR"
fi

INCLUDES=(-i"$ROOT/scripting" -i"$ROOT/scripting/include" -i"$RIPEXT_DIR/addons/sourcemod/scripting/include")
"$SPCOMP" "$ROOT/scripting/flute_connect.sp" "${INCLUDES[@]}" -E -o"$ROOT/plugins/flute_connect.smx"
"$SPCOMP" "$ROOT/scripting/tests/flute_pure_test.sp" -i"$ROOT/scripting" -E -o"$ROOT/plugins/flute_pure_test.smx" >/dev/null
echo "Build OK ($SM_BRANCH): $ROOT/plugins/flute_connect.smx"

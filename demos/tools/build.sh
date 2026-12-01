#!/usr/bin/env bash
# Builds plugins/flute_demos.smx with SourceMod's spcomp (Linux x86; on macOS/arm run it in an amd64 container).
#   tools/build.sh                     # downloads SourceMod 1.12 + the SteamWorks include into .tools/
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

SW_INC="$TOOLS/steamworks-${STEAMWORKS_COMMIT:0:7}/include"
fetch "$STEAMWORKS_INC_URL" "$SW_INC/SteamWorks.inc" "$STEAMWORKS_INC_SHA256"

"$SPCOMP" "$ROOT/scripting/flute_demos.sp" -i"$ROOT/scripting" -i"$ROOT/../connect/scripting" -i"$SW_INC" -E -o"$ROOT/plugins/flute_demos.smx"
"$SPCOMP" "$ROOT/scripting/tests/demos_pure_test.sp" -i"$ROOT/scripting" -i"$ROOT/../connect/scripting" -E -o"$ROOT/plugins/demos_pure_test.smx" >/dev/null
echo "Build OK ($SM_BRANCH): $ROOT/plugins/flute_demos.smx"

#!/usr/bin/env bash
# dist/FluteSourceDemos.zip laid out like the server's game folder (addons/sourcemod/..., cfg/sourcemod/...).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE="$ROOT/dist/stage"
SM="$STAGE/addons/sourcemod"
rm -rf "$ROOT/dist" && mkdir -p "$SM/plugins" "$SM/scripting/demos" "$SM/scripting/flute" "$STAGE/cfg/sourcemod"
cp "$ROOT/plugins/flute_demos.smx" "$SM/plugins/"
cp "$ROOT/scripting/flute_demos.sp" "$SM/scripting/"
cp "$ROOT"/scripting/demos/*.sp "$SM/scripting/demos/"
cp "$ROOT"/../connect/scripting/flute/pure.sp "$ROOT"/../connect/scripting/flute/pure_guard.sp "$SM/scripting/flute/"
cp "$ROOT/cfg/sourcemod/flute_demos.cfg" "$STAGE/cfg/sourcemod/"
cp "$ROOT/../docs/demos/README.md" "$ROOT/../docs/demos/README.ru.md" "$STAGE/"
(cd "$STAGE" && zip -qr "$ROOT/dist/FluteSourceDemos.zip" .)
echo "$ROOT/dist/FluteSourceDemos.zip"

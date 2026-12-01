#!/usr/bin/env bash
# dist/FluteSourceConnect.zip laid out like the server's game folder (addons/sourcemod/...).
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
STAGE="$ROOT/dist/stage/addons/sourcemod"
rm -rf "$ROOT/dist" && mkdir -p "$STAGE/plugins" "$STAGE/configs" "$STAGE/translations" "$STAGE/scripting/flute" "$STAGE/scripting/include"
cp "$ROOT/plugins/flute_connect.smx" "$STAGE/plugins/"
cp "$ROOT/configs/flute_connect.cfg" "$STAGE/configs/"
cp "$ROOT/translations/flute_connect.phrases.txt" "$STAGE/translations/"
cp "$ROOT/scripting/flute_connect.sp" "$STAGE/scripting/"
cp "$ROOT"/scripting/flute/*.sp "$STAGE/scripting/flute/"
cp "$ROOT"/scripting/include/*.inc "$STAGE/scripting/include/"
(cd "$ROOT/dist/stage" && zip -qr "$ROOT/dist/FluteSourceConnect.zip" addons)
echo "$ROOT/dist/FluteSourceConnect.zip"

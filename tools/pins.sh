# Toolchain of both plugins, sourced by connect/tools/build.sh and demos/tools/build.sh. Every download is
# checked against its SHA-256, so a replaced release file fails the build instead of shipping.
SM_111_URL="https://sm.alliedmods.net/smdrop/1.11/sourcemod-1.11.0-git6970-linux.tar.gz"
SM_111_SHA256="75ebcd0e8aa7192b83ac2e21a645638261fb1bc6882ec12f8736ac6aca7c29a7"
SM_112_URL="https://sm.alliedmods.net/smdrop/1.12/sourcemod-1.12.0-git7260-linux.tar.gz"
SM_112_SHA256="b01719e6143bc7d5bb63aae8086d031574da6ef838f041ba4b8ab72c8c75b888"
RIPEXT_VERSION="1.3.2"
RIPEXT_URL="https://github.com/ErikMinekus/sm-ripext/releases/download/$RIPEXT_VERSION/sm-ripext-$RIPEXT_VERSION-linux.zip"
RIPEXT_SHA256="c3afa6173b2d5210110e139b00cfb03f04c5615f44840d83be46aa60fc497624"
# master: the 1.2.3c include does not compile on SM 1.12
STEAMWORKS_COMMIT="f0c1b62dff615511b27824aaa2815c7dc58d2716"
STEAMWORKS_INC_URL="https://raw.githubusercontent.com/KyleSanderson/SteamWorks/$STEAMWORKS_COMMIT/Pawn/includes/SteamWorks.inc"
STEAMWORKS_INC_SHA256="e636b7da86d2a95c7cd4a89275eff7ea9e7f5cadaa7287937943591865d2b341"

sha256_of() {
  if command -v sha256sum >/dev/null; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

# fetch <url> <file> <sha256>: downloads once, checks the hash every time
fetch() {
  local url="$1" out="$2" sha="$3"
  if [[ ! -f "$out" ]]; then
    mkdir -p "$(dirname "$out")"
    curl -fsSL "$url" -o "$out.part"
    mv "$out.part" "$out"
  fi
  if [[ "$(sha256_of "$out")" != "$sha" ]]; then
    echo "SHA-256 mismatch for $url" >&2
    rm -f "$out"
    exit 1
  fi
}

# fetch_spcomp <tools dir> <1.11|1.12>: prints the path of spcomp
fetch_spcomp() {
  local tools="$1" branch="$2" url sha
  case "$branch" in
    1.11) url="$SM_111_URL"; sha="$SM_111_SHA256" ;;
    1.12) url="$SM_112_URL"; sha="$SM_112_SHA256" ;;
    *) echo "SM_BRANCH must be 1.11 or 1.12" >&2; exit 1 ;;
  esac
  fetch "$url" "$tools/sm-$branch.tar.gz" "$sha"
  if [[ ! -x "$tools/sm-$branch/addons/sourcemod/scripting/spcomp" ]]; then
    mkdir -p "$tools/sm-$branch"
    tar -xzf "$tools/sm-$branch.tar.gz" -C "$tools/sm-$branch" addons/sourcemod/scripting
  fi
  echo "$tools/sm-$branch/addons/sourcemod/scripting/spcomp"
}

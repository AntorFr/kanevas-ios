#!/bin/sh
# Fills the generated parts of the trial: vendored web libraries, the prebuilt Wasm modules, synthetic sounds,
# and (with --site) a copy of the built Kanevas site. Nothing here is committed; nothing is installed globally.
#   KANEVAS_WEB_SRC  a Kanevas checkout with rust/pkg (and dist/public) built; default: ../kanevas-base next to this repo
# Needs node/npm and ffmpeg in the PATH.
set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
src=${KANEVAS_WEB_SRC:-"$here/../../../kanevas-base"}
[ -d "$src/rust/pkg" ] || { echo "no rust/pkg under $src" >&2; exit 1; }

(cd "$here/outils" && npm ci --no-audit --no-fund --silent)

vendor="$here/Web/vendor"
rm -rf "$vendor" && mkdir -p "$vendor/three" "$vendor/sqlite"
cp "$here/outils/node_modules/three/build/three.module.min.js" "$here/outils/node_modules/three/build/three.core.min.js" "$vendor/three/"
jswasm="$here/outils/node_modules/@sqlite.org/sqlite-wasm/sqlite-wasm/jswasm"
cp "$jswasm/sqlite3.mjs" "$jswasm/sqlite3.wasm" "$jswasm/sqlite3-opfs-async-proxy.js" "$vendor/sqlite/"
for module in coeur exemple battlemap_core; do
  mkdir -p "$vendor/$module"
  cp "$src/rust/pkg/$module/$module.js" "$src/rust/pkg/$module/${module}_bg.wasm" "$vendor/$module/"
done

# Synthetic tones, quiet on purpose (the simulator plays through the Mac's speakers).
sons="$here/Web/sons"
rm -rf "$sons" && mkdir -p "$sons"
tone() { ffmpeg -hide_banner -loglevel error -y -f lavfi -i "sine=frequency=$2:duration=$3" -af "volume=0.05" -ac 2 -ar 44100 -b:a 128k "$sons/$1.mp3"; }
tone fond 220 8
tone bruitage 880 4
tone long 330 600

if [ "${1:-}" = "--site" ]; then
  [ -d "$src/dist/public" ] || { echo "no dist/public under $src" >&2; exit 1; }
  rm -rf "$here/Site" && cp -R "$src/dist/public" "$here/Site"
fi
du -sh "$here/Web" "$here/Web/vendor" "$here/Web/sons"
[ -d "$here/Site" ] && du -sh "$here/Site" || true

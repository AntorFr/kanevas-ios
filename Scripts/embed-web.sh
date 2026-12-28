#!/bin/sh
# Copies the built Kanevas site into App/Web/, where the app takes the pages of the table mode from (AD-table-4).
# App/Web/ is never committed; the next build puts it in the app.
# Usage: embed-web.sh [folder]
#   without argument: the site of the pinned archive (Scripts/fetch-kanevas-web.sh), VERSION = that release;
#   folder: a local build (the `dist/public` of a Kanevas checkout), VERSION = dev-<commit of that checkout>.
# Exit: 0 done; 1 the folder is not a built site, or the pin is wrong; 3 bench problem (network, disk).
set -u

repo_root="$(cd "$(dirname "$0")/.." && pwd -P)"
target="$repo_root/App/Web"

fail() { echo "embed-web: $2" >&2; exit "$1"; }

if [ $# -gt 0 ]; then
  site="$1"
  [ -d "$site" ] || fail 1 "no folder $site"
  commit="$(git -C "$site" rev-parse --short HEAD 2>/dev/null)" || commit=unknown
  version="dev-$commit"
else
  archive="$(sh "$repo_root/Scripts/fetch-kanevas-web.sh")" || exit $?
  site="$archive/dist/public"
  version="$(head -n 1 "$archive/VERSION" | tr -d '[:space:]')"
fi
[ -f "$site/index.html" ] && [ -d "$site/assets" ] || fail 1 "$site is not a built site (index.html and assets/ expected)"
grep -q -- '<!--KANEVAS_BOUCHON-->' "$site/index.html" || fail 1 "$site/index.html has no <!--KANEVAS_BOUCHON--> mark"

# Copied aside, then swapped: an interrupted copy never leaves half a site in place.
work="$(mktemp -d "$repo_root/App/.web.XXXXXX")" || fail 3 "App/ is not writable"
trap 'rm -rf "$work"' EXIT
cp -RL "$site" "$work/Web" || fail 3 "copy of $site failed"
echo "$version" > "$work/Web/VERSION"
rm -rf "$target"
mv "$work/Web" "$target" || fail 3 "cannot move the copy to $target"
echo "$version"

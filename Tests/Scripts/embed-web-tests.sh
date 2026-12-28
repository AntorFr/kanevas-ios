#!/bin/sh
# Tests of Scripts/embed-web.sh, on a copy of the script in a temporary repository: App/Web/ of this one is not touched.
# No network, no bench. Usage: sh Tests/Scripts/embed-web-tests.sh      Exit 0 = all green, 1 = at least one red.
set -u

root="$(cd "$(dirname "$0")/../.." && pwd -P)"
tmp="$(cd "$(mktemp -d)" && pwd -P)"
trap 'rm -rf "$tmp"' EXIT

fails=0
ok()  { echo "ok   $1"; }
bad() { echo "FAIL $1 -- $2"; fails=$((fails + 1)); }
is()  { if [ "$2" = "$3" ]; then ok "$1"; else bad "$1" "expected '$2', got '$3'"; fi; }

repo="$tmp/repo"; mkdir -p "$repo/Scripts" "$repo/App"
cp "$root/Scripts/embed-web.sh" "$repo/Scripts/"
site="$tmp/site"; mkdir -p "$site/assets"
echo '<head><!--KANEVAS_BOUCHON--></head>' > "$site/index.html"; echo 'one' > "$site/assets/a.js"
embed() { sh "$repo/Scripts/embed-web.sh" "$@" >"$tmp/out" 2>"$tmp/err"; rc=$?; }

embed "$site"
is "local_folder_exits_0" 0 "$rc"
is "tree_is_kept" one "$(cat "$repo/App/Web/assets/a.js" 2>/dev/null)"
is "folder_out_of_git_is_dev_unknown" dev-unknown "$(cat "$repo/App/Web/VERSION" 2>/dev/null)"

git init -q "$site" && git -C "$site" -c user.name=t -c user.email=t@example.org commit -q --allow-empty -m x
rm "$site/assets/a.js"; echo 'two' > "$site/assets/b.js"
embed "$site"
is "local_version_names_the_commit" "dev-$(git -C "$site" rev-parse --short HEAD)" "$(cat "$repo/App/Web/VERSION")"
[ ! -e "$repo/App/Web/assets/a.js" ] && [ -f "$repo/App/Web/assets/b.js" ] && ok "previous_site_is_replaced" || bad "previous_site_is_replaced" "$(ls "$repo/App/Web/assets")"

mkdir "$tmp/empty"; embed "$tmp/empty"
is "not_a_site_exits_1" 1 "$rc"
[ -f "$repo/App/Web/assets/b.js" ] && ok "refusal_keeps_the_previous_site" || bad "refusal_keeps_the_previous_site" "App/Web changed"
embed "$tmp/absent"; is "absent_folder_exits_1" 1 "$rc"
mkdir -p "$tmp/unmarked/assets"; echo '<head></head>' > "$tmp/unmarked/index.html"
embed "$tmp/unmarked"; is "index_without_mark_exits_1" 1 "$rc"

mkdir -p "$tmp/archive/dist"; cp -R "$site" "$tmp/archive/dist/public"; echo 9.9.9 > "$tmp/archive/VERSION"
printf '#!/bin/sh\necho "%s"\n' "$tmp/archive" > "$repo/Scripts/fetch-kanevas-web.sh"
embed
is "pinned_archive_exits_0" 0 "$rc"
is "pinned_archive_gives_its_version" 9.9.9 "$(cat "$repo/App/Web/VERSION")"
printf '#!/bin/sh\necho "no network" >&2\nexit 3\n' > "$repo/Scripts/fetch-kanevas-web.sh"
embed; is "fetch_failure_keeps_its_code" 3 "$rc"

is "nothing_left_behind" "Web" "$(ls -A "$repo/App")"
(cd "$root" && git check-ignore -q App/Web/index.html) && ok "embedded_site_is_ignored_by_git" || bad "embedded_site_is_ignored_by_git" "not ignored"

echo; [ "$fails" -eq 0 ] && echo "all green" || echo "$fails red"
[ "$fails" -eq 0 ]

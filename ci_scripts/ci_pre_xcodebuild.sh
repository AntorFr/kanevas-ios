#!/bin/sh
# Xcode Cloud, before each xcodebuild. The tests run in a second environment (test-without-building) where Apple
# says the sources may be missing: say what is there, and install node, which the UI tests' stub needs.
set -e
[ "${CI_XCODEBUILD_ACTION:-}" = "test-without-building" ] || exit 0
root="${CI_PRIMARY_REPOSITORY_PATH:-$(cd "$(dirname "$0")/.." && pwd)}"
for f in KANEVAS_WEB_VERSION Scripts/fetch-kanevas-web.sh; do
  if [ -f "$root/$f" ]; then echo "trial: $f present"; else echo "trial: $f MISSING"; fi
done
if [ -n "${HTTPS_PROXY:-}" ]; then echo "trial: HTTPS_PROXY set"; else echo "trial: no HTTPS_PROXY"; fi
command -v node >/dev/null 2>&1 || HOMEBREW_NO_AUTO_UPDATE=1 brew install node
echo "trial: node $(node --version) at $(command -v node)"

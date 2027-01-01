#!/bin/sh
# Xcode Cloud, after the clone: the Xcode project is not committed, XcodeGen writes it from project.yml.
set -e
cd "$(dirname "$0")/.."
command -v xcodegen >/dev/null 2>&1 || HOMEBREW_NO_AUTO_UPDATE=1 brew install xcodegen
xcodegen --version
xcodegen generate

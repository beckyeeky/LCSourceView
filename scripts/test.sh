#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
xcrun --sdk macosx clang -fobjc-arc -framework Foundation Sources/Catalog.m Sources/Installed.m Sources/PluginRelease.m tests/CatalogTests.m -o "$stage/test"
"$stage/test"
xcrun --sdk macosx clang -fobjc-arc -framework Foundation -larchive Sources/Catalog.m Sources/UpdateIPA.m \
  Sources/AppUpdateFiles.m tests/AppUpdateTests.m -o "$stage/app-test"
"$stage/app-test" "$stage"
if [[ $# -gt 0 ]]; then
  xcrun --sdk macosx clang -fobjc-arc -framework Foundation Sources/Catalog.m Sources/PluginRelease.m \
    Sources/PluginFile.m tests/PluginInstallTests.m -o "$stage/install-test"
  "$stage/install-test" "$1" "$stage"
fi

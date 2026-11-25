#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
xcrun --sdk macosx clang -fobjc-arc -framework Foundation Sources/Catalog.m Sources/Installed.m tests/CatalogTests.m -o "$stage/test"
"$stage/test"

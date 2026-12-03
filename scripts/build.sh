#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p dist
stage=$(mktemp -d dist/.build.XXXXXX)
trap 'rm -rf "$stage"' EXIT
binary="$stage/LCSourceView.dylib"
frameworks=(-framework Foundation -framework UIKit -framework ImageIO -framework CoreFoundation -framework CoreGraphics)
install_name=@rpath/LCSourceView.dylib
plugin_version=$(awk -F'"' '/^#define LCSV_PLUGIN_VERSION / {print $2}' Sources/PluginRelease.h)
[[ "$plugin_version" =~ ^[0-9]+(\.[0-9]+){0,2}$ ]]
if [[ $(uname -s) == Darwin ]]; then
  sdk=$(xcrun --sdk iphoneos --show-sdk-path)
  cc=$(xcrun --sdk iphoneos -f clang)
else
  sdk=${IOS_SDKROOT:?Set IOS_SDKROOT to an iPhoneOS SDK directory}
  cc=${CC:-clang}
fi
# The baseline host already links libarchive. Some Xcode iPhoneOS SDKs omit its stub.
if [[ -e "$sdk/usr/lib/libarchive.tbd" ]]; then
  frameworks+=(-larchive)
elif [[ $(uname -s) == Darwin ]]; then
  for symbol in archive_read_{new,support_format_zip,open_filename,next_header,data_into_fd,free} archive_entry_{pathname,filetype,perm,hardlink}; do
    frameworks+=(-Xlinker -U -Xlinker "_$symbol")
  done
else
  frameworks+=(-larchive)
fi
objects=()
for source in Sources/*.m; do
  object="$stage/$(basename "$source" .m).o"
  "$cc" -target arm64-apple-ios15.0 -isysroot "$sdk" -fobjc-arc -fblocks -Os -fvisibility=hidden \
    -Wall -Wextra -Werror -Wno-unused-parameter -c "$source" -o "$object"
  objects+=("$object")
done
if [[ $(uname -s) == Darwin ]]; then
  "$cc" -target arm64-apple-ios15.0 -isysroot "$sdk" -dynamiclib -Wl,-install_name,"$install_name" \
    -Wl,-current_version,"$plugin_version" \
    "${objects[@]}" "${frameworks[@]}" -o "$binary"
  codesign --force -s - "$binary"
  codesign --verify --strict "$binary"
else
  sdk_version=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["Version"])' "$sdk/SDKSettings.json")
  "${LD64_LLD:-ld64.lld}" -arch arm64 -dylib -syslibroot "$sdk" -platform_version ios 15.0 "$sdk_version" \
    -adhoc_codesign -install_name "$install_name" -current_version "$plugin_version" \
    "${objects[@]}" "${frameworks[@]}" -lSystem -lobjc -o "$binary"
fi
mv "$binary" dist/LCSourceView.dylib
file dist/LCSourceView.dylib

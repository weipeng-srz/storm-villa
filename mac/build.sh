#!/bin/bash
# Build for Apple silicon with the command line tools. Metal shaders are
# compiled at launch by the device, so there is no Xcode Metal tools dependency.
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -f node_modules/three/package.json ]]; then
  echo 'Run npm ci from the project root before building.' >&2
  exit 1
fi
export CLANG_MODULE_CACHE_PATH="$PWD/.mac-build/modules"
mkdir -p "$CLANG_MODULE_CACHE_PATH" mac/Build
if [[ ! -f .mac-build/CapeRain.icns || mac/Tools/Icon.swift -nt .mac-build/CapeRain.icns ]]; then
  swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" mac/Tools/Icon.swift .mac-build/CapeRain.iconset
  iconutil -c icns .mac-build/CapeRain.iconset -o .mac-build/CapeRain.icns
fi
node mac/Tools/export-paths.mjs
sourceID="$(node mac/Tools/fingerprint.mjs source)"
name="${1:-岬雨}"
case "$name" in (*/*|''|.*) echo 'Choose a local app name' >&2; exit 2;; esac
work="$(mktemp -d "$PWD/.mac-build/assembly-XXXXXX")"
# Only this invocation owns the temporary directory. If upgrading, the
# previously installed app is swapped here after all verification succeeds.
trap 'rm -rf -- "$work"' EXIT
app="$work/$name.app"
dest="$PWD/mac/Build/$name.app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res"
cp mac/Info.plist "$app/Contents/"
cp .mac-build/CapeRain.icns "$res/"
cp node_modules/three/LICENSE "$res/THREE-LICENSE.txt"
node --max-old-space-size=14200 mac/Tools/bake.mjs "$res"
cat mac/Shaders/{Shared,Botany,Gallery,House,Kitchen,Clouds,Surfaces,Paving,Water,Ocean,Rain,Droplets,Cove,Pipeline,Reflections,Light,Transport,Glazing,Film}.metal > "$res/lighting.metal"
# Light-path reuse requires a motion-free volume for every cached segment.
# An edited scene can still run safely with the complete tracer.
if node mac/Tools/room-bounds.mjs --certify "$res" > "$work/room-bounds.json"; then
  cp "$work/room-bounds.json" "$res/"
else
  printf '%s\n' 'Indoor cache disabled. Falling back to full ray tracing.' >&2
fi
plutil -lint "$app/Contents/Info.plist"
swiftc -target arm64-apple-macos14.0 -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    -swift-version 5 -O -whole-module-optimization \
    mac/Sources/*.swift -o "$app/Contents/MacOS/CapeRain"
buildID="$(node mac/Tools/fingerprint.mjs write "$app" "$sourceID")"
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
if [[ -L "$dest" ]]; then
  echo 'Refusing to replace a symlink' >&2; exit 3
fi
if [[ -e "$dest" ]]; then
  if [[ "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist")" != 'studio.caperain.sanctuary' ]]; then
    echo "Refusing to replace an unrelated app" >&2; exit 3
  fi
fi
node mac/Tools/fingerprint.mjs verify "$app" "$buildID"
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" mac/Tools/install.swift "$app" "$dest"
echo "Installed $buildID"
du -sh "$dest"

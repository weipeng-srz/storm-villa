#!/bin/bash
# Compile against the same source and scene as the signed app.
set -euo pipefail
cd "$(dirname "$0")/.."
mode="${1:-performance}"
label="${2:-$mode-$(date +%Y%m%d-%H%M%S)-$$}"
case "$mode" in
  performance|present|paired|passes|walk) ;;
  *) echo 'Usage: bash mac/benchmark.sh [performance|present|paired|passes|walk] [label]' >&2; exit 2 ;;
esac
[[ "$label" =~ ^[a-zA-Z0-9_-]+$ && $# -le 2 ]] || { echo 'Invalid label or arguments' >&2; exit 2; }
app="$PWD/mac/Build/岬雨.app"
res="$app/Contents/Resources"
verify(){
  codesign --verify --deep --strict "$app"
  node mac/Tools/fingerprint.mjs verify "$app" "${EXPECTED_BUILD:-}"
}
id="$(verify)"
[[ "$("$app/Contents/MacOS/CapeRain" --version)" == "$id" ]]
export EXPECTED_BUILD="$id"
export CLANG_MODULE_CACHE_PATH="$PWD/.mac-build/modules"
out="$PWD/mac/Proof/$id/$label"
[[ ! -e "$out" && ! -L "$out" ]] || { echo 'Choose an unused output label.' >&2; exit 2; }
mkdir -p "$CLANG_MODULE_CACHE_PATH" "$PWD/mac/Proof/$id"
bin="$(mktemp -d "$PWD/.mac-build/bench-XXXXXX")"
trap 'rm -rf -- "$bin"' EXIT
compiler=(swiftc -module-cache-path "$CLANG_MODULE_CACHE_PATH" -swift-version 5 -target arm64-apple-macos14.0 -O -whole-module-optimization)
actors=(mac/Sources/{World,AssetCatalog,Forest,ForestPanels,ForestStill,Rest,Navigation,Player,Walk}.swift)
render=("${actors[@]}" mac/Sources/{Rain,Renderer,StillView,Visibility,Upscaler}.swift)
echo "$out"
case "$mode" in
  performance)
    "${compiler[@]}" -D CURRENT -D PROFILE "${render[@]}" mac/Tools/perf-check.swift -o "$bin/measure"
    VIEWS="${VIEWS:-1,2,3,6}" WARMUP="${WARMUP:-4}" DURATION="${DURATION:-32}" \
      W="${W:-1920}" H="${H:-1080}" LEVEL="${LEVEL:-2}" SCALE="${SCALE:-1}" \
      "$bin/measure" "$res" "$out"
    ;;
  present)
    node mac/Tools/present-check.mjs "$bin" --build
    "$bin/present-check" --self-test
    "$bin/present-check" --verify "$app"
    VIEW="${VIEW:-1}" LEVEL="${LEVEL:-2}" WARMUP="${WARMUP:-4}" DURATION="${DURATION:-30}" \
      "$bin/present-check" "$app" "$out"
    ;;
  paired)
    "${compiler[@]}" "${render[@]}" mac/Sources/Capture.swift mac/Tools/paired-check.swift -o "$bin/paired"
    CONTROL="${CONTROL:-CAPE_NO_STILL,CAPE_NO_ROOM_CACHE}" VIEWS="${VIEWS:-1,2,3,6,9,16}" \
      WARMUP_FRAMES="${WARMUP_FRAMES:-54}" PAIRS="${PAIRS:-48}" LEVEL="${LEVEL:-2}" \
      "$bin/paired" "$res" "$out"
    ;;
  passes)
    node mac/Tools/pass-timing.mjs "$bin" --build
    PASS_MODE="${PASS_MODE:-auto}" VIEWS="${VIEWS:-1,2,3,6,9}" WARMUP_FRAMES="${WARMUP_FRAMES:-30}" \
      FRAMES="${FRAMES:-60}" LEVEL="${LEVEL:-2}" "$bin/pass-check" "$res" "$out"
    ;;
  walk)
    "${compiler[@]}" "${actors[@]}" mac/Sources/Sound.swift mac/Tools/walk-audio.swift -o "$bin/audio"
    "${compiler[@]}" "${render[@]}" mac/Sources/Capture.swift mac/Tools/walk-movie.swift -o "$bin/movie"
    fps="${FPS:-30}"
    "$bin/audio" "$res" "$bin/audio.wav" --fps "$fps"
    W="${W:-1280}" H="${H:-720}" FPS="$fps" LEVEL="${LEVEL:-2}" \
      "$bin/movie" "$res" "$out" --wav "$bin/audio.wav"
    "$bin/audio" "$res" "$bin/checked.wav" --fps "$fps" --camera "$out/camera.csv"
    cmp "$bin/audio.wav" "$bin/checked.wav"
    ;;
esac
verify > "$out/verified-build.txt"
echo "Verified $id · $out"

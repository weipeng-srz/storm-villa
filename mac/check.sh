#!/bin/bash
# Run against the installed native build only. Outputs have their own
# manifest so a developer rendering cannot be mistaken for a release test.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$(bash mac/Tools/app-path.sh --require)"
export CAPE_RESOURCES="$app/Contents/Resources"
verify_release(){
  codesign --verify --deep --strict "$app"
  node mac/Tools/fingerprint.mjs verify "$app" "${EXPECTED_BUILD:-}"
}
id="$(verify_release)"
[[ "$("$app/Contents/MacOS/CapeRain" --version)" == "$id" ]]
export EXPECTED_BUILD="$id"
label="${1:-checks}"
[[ "$label" =~ ^[a-zA-Z0-9_-]+$ ]] || { echo 'Choose a short output label' >&2; exit 2; }
for dir in .mac-build mac/Proof; do
  if [[ -L "$dir" ]]; then echo "Refusing symbolic link: $dir" >&2; exit 3; fi
  if [[ -e "$dir" && ! -d "$dir" ]]; then echo "Expected an ordinary directory: $dir" >&2; exit 3; fi
done
if [[ -L "mac/Proof/$id" || ( -e "mac/Proof/$id" && ! -d "mac/Proof/$id" ) ]]; then
  echo "Refusing symbolic link or non-directory: mac/Proof/$id" >&2; exit 3
fi
mkdir -p ".mac-build/modules" "mac/Proof/$id"
bin="$(mktemp -d "$PWD/.mac-build/check-XXXXXX")"
trap 'rm -rf -- "$bin"' EXIT
out="mac/Proof/$id/$label"
mkdir "$out"
printf 'Testing %s in %s\n' "$id" "$out"
# Validate the installed release shader with the build-time checker: static
# checks (entry points, duplicates, delimiters) plus the device compile.
# CAPE_SKIP_SHADER_CHECK=1 keeps the static checks and skips the device pass.
swift -module-cache-path "$PWD/.mac-build/modules" mac/Tools/compile-shader.swift "$CAPE_RESOURCES/lighting.metal" | tee "$out/shader.txt"
compiler=(swiftc -target arm64-apple-macos14.0 -module-cache-path "$PWD/.mac-build/modules" -swift-version 5 -O)
actors=(mac/Sources/{World,AssetCatalog,AssetValidation,HouseVisibility,Forest,ForestPanels,ForestStill,Rest,Navigation,Player,Adjustments}.swift)
compile_check(){
  local tool="$1"
  shift
  "${compiler[@]}" "$@" "mac/Tools/$tool.swift" -o "$bin/$tool"
}
compile_check gate-check mac/Sources/PresentationGate.swift
compile_check options-check "${actors[@]}" mac/Sources/{Rain,Renderer,StillView,Visibility,Upscaler}.swift
compile_check still-check "${actors[@]}" mac/Sources/StillView.swift
compile_check player-check "${actors[@]}"
compile_check navigation-check -D WALK_CHECK "${actors[@]}" mac/Sources/Walk.swift
compile_check gym-walk "${actors[@]}"
compile_check audio-check -D WALK_CHECK "${actors[@]}" mac/Sources/{Walk,Sound}.swift
compile_check geometry-check "${actors[@]}"
compile_check rain-check "${actors[@]}" mac/Sources/Rain.swift
compile_check wind-check "${actors[@]}" mac/Sources/{Rain,Renderer,StillView,Visibility,Upscaler}.swift
compile_check stability-check
node mac/Tools/export-paths.mjs --check
node mac/Tools/botany-check.mjs "$app" --json > "$out/botany.json"
node -e 'console.log("Leaf geometry",JSON.parse(require("node:fs").readFileSync(process.argv[1])).current.counts)' "$out/botany.json"
"$bin/gate-check" | tee "$out/gate.txt"
"$bin/options-check" "$CAPE_RESOURCES" | tee "$out/options.txt"
"$bin/still-check" "$CAPE_RESOURCES" | tee "$out/still.tsv"
CAPE_NO_STILL=1 "$bin/still-check" "$CAPE_RESOURCES" --disabled > "$out/still-disabled.tsv"
"$bin/player-check" "$CAPE_RESOURCES" | tee "$out/player.txt"
"$bin/navigation-check" "$CAPE_RESOURCES" | tee "$out/navigation.txt"
node mac/Tools/export-paths.mjs --trace | "$bin/navigation-check" "$CAPE_RESOURCES" --compare | tee "$out/trace.txt"
"$bin/gym-walk" "$CAPE_RESOURCES" --check-mesh | tee "$out/gym.txt"
"$bin/audio-check" "$CAPE_RESOURCES" | tee "$out/audio.txt"
"$bin/geometry-check" "$CAPE_RESOURCES" | tee "$out/geometry.txt"
"$bin/rain-check" | tee "$out/rain.txt"
"$bin/wind-check" "$CAPE_RESOURCES" | tee "$out/wind.txt"
# An optional second argument is the label of a completed frozen-clock run.
if [[ -n "${2:-}" ]]; then
  [[ "$2" =~ ^[a-zA-Z0-9_-]+$ ]]
  sourceDir="mac/Proof/$id/$2"
  [[ "$(<"$sourceDir/verified-build.txt")" == "$id" ]]
  count="$(node -e '
    const r=JSON.parse(require("node:fs").readFileSync(process.argv[1]))
    if(r.build!==process.env.EXPECTED_BUILD || r.options.FREEZE!=="1" ||
       r.options.STEPS!=="1" || Number(r.options.DT)===0 || r.samples<2) throw Error("Expected fixed-clock live capture")
    console.log(r.samples)' "$sourceDir/capture.json")"
  "$bin/stability-check" "$sourceDir" 1 "$count" --full > "$out/stability.tsv"
  "$bin/stability-check" "$sourceDir" 1 "$count" > "$out/edges.tsv"
  echo "Analysed $sourceDir, $count frames per camera"
fi
verify_release > "$out/verified-build.txt"
echo "Checks complete for $id"

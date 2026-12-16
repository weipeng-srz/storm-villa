#!/bin/bash
# Usage: W=1280 H=720 N=6 bash mac/review.sh live 1 2 3 4
#        W=2160 H=3840 DT=0 N=16 LEVEL=3 bash mac/review.sh phone cover
#        bash mac/review.sh ui --smoke
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/mac/Build/岬雨.app"
exe="$app/Contents/MacOS/CapeRain"
codesign --verify --deep --strict "$app"
id="$(node mac/Tools/fingerprint.mjs verify "$app" "${EXPECTED_BUILD:-}")"
[[ "$("$exe" --version)" == "$id" ]] || { echo "ID mismatch" >&2; exit 3; }
label="${1:?Choose a label for this run}"
shift
[[ "$label" =~ ^[a-zA-Z0-9_-]+$ && $# -gt 0 ]] || { echo "Invalid label or missing views" >&2; exit 2; }
mkdir -p "mac/Proof/$id"
out="mac/Proof/$id/$label"
mkdir "$out"
echo "$out"
export EXPECTED_BUILD="$id"
if [[ "$1" == "--smoke" ]]; then
  "$exe" --smoke "$out"
else
  "$exe" --capture "$out" "$@"
fi
codesign --verify --deep --strict "$app"
node mac/Tools/fingerprint.mjs verify "$app" "$id" > "$out/verified-build.txt"

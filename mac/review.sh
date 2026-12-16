#!/bin/bash
# Usage: W=1280 H=720 N=6 bash mac/review.sh live 1 2 3 4
#        W=2160 H=3840 DT=0 N=16 LEVEL=3 bash mac/review.sh phone cover
#        bash mac/review.sh ui --smoke
#        CAPE_APP_NAME=Other bash mac/review.sh live 1 2   (non-default build name)
#
# The bundle is resolved by mac/Tools/app-path.sh (CAPE_APP_NAME >
# .mac-build/current-app > 岬雨). verify-build checks signature, fingerprint
# (including the executable), Info.plist and --version both before and after
# capture, so a bundle replaced or rebuilt mid-run cannot leave a "verified"
# record.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$(bash mac/Tools/app-path.sh --require)"
exe="$app/Contents/MacOS/CapeRain"
verify_app(){
  local expected="${1:-}"
  local args=(node mac/Tools/verify-build.mjs app "$app")
  if [[ -n "$expected" ]]; then
    args+=(--expected "$expected")
  fi
  "${args[@]}"
}
label="${1:?Choose a label for this run}"
shift
[[ "$label" =~ ^[a-zA-Z0-9_-]+$ && $# -gt 0 ]] || { echo "Invalid label or missing views" >&2; exit 2; }
if [[ "$1" == "--smoke" && $# -ne 1 ]]; then
  echo '--smoke accepts no view arguments' >&2
  exit 2
fi
id="$(verify_app "${EXPECTED_BUILD:-}")"
proof="$PWD/mac/Proof"
if [[ -L "$proof" ]]; then
  echo 'Refusing symbolic link: mac/Proof' >&2
  exit 3
fi
if [[ -e "$proof" && ! -d "$proof" ]]; then
  echo 'Expected an ordinary directory: mac/Proof' >&2
  exit 3
fi
if [[ -L "$proof/$id" || ( -e "$proof/$id" && ! -d "$proof/$id" ) ]]; then
  echo "Refusing symbolic link or non-directory: mac/Proof/$id" >&2
  exit 3
fi
mkdir -p "$proof/$id"
out="mac/Proof/$id/$label"
if [[ -e "$out" || -L "$out" ]]; then
  echo "Output label already exists: $out" >&2
  exit 2
fi
mkdir "$out"
echo "$out"
export EXPECTED_BUILD="$id"
if [[ "$1" == "--smoke" ]]; then
  "$exe" --smoke "$out"
else
  "$exe" --capture "$out" "$@"
fi
# Re-verify the same build after capture. A different or stale bundle, source
# tree or executable hash fails here before a verified-build record is written.
after="$(verify_app "$id")"
[[ "$after" == "$id" ]] || { echo "Build changed during capture: $after" >&2; exit 3; }
printf '%s\n' "$id" > "$out/verified-build.txt"

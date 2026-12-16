#!/bin/bash
# Generate the two settled captures compared by mac/Tools/culling-check.py.
#
#   bash mac/Tools/culling-capture.sh              # 24 default views
#   bash mac/Tools/culling-capture.sh --lenses     # 26 standard daylight lenses
#   bash mac/Tools/culling-capture.sh --no-check   # capture only
#
# A group (allObjects) sets CAPE_NO_STILL=1; B group (filtered) sets
# CAPE_NO_STILL=0. Both use the same signed build, PROFILE=1 logs, the same
# dynamic weather and a dwell long enough for StillView's 0.4 s settleTime
# (N=48, DT=0.016 -> 0.752 s). Outputs land in mac/Proof/cr-<id>/:
#   build.json  allObjects/  allObjects.log  filtered/  filtered.log
# and culling-check.py writes culling/{report.md,report.json,views.csv,
# inputs.sha256}. Existing capture directories are never overwritten.
set -euo pipefail
cd "$(dirname "$0")/../.."
app="$PWD/mac/Build/岬雨.app"
exe="$app/Contents/MacOS/CapeRain"
[[ -x "$exe" ]] || { echo "Missing $exe; run npm run build first" >&2; exit 2; }
codesign --verify --deep --strict "$app"
id="$(node mac/Tools/fingerprint.mjs verify "$app" "${EXPECTED_BUILD:-}")"
[[ "$("$exe" --version)" == "$id" ]] || { echo "Build id mismatch ($id)" >&2; exit 3; }
[[ "$id" =~ ^cr-[0-9a-f]{16}$ ]] || { echo "Unexpected build id $id" >&2; exit 2; }
root="mac/Proof/$id"
lenses=0
check=1
for arg in "$@"; do
  case "$arg" in
    --lenses) lenses=1 ;;
    --no-check) check=0 ;;
    *) echo "Usage: culling-capture.sh [--lenses] [--no-check]" >&2; exit 2 ;;
  esac
done
if [[ "$lenses" == 1 ]]; then
  views=(1 2 3 4 6 9 20 19 approach courtGlass poolRake poolDown insideSea entrySea
         wood pillow stone stairs dew orchid border palm fig 5 16 bluff)
else
  views=(1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20
         poolRake insideSea approach entrySea)
fi
[[ -z "${VIEWS:-}" ]] || read -r -a views <<< "$VIEWS"
W="${W:-1440}"; H="${H:-810}"; N="${N:-48}"; LEVEL="${LEVEL:-2}"
DT="${DT:-0.016}"; TIME="${TIME:-4.735}"
# Reject a too-short dwell before spending GPU time: StillView needs 0.4 s.
node -e '
  const N=Number(process.argv[1]),dt=Number(process.argv[2])
  const dwell=(N-1)*Math.min(.1,dt)
  if(!(dwell>=.4-1e-9)){console.error(`N=${N} DT=${dt}: dwell ${dwell.toFixed(4)} s < 0.4 s`);process.exit(2)}
' "$N" "$DT"
mkdir -p "$root"
build="$app/Contents/Resources/build.json"
if [[ -e "$root/build.json" ]]; then
  cmp -s "$build" "$root/build.json" || {
    echo "$root/build.json differs from the installed build; use a new build" >&2; exit 2; }
else
  cp "$build" "$root/build.json"
fi
capture() {
  local name="$1" flag="$2"
  [[ ! -e "$root/$name" ]] || { echo "Refusing to overwrite $root/$name" >&2; exit 2; }
  [[ ! -e "$root/$name.log" ]] || { echo "Refusing to overwrite $root/$name.log" >&2; exit 2; }
  echo "Capturing $name (CAPE_NO_STILL=$flag, PROFILE=1, W=$W H=$H N=$N LEVEL=$LEVEL DT=$DT TIME=$TIME, ${#views[@]} views)..."
  W="$W" H="$H" N="$N" LEVEL="$LEVEL" DT="$DT" TIME="$TIME" \
    PROFILE=1 CAPE_NO_STILL="$flag" EXPECTED_BUILD="$id" \
    bash mac/review.sh "$name" "${views[@]}" > "$root/$name.log"
}
capture allObjects 1
capture filtered 0
if [[ "$check" == 1 ]]; then
  python="${PYTHON:-python3}"
  if [[ "$lenses" == 1 || -n "${VIEWS:-}" ]]; then
    "$python" -B mac/Tools/culling-check.py "$root" --views "${views[@]}"
  else
    "$python" -B mac/Tools/culling-check.py "$root"
  fi
fi

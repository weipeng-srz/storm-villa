#!/bin/bash
# Resolve the app bundle selected for build/QA scripts.
#
# Precedence:
#   CAPE_APP        explicit bundle path (for a build kept outside mac/Build)
#   CAPE_APP_NAME   app name under mac/Build
#   .mac-build/current-app   name recorded by the last successful build.sh
#   岬雨            default
#
# Usage:
#   app="$(bash mac/Tools/app-path.sh [--require])"
#   name="$(bash mac/Tools/app-path.sh --name)"
#   bash mac/Tools/app-path.sh --check-name "$name"
#
# The recorded name is only a hint; it is validated like an explicit name and
# never followed through a symbolic link. Keep the name resolution here so
# review/check/benchmark and build.sh cannot drift to different bundles.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd -P)"
default_name='岬雨'
pointer="$root/.mac-build/current-app"

fail(){ printf 'app-path: %s\n' "$*" >&2; exit 2; }

# Names are one path component without the .app suffix. Reject separators,
# hidden names, control characters and anything that would be confusing as a
# bundle name so scripts can safely interpolate it into paths.
valid_name(){
  local n="$1"
  [[ -n "$n" ]] || return 1
  [[ "$n" != */* && "$n" != .* && "$n" != *.app ]] || return 1
  [[ "$n" != *[[:cntrl:]]* ]] || return 1
  [[ "$n" == "${n#"${n%%[![:space:]]*}"}" && "$n" == "${n%"${n##*[![:space:]]}"}" ]] || return 1
  return 0
}

read_pointer(){
  [[ -e "$pointer" || -L "$pointer" ]] || return 1
  [[ -f "$pointer" && ! -L "$pointer" ]] || fail ".mac-build/current-app is not a regular file"
  local n
  n="$(head -n 1 -- "$pointer")"
  valid_name "$n" || fail ".mac-build/current-app does not contain a valid app name: '$n'"
  printf '%s' "$n"
}

mode=path
require=0
check_name=''
while (($#)); do
  case "$1" in
    --name) mode=name; shift ;;
    --path) mode=path; shift ;;
    --require) require=1; shift ;;
    --check-name)
      (($# >= 2)) || fail '--check-name needs a name'
      check_name="$2"; mode=check; shift 2 ;;
    *) fail "unknown argument: $1" ;;
  esac
done

if [[ "$mode" == check ]]; then
  valid_name "$check_name" || fail "Choose a local app name without '/', leading '.', trailing whitespace or '.app': '$check_name'"
  exit 0
fi

if [[ -n "${CAPE_APP:-}" ]]; then
  path="$CAPE_APP"
  [[ "$path" == /* ]] || path="$PWD/$path"
  base="${path##*/}"
  [[ "$base" == *.app ]] || fail "CAPE_APP must name an .app bundle: $CAPE_APP"
  name="${base%.app}"
  valid_name "$name" || fail "CAPE_APP has an invalid bundle name: $CAPE_APP"
elif [[ -n "${CAPE_APP_NAME:-}" ]]; then
  name="$CAPE_APP_NAME"
  valid_name "$name" || fail "CAPE_APP_NAME is not a valid app name: '$name'"
  path="$root/mac/Build/$name.app"
else
  name="$(read_pointer || printf '%s' "$default_name")"
  path="$root/mac/Build/$name.app"
fi

if [[ "$mode" == name ]]; then
  printf '%s\n' "$name"
  exit 0
fi

if [[ "$require" == 1 ]]; then
  if [[ -L "$path" || ! -d "$path" ]]; then
    hint=''
    if [[ -d "$root/mac/Build" && ! -L "$root/mac/Build" ]]; then
      built="$(cd "$root/mac/Build" && for entry in *.app; do [[ -d "$entry" && ! -L "$entry" ]] && printf '%s ' "${entry%.app}"; done)"
      [[ -n "$built" ]] && hint=" Built: $built"
    fi
    printf 'app-path: app bundle not found (or is a symbolic link): %s.%s Run npm run build or set CAPE_APP_NAME.%s\n' \
      "$path" '' "$hint" >&2
    exit 3
  fi
fi
printf '%s\n' "$path"

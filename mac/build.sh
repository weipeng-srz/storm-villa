#!/bin/bash
# Build for Apple silicon with the command line tools. Metal shaders are
# compiled at launch by the device, so there is no Xcode Metal tools
# dependency; the build compiles the same concatenated source once to catch
# syntax errors, then verifies the signed bundle before replacing the app.
#
# Usage: bash mac/build.sh [app-name]
#   The default name is 岬雨. CAPE_APP_NAME sets it when no argument is given;
#   a conflicting argument and environment are rejected. The installed name is
#   recorded in .mac-build/current-app for review/check/benchmark.
#   CAPE_BUILD_SMOKE=0  skip the pre-install --smoke run (default: run it;
#                       the smoke harness needs a GUI session)
#   CAPE_SKIP_SHADER_CHECK=1  skip the build-time Metal compile
#   CAPE_BAKE_HEAP=<MB> override the bake heap limit (default 14200)
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
app_tool="$root/mac/Tools/app-path.sh"
verify="$root/mac/Tools/verify-build.mjs"

if [[ $# -gt 1 ]]; then
  echo 'Usage: bash mac/build.sh [app-name]' >&2
  exit 2
fi
if [[ ! -f node_modules/three/package.json ]]; then
  echo 'Run npm ci from the project root before building.' >&2
  exit 1
fi
for tool in node swift swiftc iconutil codesign plutil shasum; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing required tool: $tool" >&2; exit 1; }
done

# App name: an explicit argument must agree with CAPE_APP_NAME when both are set.
arg_name="${1:-}"
if [[ $# -eq 1 && -z "$arg_name" ]]; then
  echo 'Choose a local app name' >&2
  exit 2
fi
env_name="${CAPE_APP_NAME:-}"
name="${arg_name:-${env_name:-岬雨}}"
if [[ -n "$arg_name" && -n "$env_name" && "$arg_name" != "$env_name" ]]; then
  echo "App name mismatch: argument '$arg_name' vs CAPE_APP_NAME '$env_name'" >&2
  exit 2
fi
if ! bash "$app_tool" --check-name "$name"; then
  exit 2
fi

# Generated paths must be ordinary directories. A symbolic link here could
# redirect the assembly, the cache or the installed bundle outside the
# checkout, so refuse before reading or writing them.
for dir in mac/Resources mac/Build .mac-build; do
  if [[ -L "$dir" ]]; then
    echo "Refusing symbolic link: $dir" >&2
    exit 3
  fi
  if [[ -e "$dir" && ! -d "$dir" ]]; then
    echo "Expected an ordinary directory: $dir" >&2
    exit 3
  fi
done
if [[ -L mac/Resources/route.json ]]; then
  echo 'Refusing to replace a symbolic link: mac/Resources/route.json' >&2
  exit 3
fi
if [[ -e mac/Resources/route.json && ! -f mac/Resources/route.json ]]; then
  echo 'Expected a regular file: mac/Resources/route.json' >&2
  exit 3
fi

# Refuse to overwrite a symlink, a non-bundle or an unrelated app before
# spending time on the build. install.swift checks again atomically at swap.
dest="$PWD/mac/Build/$name.app"
if [[ -L "$dest" ]]; then
  echo 'Refusing to replace a symlink' >&2
  exit 3
fi
if [[ -e "$dest" ]]; then
  if [[ ! -d "$dest" ]]; then
    echo 'Refusing to replace a non-directory' >&2
    exit 3
  fi
  if [[ "$(plutil -extract CFBundleIdentifier raw "$dest/Contents/Info.plist" 2>/dev/null || true)" != 'studio.caperain.sanctuary' ]]; then
    echo 'Refusing to replace an unrelated app' >&2
    exit 3
  fi
fi

# Toolchain, installed Three.js version against the lockfile, Three.js import
# closure, shader inventory inputs and input symlinks are checked before any
# generated state is touched.
node "$verify" preflight

export CLANG_MODULE_CACHE_PATH="$PWD/.mac-build/modules"
mkdir -p "$CLANG_MODULE_CACHE_PATH" mac/Build

work="$(mktemp -d "$PWD/.mac-build/assembly-XXXXXX")"
keepWork=0
cleanup(){
  if [[ "${keepWork:-0}" == 1 ]]; then
    printf 'Build work kept for recovery: %s\n' "$work" >&2
  else
    rm -rf -- "$work"
  fi
}
trap cleanup EXIT

# The icon cache is keyed by the SHA-256 of Icon.swift instead of mtime, so a
# touched/older copy cannot reuse stale art and an edited file always rebuilds.
icns="$PWD/.mac-build/CapeRain.icns"
icon_hash_file="$PWD/.mac-build/Icon.sha256"
icon_hash="$(shasum -a 256 mac/Tools/Icon.swift | awk '{print $1}')"
need_icon=1
if [[ -f "$icns" && ! -L "$icns" && -s "$icns" && -f "$icon_hash_file" && ! -L "$icon_hash_file" ]]; then
  if [[ "$(cat "$icon_hash_file")" == "$icon_hash" ]]; then
    need_icon=0
  fi
fi
if [[ "$need_icon" == 1 ]]; then
  iconset="$work/CapeRain.iconset"
  mkdir -p "$iconset"
  swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" mac/Tools/Icon.swift "$iconset"
  tmp_icns="$work/CapeRain.icns"
  iconutil -c icns "$iconset" -o "$tmp_icns"
  [[ -s "$tmp_icns" ]] || { echo 'Icon generation produced no icns' >&2; exit 1; }
  rm -f -- "$icns" "$icon_hash_file"
  mv -f -- "$tmp_icns" "$icns"
  printf '%s\n' "$icon_hash" > "$work/Icon.sha256"
  mv -f -- "$work/Icon.sha256" "$icon_hash_file"
fi
[[ -s "$icns" && ! -L "$icns" ]] || { echo 'Icon cache is missing or invalid: .mac-build/CapeRain.icns' >&2; exit 1; }

node mac/Tools/export-paths.mjs
sourceID="$(node mac/Tools/fingerprint.mjs source)"

# Shader order is the shared-source order; verify-build rejects missing,
# extra, empty, duplicate or symlinked shaders before they are concatenated.
shader_names=(Shared Botany Gallery House Kitchen Clouds Surfaces Paving Water Ocean Rain Droplets Cove Pipeline Reflections Light Transport Glazing Film)
node "$verify" shaders "${shader_names[@]}"
shader_paths=()
for shader in "${shader_names[@]}"; do
  shader_paths+=("mac/Shaders/$shader.metal")
done

app="$work/$name.app"
res="$app/Contents/Resources"
mkdir -p "$app/Contents/MacOS" "$res"
cp mac/Info.plist "$app/Contents/"
cp "$icns" "$res/CapeRain.icns"
cp node_modules/three/LICENSE "$res/THREE-LICENSE.txt"
cat "${shader_paths[@]}" > "$res/lighting.metal"
[[ -s "$res/lighting.metal" ]] || { echo 'Concatenated shader source is empty' >&2; exit 1; }

# Run the shader validator on the exact runtime source once. It checks
# delimiters, duplicate definitions, required entry points and build order,
# then Metal-compiles the same source the app passes to makeLibrary. Exit
# codes (mac/Tools/compile-shader.swift): 0 ok, 1 failure, 2 usage, 3 no
# Metal device. CAPE_SKIP_SHADER_CHECK=1 keeps the static checks and skips
# only the device compile; a missing device is a portability warning.
case "${CAPE_SKIP_SHADER_CHECK:-0}" in
  0|1) ;;
  *) echo 'CAPE_SKIP_SHADER_CHECK must be 0 or 1' >&2; exit 2 ;;
esac
shader_status=0
shader_output=''
if [[ "${CAPE_SKIP_SHADER_CHECK:-0}" == 1 ]]; then
  shader_output="$(CAPE_SKIP_SHADER_CHECK=1 swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" mac/Tools/compile-shader.swift "$res/lighting.metal" 2>&1)" || shader_status=$?
else
  shader_output="$(swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" mac/Tools/compile-shader.swift "$res/lighting.metal" 2>&1)" || shader_status=$?
fi
if [[ "$shader_status" == 0 ]]; then
  printf '%s\n' "$shader_output"
elif [[ "$shader_status" == 3 ]]; then
  printf '%s\n' "$shader_output" >&2
  echo 'Warning: no Metal device available; skipped the device shader compile (static checks passed).' >&2
else
  printf '%s\n' "$shader_output" >&2
  echo 'Shader validation failed; the installed app was not replaced.' >&2
  exit 1
fi

bake_heap="${CAPE_BAKE_HEAP:-14200}"
if [[ ! "$bake_heap" =~ ^[0-9]+$ ]] || ((bake_heap < 2048)); then
  echo 'CAPE_BAKE_HEAP must be a heap limit in MB (at least 2048)' >&2
  exit 2
fi
node --max-old-space-size="$bake_heap" mac/Tools/bake.mjs "$res"

# Light-path reuse requires a motion-free volume for every cached segment.
# An edited scene can still run safely with the complete tracer, but a failed
# certification must be visible: never copy a stale certificate and always
# report the fallback as a warning in the build output and final summary.
room_cache=0
if node mac/Tools/room-bounds.mjs --certify "$res" > "$work/room-bounds.json" 2> "$work/room-bounds.err"; then
  cp "$work/room-bounds.json" "$res/"
  room_cache=1
else
  rm -f -- "$res/room-bounds.json"
  cat "$work/room-bounds.err" >&2 || true
  reason="$(tail -n 1 "$work/room-bounds.err" 2>/dev/null || true)"
  echo "WARNING: room-bounds certification failed${reason:+: $reason}" >&2
  echo 'WARNING: indoor light-path cache disabled; falling back to full ray tracing.' >&2
fi
plutil -lint "$app/Contents/Info.plist"
swiftc -target arm64-apple-macos14.0 -module-cache-path "$CLANG_MODULE_CACHE_PATH" \
    -swift-version 5 -O -whole-module-optimization \
    mac/Sources/*.swift -o "$app/Contents/MacOS/CapeRain"

buildID="$(node mac/Tools/fingerprint.mjs write "$app" "$sourceID")"
# build.json must exist before signing so codesign seals it; the executable
# digest in build.json is signing-invariant (see fingerprint.mjs machoDigest).
codesign --force --sign - "$app"
codesign --verify --strict --deep "$app"
# Full pre-install verification: bundle structure, Info.plist, executable
# coverage, signed three runtime, signature, fingerprint and --version.
node "$verify" app "$app" --expected "$buildID" >/dev/null

# The pre-install smoke run is the default release gate: it needs a GUI
# session and a healthy app. Signature, structure, executable coverage,
# shader and fingerprint checks above run before it; a smoke failure aborts
# before the installed app is replaced. Set CAPE_BUILD_SMOKE=0 only for a
# headless session or a deliberate build-only run.
case "${CAPE_BUILD_SMOKE:-1}" in
  1)
    mkdir -p "$work/smoke"
    if ! "$app/Contents/MacOS/CapeRain" --smoke "$work/smoke"; then
      echo 'Pre-install --smoke failed; the installed app was not replaced.' >&2
      echo 'Inspect with npm run smoke; set CAPE_BUILD_SMOKE=0 only when no GUI session is available.' >&2
      exit 1
    fi
    ;;
  0) echo 'Skipping pre-install --smoke (CAPE_BUILD_SMOKE=0)' >&2 ;;
  *) echo 'CAPE_BUILD_SMOKE must be 0 or 1' >&2; exit 2 ;;
esac

# The installed bundle is only replaced after every check above passed.
# install.swift re-validates both bundles and the target directory at swap.
dest_old=0
if [[ -e "$dest" ]]; then
  dest_old=1
fi
swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" mac/Tools/install.swift "$app" "$dest"

# After a successful swap the previous bundle sits at "$app" (work dir) when
# dest_old=1. Verify the installed copy, and put the previous bundle back if
# anything about the installed copy fails.
if node "$verify" app "$dest" --expected "$buildID" >/dev/null; then
  installed=1
else
  installed=0
fi
if [[ "$installed" != 1 ]]; then
  echo 'Installed app failed verification; rolling back.' >&2
  if [[ "$dest_old" == 1 && -e "$app" && ! -L "$app" ]]; then
    if swift -module-cache-path "$CLANG_MODULE_CACHE_PATH" mac/Tools/install.swift "$app" "$dest"; then
      echo 'Restored the previous app.' >&2
    else
      keepWork=1
      echo "Rollback failed; the previous app is preserved at: $app" >&2
    fi
  elif [[ -e "$dest" && ! -L "$dest" ]]; then
    if mv -- "$dest" "$work/rolled-back.app"; then
      echo 'Removed the failed fresh install.' >&2
    else
      keepWork=1
      echo "Could not undo the fresh install at: $dest" >&2
    fi
  else
    keepWork=1
    echo 'Could not locate the installed bundle or the previous app for rollback.' >&2
  fi
  exit 1
fi

# Record the selected name for review/check/benchmark. The pointer is a plain
# file under the verified real .mac-build directory, replaced atomically.
pointer="$PWD/.mac-build/current-app"
rm -f -- "$pointer" "$PWD/.mac-build/current-app.tmp"
printf '%s\n' "$name" > "$PWD/.mac-build/current-app.tmp"
mv -f -- "$PWD/.mac-build/current-app.tmp" "$pointer"

if [[ "$room_cache" == 1 ]]; then
  echo "Installed $buildID (indoor cache enabled)"
else
  echo "Installed $buildID (WARNING: indoor cache disabled; full ray tracing fallback)"
fi
du -sh "$dest"

#!/bin/bash
# Tests for scripts/build-app.sh: argument checks, then one release build
# with stand-in tools (no network, no Go) into a temporary build directory.
# Checks the bundle layout, Info.plist, link counts, signatures and zip.
# The app is never launched.
set -u

HERE="$(cd -P "$(dirname "$0")" && pwd -P)"
SCRIPT="$HERE/../../scripts/build-app.sh"
REPO="$(cd -P "$HERE/../.." && pwd -P)"
FAILS=0
[ -f "$SCRIPT" ] || { echo "FAIL - build-app.sh not found: $SCRIPT"; exit 1; }

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wgm-build-app.XXXXXX")" || exit 1
ROOT="$(cd -P "$ROOT" && pwd -P)"
trap 'rm -rf "$ROOT"' EXIT

ok() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; [ -n "${2:-}" ] && echo "       $2"; FAILS=$((FAILS + 1)); }
expect() { # expect DESC test-args...
  local desc="$1"; shift
  if "$@"; then ok "$desc"; else fail "$desc"; fi
}

OUT=""; CODE=0
BUILD="$ROOT/build"
cli() { # cli ARGS...: run the script with its output in BUILD
  OUT="$(WGM_BUILD_DIR="$BUILD" /bin/bash "$SCRIPT" "$@" 2>&1)"
  CODE=$?
}
expect_code() { # expect_code WANT DESC
  if [ "$CODE" = "$1" ]; then ok "$2"; else fail "$2" "code=$CODE want=$1 out=[$OUT]"; fi
}
nothing_built() { [ ! -e "$BUILD/WG-multi.app" ] && ! ls "$BUILD"/*.zip >/dev/null 2>&1; }

# Stand-in tools: Mach-O copies of /usr/bin/true and a wg-quick script.
tools() { # tools DIR NAME...: a tools dir holding NAME...
  local dir="$1" t; shift
  mkdir -p "$dir"
  for t in "$@"; do
    case "$t" in
      wg-quick) printf '#!/usr/bin/env bash\necho wg-quick\n' > "$dir/$t" ;;
      *) cp /usr/bin/true "$dir/$t" ;;
    esac
    chmod 755 "$dir/$t"
  done
}
ALL="bash wg wg-quick wireguard-go"
tools "$ROOT/full" $ALL
printf '# test sources\n' > "$ROOT/full/SOURCES.txt"
tools "$ROOT/nogo" bash wg wg-quick

# --- arguments --------------------------------------------------------------
cli
expect_code 2 "no arguments -> 2"
for v in "" 1 1.2 1.2.3.4 v1.2.3 1.2.x "1.2.3 " " 1.2.3" 01.2.3a "1.2.3
4.5.6" ../1.2.3; do
  cli "$v" --tools "$ROOT/full"
  expect_code 2 "version [$v] -> 2"
done
cli 1.2.3 4.5.6 --tools "$ROOT/full"
expect_code 2 "two versions -> 2"
cli 1.2.3 --tools
expect_code 2 "--tools without DIR -> 2"
cli 1.2.3 --bogus --tools "$ROOT/full"
expect_code 2 "unknown option -> 2"
expect "bad usage: nothing built" nothing_built

# --- tools dir --------------------------------------------------------------
cli 1.2.3 --tools "$ROOT/missing"
expect_code 1 "missing tools dir -> 1"
cli 1.2.3 --tools "$ROOT/nogo"
expect_code 1 "tools without wireguard-go -> 1"
expect "tools without wireguard-go: message names it and --incomplete" \
  sh -c 'printf %s "$1" | grep -q wireguard-go && printf %s "$1" | grep -q -- --incomplete' _ "$OUT"
for t in bash wg wg-quick; do
  rm -rf "$ROOT/part"; tools "$ROOT/part" $ALL; rm "$ROOT/part/$t"
  cli 1.2.3 --tools "$ROOT/part" --incomplete
  expect_code 1 "tools without $t, even --incomplete -> 1"
done
rm -rf "$ROOT/link"; tools "$ROOT/link" bash wg wireguard-go
ln -s "$ROOT/full/wg-quick" "$ROOT/link/wg-quick"
cli 1.2.3 --tools "$ROOT/link"
expect_code 1 "symlinked tool -> 1"
rm -rf "$ROOT/dir"; tools "$ROOT/dir" bash wg wg-quick; mkdir "$ROOT/dir/wireguard-go"
cli 1.2.3 --tools "$ROOT/dir"
expect_code 1 "tool that is a directory -> 1"
expect "bad tools: nothing built" nothing_built

# --- release build with stand-in tools --------------------------------------
APP="$BUILD/WG-multi.app"
C="$APP/Contents"
cli 1.2.3 --tools "$ROOT/full"
expect_code 0 "build 1.2.3 -> 0"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$C/Info.plist" 2>/dev/null; }
expect "executable in MacOS" [ -x "$C/MacOS/WGMulti" ]
expect "executable is arm64 Mach-O" sh -c 'lipo -archs "$1" | grep -qx arm64' _ "$C/MacOS/WGMulti"
expect "Info.plist short version 1.2.3" [ "$(plist CFBundleShortVersionString)" = 1.2.3 ]
expect "Info.plist bundle version 1.2.3" [ "$(plist CFBundleVersion)" = 1.2.3 ]
expect "Info.plist bundle id" [ "$(plist CFBundleIdentifier)" = io.github.axolotty.wg-multi ]
expect "Info.plist display name" [ "$(plist CFBundleDisplayName)" = WG-multi ]
expect "Info.plist executable" [ "$(plist CFBundleExecutable)" = WGMulti ]
expect "Info.plist LSUIElement true" [ "$(plist LSUIElement)" = true ]
expect "Info.plist minimum system 14.0" [ "$(plist LSMinimumSystemVersion)" = 14.0 ]
expect "Info.plist icon file AppIcon" [ "$(plist CFBundleIconFile)" = AppIcon ]
expect "app icon copied" cmp -s "$REPO/Resources/AppIcon.icns" "$C/Resources/AppIcon.icns"
expect "template Info.plist untouched" \
  [ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$REPO/Resources/Info.plist")" = 0.0.0 ]
expect "helper copied" cmp -s "$C/Resources/helper" "$REPO/Resources/helper"
expect "install.sh copied" cmp -s "$C/Resources/install.sh" "$REPO/Resources/install.sh"
for t in $ALL; do
  f="$C/Resources/tools/$t"
  expect "tool $t: regular file" sh -c '[ -f "$1" ] && [ ! -L "$1" ]' _ "$f"
  expect "tool $t: link count 1" [ "$(stat -f %l "$f")" = 1 ]
  expect "tool $t: mode 755" [ "$(stat -f %Lp "$f")" = 755 ]
  expect "tool $t: signed" codesign --verify "$f"
done
expect "tools: only the 4 tools" [ "$(ls "$C/Resources/tools" | tr '\n' ' ')" = "bash wg wg-quick wireguard-go " ]
expect "source tools dir untouched (link count 1)" [ "$(stat -f %l "$ROOT/full/bash")" = 1 ]
for f in "$REPO"/Resources/licenses/*; do
  expect "license $(basename "$f") copied" cmp -s "$f" "$C/Resources/licenses/$(basename "$f")"
done
expect "SOURCES.txt copied to licenses" cmp -s "$ROOT/full/SOURCES.txt" "$C/Resources/licenses/SOURCES.txt"
expect "app passes codesign --verify --strict" codesign --verify --strict "$APP"
expect "app is ad hoc signed with the bundle id" \
  sh -c 'codesign -dv "$1" 2>&1 | grep -qx "Identifier=io.github.axolotty.wg-multi" && codesign -dv "$1" 2>&1 | grep -q "Signature=adhoc"' _ "$APP"
ZIP="$BUILD/WG-multi-1.2.3.zip"
expect "zip written" [ -f "$ZIP" ]
mkdir "$ROOT/unzip"
ditto -x -k "$ZIP" "$ROOT/unzip"
expect "zip holds WG-multi.app at its root" [ "$(ls "$ROOT/unzip")" = WG-multi.app ]
expect "unzipped app passes codesign --verify --strict" codesign --verify --strict "$ROOT/unzip/WG-multi.app"
expect "unzipped tool link count 1" [ "$(stat -f %l "$ROOT/unzip/WG-multi.app/Contents/Resources/tools/bash")" = 1 ]

# A second build replaces the first.
cli 1.2.4 --tools "$ROOT/full"
expect_code 0 "rebuild 1.2.4 -> 0"
expect "rebuild: version 1.2.4" [ "$(plist CFBundleShortVersionString)" = 1.2.4 ]
expect "rebuild: zip 1.2.4 written" [ -f "$BUILD/WG-multi-1.2.4.zip" ]

# --- incomplete build -------------------------------------------------------
rm -rf "$BUILD"
cli 0.0.1 --tools "$ROOT/nogo" --incomplete
expect_code 0 "--incomplete build -> 0"
expect "--incomplete: app built" codesign --verify --strict "$APP"
expect "--incomplete: no zip" sh -c '! ls "$1"/*.zip >/dev/null 2>&1' _ "$BUILD"
expect "--incomplete: says no zip" sh -c 'printf %s "$1" | grep -qi "no zip"' _ "$OUT"
expect "--incomplete: wireguard-go absent" [ ! -e "$C/Resources/tools/wireguard-go" ]

echo
if [ "$FAILS" -ne 0 ]; then echo "$FAILS FAILED"; exit 1; fi
echo "ALL OK"

#!/bin/bash
# Builds WG-Multi.app (arm64, ad hoc signed) and its release zip.
#
# Usage: build-app.sh VERSION [--tools DIR] [--incomplete]
#   VERSION       release version, MAJOR.MINOR.PATCH (digits only); written
#                 to CFBundleShortVersionString and CFBundleVersion.
#   --tools DIR   use the tools already built in DIR (by build-tools.sh)
#                 instead of building them fresh into build/tools.
#   --incomplete  local use only: accept a tools dir without wireguard-go
#                 (build-tools.sh --skip-go). The app is built but no zip.
#
# Output: build/WG-Multi.app and build/WG-Multi-VERSION.zip (the build
# directory can be moved with WGM_BUILD_DIR, an absolute path, for tests).
# The bundle holds Contents/MacOS/WGMulti, Contents/Info.plist (from
# Resources/Info.plist) and Contents/Resources/{AppIcon.icns, helper, install.sh, tools/,
# licenses/, WGMulti_WGCore.bundle (translations)}. Tools are copied, never linked: the installer requires
# regular files with a link count of 1. licenses/ also gets the Go licences
# build-tools.sh collected for wireguard-go (go-LICENSE and one
# go-module-*-LICENSE per module listed in SOURCES.txt); a tools dir with
# wireguard-go but without them is refused.
#
# Exit codes: 0 ok, 1 failure, 2 usage.
set -euo pipefail
export LC_ALL=C

HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO="$(cd -P "$HERE/.." && pwd -P)"
RES="$REPO/Resources"
TOOLS="bash wg wg-quick wireguard-go"
RESOURCE_BUNDLE="WGMulti_WGCore.bundle"
VERSION_RE='^[0-9]+\.[0-9]+\.[0-9]+$'

die() { printf 'build-app: %s\n' "$*" >&2; exit 1; }
say() { printf '==> %s\n' "$*"; }
usage() { printf 'usage: build-app.sh VERSION [--tools DIR] [--incomplete]\n' >&2; exit 2; }
# shellcheck source=lproj-case.sh
. "$HERE/lproj-case.sh"

version="" tools_dir="" incomplete=0
while [ "$#" -gt 0 ]; do
  case "$1" in
    --tools) [ "$#" -ge 2 ] && [ -n "$2" ] || usage; tools_dir="$2"; shift 2 ;;
    --incomplete) incomplete=1; shift ;;
    -*) usage ;;
    *) [ -z "$version" ] || usage; version="$1"; shift ;;
  esac
done
[[ "$version" =~ $VERSION_RE ]] || usage

BUILD="${WGM_BUILD_DIR:-$REPO/build}"
case "$BUILD" in /*) ;; *) die "WGM_BUILD_DIR must be an absolute path: $BUILD" ;; esac
APP="$BUILD/WG-Multi.app"
ZIP="$BUILD/WG-Multi-$version.zip"

# check_tools DIR: the tools are regular files (not links), wireguard-go
# may be missing only with --incomplete.
check_tools() {
  local dir="$1" t f
  [ -d "$dir" ] && [ ! -L "$dir" ] || die "tools dir not found: $dir"
  for t in $TOOLS; do
    f="$dir/$t"
    if [ "$t" = wireguard-go ] && [ ! -e "$f" ] && [ ! -L "$f" ]; then
      [ "$incomplete" = 1 ] \
        || die "wireguard-go missing from $dir (pass --incomplete for a local build without it; no zip is then produced)"
      continue
    fi
    [ -f "$f" ] && [ ! -L "$f" ] || die "not a regular file: $f"
  done
}

# go_license_files DIR: the Go licence files DIR/licenses must hold, one per
# line: go-LICENSE, then the file of every "go-module" line of SOURCES.txt.
# Fails if any is missing or not a regular file, or no module is listed.
GOLIC_RE='^go-module-[A-Za-z0-9._~-]+-LICENSE$'
go_license_files() {
  local dir="$1" kind path ver file n=0
  [ -f "$dir/SOURCES.txt" ] && [ ! -L "$dir/SOURCES.txt" ] || die "SOURCES.txt missing from $dir"
  printf 'go-LICENSE\n'
  while read -r kind path ver file; do
    [ "$kind" = go-module ] || continue
    [[ "$file" =~ $GOLIC_RE ]] || die "unexpected Go licence name in SOURCES.txt: [$file]"
    printf '%s\n' "$file"
    n=$((n + 1))
  done < "$dir/SOURCES.txt"
  [ "$n" -gt 0 ] || die "no Go module listed in $dir/SOURCES.txt (wireguard-go needs their licences)"
}

check_go_licenses() { # check_go_licenses DIR
  local f files
  files="$(go_license_files "$1")" || exit 1
  for f in $files; do
    [ -f "$1/licenses/$f" ] && [ ! -L "$1/licenses/$f" ] || die "Go licence missing for wireguard-go: $1/licenses/$f"
  done
}

for t in swift codesign ditto; do
  command -v "$t" >/dev/null 2>&1 || die "missing tool: $t"
done
[ -x /usr/libexec/PlistBuddy ] || die "missing tool: /usr/libexec/PlistBuddy"
for f in "$RES/Info.plist" "$RES/AppIcon.icns" "$RES/helper" "$RES/install.sh"; do
  [ -f "$f" ] || die "missing resource: $f"
done
[ -d "$RES/licenses" ] || die "missing resource: $RES/licenses"

# Tools: given, or built fresh.
if [ -n "$tools_dir" ]; then
  check_tools "$tools_dir"
  [ ! -e "$tools_dir/wireguard-go" ] || check_go_licenses "$tools_dir"
else
  mkdir -p "$BUILD"
  tools_dir="$BUILD/tools"
  rm -rf "$tools_dir"
  if [ "$incomplete" = 1 ]; then
    "$HERE/build-tools.sh" --skip-go "$tools_dir"
  else
    "$HERE/build-tools.sh" "$tools_dir"
  fi
  check_tools "$tools_dir"
  [ ! -e "$tools_dir/wireguard-go" ] || check_go_licenses "$tools_dir"
fi

say "swift build (release, arm64)"
(cd "$REPO" && swift build -c release --arch arm64)
BIN="$(cd "$REPO" && swift build -c release --arch arm64 --show-bin-path)"
[ -f "$BIN/WGMulti" ] || die "executable not found: $BIN/WGMulti"

say "assemble $APP"
mkdir -p "$BUILD"
rm -rf "$APP" "$ZIP" "$ZIP.sig"
C="$APP/Contents"
mkdir -p "$C/MacOS" "$C/Resources/tools" "$C/Resources/licenses"
cp "$BIN/WGMulti" "$C/MacOS/WGMulti"
# WGCore's translations: Bundle.module looks for them in Contents/Resources.
[ -d "$BIN/$RESOURCE_BUNDLE" ] || die "resource bundle not found: $BIN/$RESOURCE_BUNDLE"
ditto "$BIN/$RESOURCE_BUNDLE" "$C/Resources/$RESOURCE_BUNDLE"
cp "$RES/Info.plist" "$C/Info.plist"
match_lproj_case "$C/Resources/$RESOURCE_BUNDLE" "$C/Info.plist" || die "cannot rename the .lproj folders"
cp "$RES/AppIcon.icns" "$C/Resources/AppIcon.icns"
cp "$RES/helper" "$C/Resources/helper"
cp "$RES/install.sh" "$C/Resources/install.sh"
for t in $TOOLS; do
  [ -f "$tools_dir/$t" ] || continue
  cp "$tools_dir/$t" "$C/Resources/tools/$t"
done
cp "$RES"/licenses/* "$C/Resources/licenses/"
[ ! -f "$tools_dir/SOURCES.txt" ] || cp "$tools_dir/SOURCES.txt" "$C/Resources/licenses/SOURCES.txt"
if [ -f "$C/Resources/tools/wireguard-go" ]; then
  go_files="$(go_license_files "$tools_dir")" || exit 1
  for f in $go_files; do cp "$tools_dir/licenses/$f" "$C/Resources/licenses/$f"; done
fi
chmod 755 "$C/MacOS/WGMulti" "$C/Resources/helper" "$C/Resources/install.sh" "$C/Resources/tools"/*
chmod 644 "$C/Info.plist" "$C/Resources/AppIcon.icns" "$C/Resources/licenses"/*
chmod -R u=rwX,go=rX "$C/Resources/$RESOURCE_BUNDLE"

/usr/libexec/PlistBuddy \
  -c "Set :CFBundleShortVersionString $version" \
  -c "Set :CFBundleVersion $version" \
  "$C/Info.plist"

# The installer refuses hard-linked tools.
for f in "$C/Resources/tools"/*; do
  [ "$(stat -f %l "$f")" = 1 ] || die "link count is not 1: $f"
done

say "sign (ad hoc)"
xattr -cr "$APP"
for f in "$C/Resources/tools"/*; do
  codesign -s - --force "$f"
done
codesign -s - --force "$APP"
codesign --verify --strict --verbose=2 "$APP"

if [ "$incomplete" = 1 ]; then
  say "--incomplete: $APP built, but no zip is produced (not fit for a release)"
  exit 0
fi
ditto -c -k --keepParent "$APP" "$ZIP"
say "done: $ZIP"

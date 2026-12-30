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
nothing_built() { [ ! -e "$BUILD/WG-Multi.app" ] && ! ls "$BUILD"/*.zip >/dev/null 2>&1; }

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
# go_licenses DIR: the Go licences build-tools.sh writes next to wireguard-go.
go_licenses() {
  mkdir -p "$1/licenses"
  printf 'Go licence\n' > "$1/licenses/go-LICENSE"
  printf 'x/sys licence\n' > "$1/licenses/go-module-golang.org_x_sys-LICENSE"
  printf 'x/net licence\n' > "$1/licenses/go-module-golang.org_x_net-LICENSE"
  printf '# test sources\ngo-module golang.org/x/sys v0.32.0 go-module-golang.org_x_sys-LICENSE\ngo-module golang.org/x/net v0.39.0 go-module-golang.org_x_net-LICENSE\n' > "$1/SOURCES.txt"
}
tools "$ROOT/full" $ALL
go_licenses "$ROOT/full"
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
# wireguard-go embeds Go code: its licences must come with it.
rm -rf "$ROOT/lic"; tools "$ROOT/lic" $ALL; go_licenses "$ROOT/lic"; rm "$ROOT/lic/licenses/go-LICENSE"
cli 1.2.3 --tools "$ROOT/lic"
expect_code 1 "wireguard-go without the Go licence -> 1"
rm -rf "$ROOT/lic"; tools "$ROOT/lic" $ALL; go_licenses "$ROOT/lic"; rm "$ROOT/lic/licenses/go-module-golang.org_x_net-LICENSE"
cli 1.2.3 --tools "$ROOT/lic"
expect_code 1 "wireguard-go without a module licence listed in SOURCES.txt -> 1"
expect "  the message names the file" sh -c 'printf %s "$1" | grep -q go-module-golang.org_x_net-LICENSE' _ "$OUT"
rm -rf "$ROOT/lic"; tools "$ROOT/lic" $ALL; go_licenses "$ROOT/lic"; printf '# no modules\n' > "$ROOT/lic/SOURCES.txt"
cli 1.2.3 --tools "$ROOT/lic"
expect_code 1 "wireguard-go with no module listed in SOURCES.txt -> 1"
rm -rf "$ROOT/lic"; tools "$ROOT/lic" $ALL; go_licenses "$ROOT/lic"; printf 'go-module a/b v1.0.0 ../../evil\n' >> "$ROOT/lic/SOURCES.txt"
cli 1.2.3 --tools "$ROOT/lic"
expect_code 1 "module licence with an unexpected file name -> 1"
rm -rf "$ROOT/lic"; tools "$ROOT/lic" $ALL; go_licenses "$ROOT/lic"
rm "$ROOT/lic/licenses/go-LICENSE"; ln -s /etc/hosts "$ROOT/lic/licenses/go-LICENSE"
cli 1.2.3 --tools "$ROOT/lic"
expect_code 1 "symlinked Go licence -> 1"
expect "bad tools: nothing built" nothing_built

# --- release build with stand-in tools --------------------------------------
APP="$BUILD/WG-Multi.app"
C="$APP/Contents"
cli 1.2.3 --tools "$ROOT/full"
expect_code 0 "build 1.2.3 -> 0"
plist() { /usr/libexec/PlistBuddy -c "Print :$1" "$C/Info.plist" 2>/dev/null; }
expect "executable in MacOS" [ -x "$C/MacOS/WGMulti" ]
expect "executable is arm64 Mach-O" sh -c 'lipo -archs "$1" | grep -qx arm64' _ "$C/MacOS/WGMulti"
expect "Info.plist short version 1.2.3" [ "$(plist CFBundleShortVersionString)" = 1.2.3 ]
expect "Info.plist bundle version 1.2.3" [ "$(plist CFBundleVersion)" = 1.2.3 ]
expect "Info.plist bundle id" [ "$(plist CFBundleIdentifier)" = io.github.axolotty.wg-multi ]
expect "Info.plist display name" [ "$(plist CFBundleDisplayName)" = WG-Multi ]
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
for f in go-LICENSE go-module-golang.org_x_sys-LICENSE go-module-golang.org_x_net-LICENSE; do
  expect "Go licence $f copied" cmp -s "$ROOT/full/licenses/$f" "$C/Resources/licenses/$f"
  expect "Go licence $f mode 644" [ "$(stat -f %Lp "$C/Resources/licenses/$f")" = 644 ]
done
expect "app passes codesign --verify --strict" codesign --verify --strict "$APP"

# Translations: WGCore's resource bundle, where Bundle.module looks in an app.
RB="$C/Resources/WGMulti_WGCore.bundle"
LANGS="$(cd "$REPO/Sources/WGCore/Resources" && ls -d *.lproj | sed 's/\.lproj$//' | sort | tr '\n' ' ')"
for l in de en es fr it ja zh-Hans; do
  expect "translations: $l in the sources" sh -c 'case " $1" in *" $2 "*) ;; *) exit 1 ;; esac' _ "$LANGS" "$l"
done
expect "resource bundle in Contents/Resources" [ -d "$RB" ]
# The layout inside the bundle depends on the toolchain (Command Line Tools:
# Contents/Resources/; Xcode's SwiftPM may differ), so look anywhere in it.
# The probes below check that the texts and plurals actually resolve.
for l in $LANGS; do
  expect "resource bundle: $l.lproj with Localizable texts" \
    sh -c 'find "$1" -type d -name "$2.lproj" -exec sh -c "ls \"\$1\"/Localizable.* >/dev/null 2>&1" _ {} \; -print | grep -q .' _ "$RB" "$l"
done
expect "Info.plist development region en" [ "$(plist CFBundleDevelopmentRegion)" = en ]
DECLARED="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleLocalizations' "$C/Info.plist" 2>/dev/null \
  | sed -n 's/^ *\([A-Za-z-]*\)$/\1/p' | sort | tr '\n' ' ')"
expect "Info.plist CFBundleLocalizations = the lproj folders ($LANGS)" [ "$DECLARED" = "$LANGS" ]

# Xcode's SwiftPM lowercases the .lproj folders (zh-hans.lproj): build-app.sh
# gives them back the case of CFBundleLocalizations. Checked on a stand-in bundle
# laid out as Xcode's toolchain does it.
CASE="$ROOT/case/X.bundle/Contents/Resources"
for d in en zh-hans ZH-HANT-x fr; do mkdir -p "$CASE/$d.lproj"; echo "$d" > "$CASE/$d.lproj/Localizable.strings"; done
(. "$REPO/scripts/lproj-case.sh" && match_lproj_case "$ROOT/case/X.bundle" "$C/Info.plist")
expect "lproj case: matching runs" [ $? = 0 ]
expect "lproj case: zh-hans.lproj renamed zh-Hans.lproj, contents kept" \
  [ "$(ls "$CASE" | LC_ALL=C sort | tr '\n' ' ')" = "ZH-HANT-x.lproj en.lproj fr.lproj zh-Hans.lproj " -a "$(cat "$CASE/zh-Hans.lproj/Localizable.strings")" = zh-hans ]
expect "app: every lproj folder has the case of CFBundleLocalizations" \
  [ "$(find "$RB" -type d -name '*.lproj' -exec basename {} .lproj \; | sort -u | tr '\n' ' ')" = "$LANGS" ]

# The language follows the user's, English otherwise. A stand-in executable in a
# copy of the bundle (the app itself is never launched) asks Foundation for the
# translation the resource bundle picks, as WGCore does.
PROBE="$ROOT/Probe.app"
ditto "$APP" "$PROBE"
cat > "$ROOT/probe.swift" <<'SWIFT'
import Foundation
let url = Bundle.main.resourceURL!.appendingPathComponent("WGMulti_WGCore.bundle")
guard let b = Bundle(url: url), let lang = b.preferredLocalizations.first,
      let path = b.path(forResource: lang, ofType: "lproj"), let l = Bundle(path: path) else { print("none"); exit(1) }
let plural = String(format: l.localizedString(forKey: "delete.done", value: "?", table: nil),
                    locale: Locale(identifier: lang), 2)
print(lang, l.localizedString(forKey: "common.cancel", value: "?", table: nil), "|", plural)
SWIFT
if swiftc -O -o "$PROBE/Contents/MacOS/WGMulti" "$ROOT/probe.swift" 2>"$ROOT/probe.err"; then
  probe() { "$PROBE/Contents/MacOS/WGMulti" -AppleLanguages "($1)" 2>&1; }
  expect "language fr -> French" [ "$(probe fr)" = "fr Annuler | 2 tunnels supprimés." ]
  expect "language fr-CA -> French" [ "$(probe fr-CA)" = "fr Annuler | 2 tunnels supprimés." ]
  expect "language en -> English" [ "$(probe en)" = "en Cancel | 2 tunnels deleted." ]
  expect "language without translation (sv) -> English" [ "$(probe sv)" = "en Cancel | 2 tunnels deleted." ]
  expect "languages sv, fr -> French (first translated)" [ "$(probe 'sv, fr')" = "fr Annuler | 2 tunnels supprimés." ]
  expect "language es -> Spanish" [ "$(probe es)" = "es Cancelar | 2 túneles eliminados." ]
  expect "language it -> Italian" [ "$(probe it)" = "it Annulla | 2 tunnel eliminati." ]
  expect "language de -> German" [ "$(probe de)" = "de Abbrechen | 2 Tunnel gelöscht." ]
  expect "language ja -> Japanese" [ "$(probe ja)" = "ja キャンセル | 2個のトンネルを削除しました。" ]
  expect "language zh-Hans -> Simplified Chinese" [ "$(probe zh-Hans)" = "zh-Hans 取消 | 已删除 2 个隧道。" ]
  expect "language zh-Hans-CN -> Simplified Chinese" [ "$(probe zh-Hans-CN)" = "zh-Hans 取消 | 已删除 2 个隧道。" ]
else
  fail "probe compiles" "$(cat "$ROOT/probe.err")"
fi
expect "app is ad hoc signed with the bundle id" \
  sh -c 'codesign -dv "$1" 2>&1 | grep -qx "Identifier=io.github.axolotty.wg-multi" && codesign -dv "$1" 2>&1 | grep -q "Signature=adhoc"' _ "$APP"
ZIP="$BUILD/WG-Multi-1.2.3.zip"
expect "zip written" [ -f "$ZIP" ]
mkdir "$ROOT/unzip"
ditto -x -k "$ZIP" "$ROOT/unzip"
expect "zip holds WG-Multi.app at its root" [ "$(ls "$ROOT/unzip")" = WG-Multi.app ]
expect "unzipped app passes codesign --verify --strict" codesign --verify --strict "$ROOT/unzip/WG-Multi.app"
expect "unzipped tool link count 1" [ "$(stat -f %l "$ROOT/unzip/WG-Multi.app/Contents/Resources/tools/bash")" = 1 ]

# A second build replaces the first.
cli 1.2.4 --tools "$ROOT/full"
expect_code 0 "rebuild 1.2.4 -> 0"
expect "rebuild: version 1.2.4" [ "$(plist CFBundleShortVersionString)" = 1.2.4 ]
expect "rebuild: zip 1.2.4 written" [ -f "$BUILD/WG-Multi-1.2.4.zip" ]

# --- incomplete build -------------------------------------------------------
rm -rf "$BUILD"
cli 0.0.1 --tools "$ROOT/nogo" --incomplete
expect_code 0 "--incomplete build -> 0"
expect "--incomplete: app built" codesign --verify --strict "$APP"
expect "--incomplete: no zip" sh -c '! ls "$1"/*.zip >/dev/null 2>&1' _ "$BUILD"
expect "--incomplete: says no zip" sh -c 'printf %s "$1" | grep -qi "no zip"' _ "$OUT"
expect "--incomplete: wireguard-go absent" [ ! -e "$C/Resources/tools/wireguard-go" ]
expect "--incomplete: no Go licence" [ ! -e "$C/Resources/licenses/go-LICENSE" ]

echo
if [ "$FAILS" -ne 0 ]; then echo "$FAILS FAILED"; exit 1; fi
echo "ALL OK"

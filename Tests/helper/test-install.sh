#!/bin/bash
# Self-contained tests for Resources/install.sh.
# Runs the installer in test mode as the current user against a temp PREFIX
# and ETC, then checks the layout and that the installed helper trusts it.
set -u

HERE="$(cd -P "$(dirname "$0")" && pwd -P)"
INSTALL="$HERE/../../Resources/install.sh"
SRC_HELPER_REAL="$HERE/../../Resources/helper"
FAILS=0
[ -f "$INSTALL" ] || { echo "FAIL - install.sh not found: $INSTALL"; exit 1; }
[ -f "$SRC_HELPER_REAL" ] || { echo "FAIL - helper not found: $SRC_HELPER_REAL"; exit 1; }

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wgm-install.XXXXXX")" || exit 1
ROOT="$(cd -P "$ROOT" && pwd -P)"
trap 'chmod -R u+w "$ROOT" 2>/dev/null; rm -rf "$ROOT"' EXIT

ME="$(id -un)"
SRC="$ROOT/src"
TOOLS="$SRC/tools"
HELPER="$SRC/helper"
mkdir -p "$TOOLS"
cp "$SRC_HELPER_REAL" "$HELPER"
for t in bash wg wg-quick wireguard-go; do
  printf '#!/bin/sh\necho %s\n' "$t" > "$TOOLS/$t"
done
chmod 644 "$HELPER" "$TOOLS"/*

PREFIX=""; ETC=""
fresh() { # new empty target
  PREFIX="$(mktemp -d "$ROOT/prefix.XXXXXX")"
  ETC="$(mktemp -d "$ROOT/etc.XXXXXX")"
  chmod 755 "$PREFIX" "$ETC"
}

OUT=""; ERR=""; CODE=0
run() { # run USER HELPER TOOLS (or any args)
  OUT="$(env WGM_TEST=1 WGM_PREFIX="$PREFIX" WGM_ETC="$ETC" /bin/bash -p "$INSTALL" "$@" 2>"$ROOT/err")"
  CODE=$?
  ERR="$(cat "$ROOT/err")"
}

ok() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; [ -n "${2:-}" ] && echo "       $2"; FAILS=$((FAILS + 1)); }
expect_code() { # expect_code WANT DESC
  if [ "$CODE" = "$1" ]; then ok "$2"; else fail "$2" "code=$CODE want=$1 out=[$OUT] err=[$ERR]"; fi
}
expect() { # expect DESC test-args...
  local desc="$1"; shift
  if "$@"; then ok "$desc"; else fail "$desc"; fi
}
mode_of() { stat -f '%Lp' "$1"; }
nothing_installed() {
  [ ! -e "$PREFIX/libexec/wg-multi" ] && [ ! -e "$ETC/sudoers.d/wg-multi" ] && [ ! -e "$ETC/wireguard" ]
}
no_leftovers() { # only wg-multi in libexec, only wg-multi in sudoers.d
  [ "$(ls -A "$PREFIX/libexec")" = wg-multi ] && [ "$(ls -A "$ETC/sudoers.d")" = wg-multi ]
}

LIB=""; H=""
# --- fresh install ----------------------------------------------------------
fresh
LIB="$PREFIX/libexec/wg-multi"
H="$LIB/helper"
run "$ME" "$HELPER" "$TOOLS"
expect_code 0 "fresh install succeeds"
expect "helper copied unchanged" cmp -s "$HELPER" "$H"
for t in bash wg wg-quick wireguard-go; do
  expect "bin/$t copied unchanged" cmp -s "$TOOLS/$t" "$LIB/bin/$t"
  expect "bin/$t mode 755" [ "$(mode_of "$LIB/bin/$t")" = 755 ]
done
expect "only the four tools in bin/" [ "$(ls -A "$LIB/bin" | tr '\n' ' ')" = "bash wg wg-quick wireguard-go " ]
expect "helper mode 755" [ "$(mode_of "$H")" = 755 ]
# The app compares this copy with its own install.sh (modified-app check).
expect "installer copies itself unchanged" cmp -s "$INSTALL" "$LIB/install.sh"
expect "installer copy mode 644" [ "$(mode_of "$LIB/install.sh")" = 644 ]
expect "installer copy is a plain file" sh -c '[ -f "$1" ] && [ ! -L "$1" ]' _ "$LIB/install.sh"
expect "wg-multi dir mode 755" [ "$(mode_of "$LIB")" = 755 ]
expect "bin dir mode 755" [ "$(mode_of "$LIB/bin")" = 755 ]
expect "libexec mode 755" [ "$(mode_of "$PREFIX/libexec")" = 755 ]
expect "wireguard dir mode 700" [ "$(mode_of "$ETC/wireguard")" = 700 ]
expect "sudoers mode 440" [ "$(mode_of "$ETC/sudoers.d/wg-multi")" = 440 ]
WANT="$ME ALL=(root) NOPASSWD: $H list, $H status, $H version, $H show *, $H up *, $H down *, $H keyid, $H challenge, $H signed *"
expect "sudoers line exact" [ "$(cat "$ETC/sudoers.d/wg-multi")" = "$WANT" ]
expect "sudoers allows challenge" grep -qF "$H challenge," "$ETC/sudoers.d/wg-multi"
expect "sudoers allows keyid" grep -qF "$H keyid," "$ETC/sudoers.d/wg-multi"
expect "sudoers allows signed commands" grep -qF "$H signed *" "$ETC/sudoers.d/wg-multi"
for c in import export replace rename delete enroll unenroll; do
  expect "sudoers omits admin command $c" sh -c "[ -f \"\$3\" ] && ! grep -q \"\$1 \$2\" \"\$3\"" - "$H" "$c" "$ETC/sudoers.d/wg-multi"
done
expect "sudoers passes visudo -c -f" /usr/sbin/visudo -c -q -f "$ETC/sudoers.d/wg-multi"
expect "no temp files left" no_leftovers

# The installed helper must accept this layout (trust check, then list).
chain_ok=1
d="$ROOT"
while :; do
  set -- $(stat -f '%u %Lp' "$d")
  if { [ "$1" != 0 ] && [ "$1" != "$(id -u)" ]; } || [ $(( 8#$2 & 8#022 )) -ne 0 ]; then chain_ok=0; fi
  [ "$d" = / ] && break
  d="$(dirname "$d")"
done
if [ "$chain_ok" = 1 ]; then
  printf '[Interface]\nPrivateKey = x\n' > "$ETC/wireguard/a.conf"
  HOUT="$(env -u SUDO_USER WGM_TEST=1 WGM_BASE="$LIB" WGM_CONF_DIR="$ETC/wireguard" \
    WGM_RUN_DIR="$ROOT/run" WGM_TRUSTED_UID="$(id -u)" "$H" list 2>&1)"
  if [ "$?" = 0 ] && [ "$HOUT" = a ]; then ok "installed helper trusts the layout"; else fail "installed helper trusts the layout" "$HOUT"; fi
else
  echo "skip - installed helper trusts the layout (temp chain not trusted)"
fi

# --- reinstall: tree replaced, configurations kept --------------------------
printf 'keep me\n' > "$ETC/wireguard/b.conf"
chmod 600 "$ETC/wireguard/b.conf"
chmod 755 "$ETC/wireguard"
touch "$LIB/stale"
printf '#!/bin/sh\necho new\n' > "$TOOLS/wg"
run "$ME" "$HELPER" "$TOOLS"
expect_code 0 "reinstall succeeds"
expect "old tree replaced" [ ! -e "$LIB/stale" ]
expect "new tool installed" cmp -s "$TOOLS/wg" "$LIB/bin/wg"
expect "configuration kept" [ "$(cat "$ETC/wireguard/b.conf")" = "keep me" ]
expect "configuration mode kept" [ "$(mode_of "$ETC/wireguard/b.conf")" = 600 ]
expect "wireguard dir reset to 700" [ "$(mode_of "$ETC/wireguard")" = 700 ]
expect "no temp files left after reinstall" no_leftovers
expect "no app version without the fourth argument" [ ! -e "$LIB/app-version" ]

# --- app version stamp: the app tells a genuine update from a modified app ---
run "$ME" "$HELPER" "$TOOLS" 1.2.3
expect_code 0 "install with app version 1.2.3"
expect "app-version holds the version" [ "$(cat "$LIB/app-version")" = 1.2.3 ]
expect "app-version mode 644" [ "$(mode_of "$LIB/app-version")" = 644 ]
expect "app-version is a plain file" sh -c '[ -f "$1" ] && [ ! -L "$1" ]' _ "$LIB/app-version"
if [ "$chain_ok" = 1 ]; then
  HOUT="$(env -u SUDO_USER WGM_TEST=1 WGM_BASE="$LIB" WGM_CONF_DIR="$ETC/wireguard" \
    WGM_RUN_DIR="$ROOT/run" WGM_TRUSTED_UID="$(id -u)" "$H" list 2>&1)"
  if [ "$?" = 0 ]; then ok "installed helper trusts a stamped tree"; else fail "installed helper trusts a stamped tree" "$HOUT"; fi
fi
run "$ME" "$HELPER" "$TOOLS" 10.20.300
expect_code 0 "install with app version 10.20.300"
expect "app-version replaced" [ "$(cat "$LIB/app-version")" = 10.20.300 ]
run "$ME" "$HELPER" "$TOOLS"
expect_code 0 "install without app version"
expect "app-version dropped by an install without it" [ ! -e "$LIB/app-version" ]
expect "no temp files left after stamped installs" no_leftovers

# --- failures leave an existing install untouched ---------------------------
touch "$LIB/marker"
SUM_BEFORE="$(cat "$ETC/sudoers.d/wg-multi")"
untouched() { [ -e "$LIB/marker" ] && [ "$(cat "$ETC/sudoers.d/wg-multi")" = "$SUM_BEFORE" ] && no_leftovers; }

mv "$TOOLS/wireguard-go" "$ROOT/wireguard-go"
run "$ME" "$HELPER" "$TOOLS"
expect_code 1 "missing tool -> 1"
expect "missing tool: message says app incomplete" grep -q "app incomplète, retélécharge-la" "$ROOT/err"
expect "missing tool: install untouched" untouched

ln -s "$ROOT/wireguard-go" "$TOOLS/wireguard-go"
run "$ME" "$HELPER" "$TOOLS"
expect_code 3 "symlinked tool -> 3"
expect "symlinked tool: install untouched" untouched
rm "$TOOLS/wireguard-go"

mkdir "$TOOLS/wireguard-go"
run "$ME" "$HELPER" "$TOOLS"
expect_code 1 "tool is a directory -> 1"
expect "tool directory: install untouched" untouched
rmdir "$TOOLS/wireguard-go"
mv "$ROOT/wireguard-go" "$TOOLS/wireguard-go"

chmod g+w "$PREFIX/libexec"
run "$ME" "$HELPER" "$TOOLS"
expect_code 3 "group-writable libexec -> 3"
expect "group-writable libexec: install untouched" untouched
chmod g-w "$PREFIX/libexec"

OUT="$(env WGM_TEST=1 WGM_TRUSTED_UID=12345 WGM_PREFIX="$PREFIX" WGM_ETC="$ETC" \
  /bin/bash -p "$INSTALL" "$ME" "$HELPER" "$TOOLS" 2>"$ROOT/err")"; CODE=$?; ERR="$(cat "$ROOT/err")"
expect_code 3 "parents owned by another user -> 3"
expect "foreign owner: install untouched" untouched

ln "$TOOLS/wg" "$ROOT/wg-hardlink"
run "$ME" "$HELPER" "$TOOLS"
expect_code 3 "hard-linked tool -> 3"
expect "hard-linked tool: install untouched" untouched
rm "$ROOT/wg-hardlink"

ln "$HELPER" "$ROOT/helper-hardlink"
run "$ME" "$HELPER" "$TOOLS"
expect_code 3 "hard-linked helper -> 3"
expect "hard-linked helper: install untouched" untouched
rm "$ROOT/helper-hardlink"

ln -s "$HELPER" "$ROOT/helper-link"
run "$ME" "$ROOT/helper-link" "$TOOLS"
expect_code 3 "symlinked helper -> 3"
expect "symlinked helper: install untouched" untouched

run "$ME" "$ROOT/nope" "$TOOLS"
expect_code 1 "missing helper -> 1"

ln -s "$TOOLS" "$ROOT/tools-link"
run "$ME" "$HELPER" "$ROOT/tools-link"
expect_code 3 "symlinked tools dir -> 3"
expect "symlinked tools dir: install untouched" untouched

# --- invalid user: never reaches sudoers ------------------------------------
NL='
'
for u in root "a b" "x,ALL" "x${NL}ALL ALL=(ALL) ALL" "" "-x" "Val" "x:y" "a#b" \
  "abcdefghijklmnopqrstuvwxyz0123456"; do
  run "$u" "$HELPER" "$TOOLS"
  expect_code 2 "user [$u] -> 2"
done
expect "invalid users: install untouched" untouched

# --- usage -------------------------------------------------------------------
run "$ME" "$HELPER"
expect_code 2 "two arguments -> 2"
for v in extra 1.2 1.2.3.4 v1.2.3 "1.2.3 " "1.2.3;x" ../1.2.3 01.2.3 ""; do
  run "$ME" "$HELPER" "$TOOLS" "$v"
  expect_code 2 "invalid app version [$v] -> 2"
done
run "$ME" "$HELPER" "$TOOLS" 1.2.3 extra
expect_code 2 "five arguments -> 2"
expect "bad usage: install untouched" untouched

# --- symlinked or invalid wireguard dir --------------------------------------
fresh
mkdir -p "$ROOT/elsewhere"
ln -s "$ROOT/elsewhere" "$ETC/wireguard"
run "$ME" "$HELPER" "$TOOLS"
expect_code 3 "symlinked wireguard dir -> 3"
expect "symlinked wireguard dir: tree not installed" [ ! -e "$PREFIX/libexec/wg-multi" ]
expect "symlinked wireguard dir: no sudoers" [ ! -e "$ETC/sudoers.d/wg-multi" ]
expect "symlinked wireguard dir: target untouched" [ "$(mode_of "$ROOT/elsewhere")" = 755 ]

fresh
touch "$ETC/wireguard"
run "$ME" "$HELPER" "$TOOLS"
expect_code 1 "wireguard is a file -> 1"
expect "wireguard file: tree not installed" [ ! -e "$PREFIX/libexec/wg-multi" ]

# Symlinked install dir is replaced, never followed.
fresh
mkdir -p "$PREFIX/libexec" "$ROOT/victim"
ln -s "$ROOT/victim" "$PREFIX/libexec/wg-multi"
run "$ME" "$HELPER" "$TOOLS"
expect_code 0 "symlinked install dir: install succeeds"
expect "symlinked install dir replaced by a real dir" [ ! -L "$PREFIX/libexec/wg-multi" ] && [ -d "$PREFIX/libexec/wg-multi" ]
expect "symlink target untouched" [ -z "$(ls -A "$ROOT/victim")" ]

# A helper path sudoers cannot express safely is refused.
PREFIX="$ROOT/with space"; mkdir -p "$PREFIX"; ETC="$(mktemp -d "$ROOT/etc.XXXXXX")"
run "$ME" "$HELPER" "$TOOLS"
expect_code 1 "prefix with space -> 1"
expect "prefix with space: nothing installed" nothing_installed

# --- untrusted parents: refused before anything is written -----------------
fresh
chmod o+w "$PREFIX"
run "$ME" "$HELPER" "$TOOLS"
expect_code 3 "other-writable prefix (no libexec yet) -> 3"
expect "other-writable prefix: libexec not created" [ ! -e "$PREFIX/libexec" ]
expect "other-writable prefix: nothing installed" nothing_installed
chmod o-w "$PREFIX"

fresh
mkdir "$ETC/sudoers.d"
chmod 757 "$ETC/sudoers.d"
run "$ME" "$HELPER" "$TOOLS"
expect_code 3 "other-writable sudoers.d -> 3"
expect "other-writable sudoers.d: nothing installed" nothing_installed
expect "other-writable sudoers.d: libexec not created" [ ! -e "$PREFIX/libexec" ]

fresh
chmod g+w "$ETC"
run "$ME" "$HELPER" "$TOOLS"
expect_code 3 "group-writable etc -> 3"
expect "group-writable etc: nothing installed" nothing_installed
expect "group-writable etc: libexec not created" [ ! -e "$PREFIX/libexec" ]

# macOS short names may contain a dot.
fresh
run jean.dupont "$HELPER" "$TOOLS"
expect_code 0 "user [jean.dupont] accepted"
expect "user with dot: sudoers passes visudo" /usr/sbin/visudo -c -q -f "$ETC/sudoers.d/wg-multi"
expect "user with dot: sudoers names the user" [ "$(cut -d' ' -f1 "$ETC/sudoers.d/wg-multi")" = jean.dupont ]

# --- overrides ignored outside test mode ------------------------------------
fresh
OUT="$(env -u WGM_TEST WGM_PREFIX="$PREFIX" WGM_ETC="$ETC" /bin/bash -p "$INSTALL" "$ME" "$HELPER" "$TOOLS" 2>&1)"; CODE=$?
expect_code 1 "non-root without WGM_TEST -> 1"
expect "non-root without WGM_TEST: nothing installed" nothing_installed

echo
if [ "$FAILS" -ne 0 ]; then echo "$FAILS FAILED"; exit 1; fi
echo "ALL OK"

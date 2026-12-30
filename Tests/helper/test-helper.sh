#!/bin/bash
# Self-contained tests for Resources/helper.
# Builds a fake install (helper copy + logging wg/wg-quick) in a temp dir
# and runs the helper in test mode as the current user.
set -u

HERE="$(cd -P "$(dirname "$0")" && pwd -P)"
SRC_HELPER="$HERE/../../Resources/helper"
FAILS=0
[ -f "$SRC_HELPER" ] || { echo "FAIL - helper not found: $SRC_HELPER"; exit 1; }

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wgm-test.XXXXXX")" || exit 1
ROOT="$(cd -P "$ROOT" && pwd -P)"
trap 'chmod -R u+w "$ROOT" 2>/dev/null; rm -rf "$ROOT"' EXIT

BASE="$ROOT/base"
CONF="$ROOT/conf"
RUN="$ROOT/run"
# Touch ID state: derived from the conf dir, no override.
STATE="$CONF/.touchid-state"
LOG="$ROOT/calls.log"
FIX="$ROOT/fixtures"
mkdir -p "$BASE/bin" "$CONF" "$RUN" "$FIX"
chmod 755 "$BASE" "$BASE/bin" "$RUN"
chmod 700 "$CONF"
: > "$LOG"

cp "$SRC_HELPER" "$BASE/helper"
chmod 755 "$BASE/helper"

# The fake wg-quick also keeps what it was given: the file's content, the
# mode of its directory and the working directory.
WGQ="$ROOT/wgq"
cat > "$BASE/bin/wg-quick" <<EOF
#!/bin/sh
echo "wg-quick \$*" >> "$LOG"
/bin/cat "\$2" > "$WGQ.conf"
/usr/bin/stat -f '%Lp' "\$(/usr/bin/dirname "\$2")" > "$WGQ.mode"
pwd > "$WGQ.pwd"
# Probe (only when asked): shaped like the real wg-quick, set -e and a
# "[#] step" trace on stderr before each step, then an EXIT trap that traces
# too. A failed write (EPIPE once the app is gone) would stop it there.
if [ -f "$ROOT/probe" ]; then
  set -e
  trap 'echo "[#] cleanup" >&2; echo cleaned > "$WGQ.trap"' EXIT
  /bin/cat > "$WGQ.stdin"
  for i in 1 2 3; do
    echo "[#] step \$i" >&2
    echo "out \$i"
    echo "\$i" >> "$WGQ.steps"
    /bin/sleep 0.1
  done
fi
EOF
cat > "$BASE/bin/wg" <<EOF
#!/bin/sh
echo "wg \$*" >> "$LOG"
if [ "\$1" = show ] && [ "\$3" = transfer ] && [ -f "$FIX/\$2.transfer" ]; then
  /bin/cat "$FIX/\$2.transfer"
  exit 0
fi
exit 1
EOF
chmod 755 "$BASE/bin/wg-quick" "$BASE/bin/wg"

# The trust check walks every parent up to /; make sure our temp chain passes.
d="$ROOT"
while :; do
  set -- $(stat -f '%u %Lp' "$d")
  if [ "$1" != 0 ] && [ "$1" != "$(id -u)" ]; then echo "temp chain not trusted: $d"; exit 1; fi
  if [ $(( 8#$2 & 8#022 )) -ne 0 ]; then echo "temp chain writable: $d"; exit 1; fi
  [ "$d" = / ] && break
  d="$(dirname "$d")"
done

OUT=""; ERR=""; CODE=0
run() {
  OUT="$(env -u SUDO_USER WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" \
    WGM_RUN_DIR="$RUN" WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" "$@" 2>"$ROOT/err")"
  CODE=$?
  ERR="$(cat "$ROOT/err")"
}
run_stdin() { # run_stdin FILE args...
  local input="$1"; shift
  run "$@" < "$input"
}
# Lowercase hex SHA-256 of a file, as the app passes it to import and replace.
sha_of() { local s; s="$(shasum -a 256 < "$1")"; printf '%s' "${s%% *}"; }
run_conf() { # run_conf FILE import|replace NAME: the app's call, with the file's digest
  run_stdin "$1" "$2" "$3" "$(sha_of "$1")"
}

ok() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; [ -n "${2:-}" ] && echo "       $2"; FAILS=$((FAILS + 1)); }
expect_code() { # expect_code WANT DESC
  if [ "$CODE" = "$1" ]; then ok "$2"; else fail "$2" "code=$CODE want=$1 out=[$OUT] err=[$ERR]"; fi
}
expect_out() { # expect_out WANT DESC
  if [ "$CODE" = 0 ] && [ "$OUT" = "$1" ]; then ok "$2"; else fail "$2" "code=$CODE out=[$OUT] want=[$1] err=[$ERR]"; fi
}
expect_no_wgquick() {
  if grep -q '^wg-quick' "$LOG"; then fail "$1" "$(cat "$LOG")"; else ok "$1"; fi
}

GOOD_CONF='[Interface]
PrivateKey = cHJpdmF0ZQ==
# PrivateKey = b2xka2V5
Address = 10.0.0.2/32
DNS = 10.0.0.1

[Peer]
PublicKey = cHVibGlj
  presharedkey=c2VjcmV0 # psk
AllowedIPs = 0.0.0.0/0
Endpoint = vpn.example.com:51820'

write_conf() { printf '%s\n' "$2" > "$CONF/$1.conf"; chmod 600 "$CONF/$1.conf"; }

# --- list -------------------------------------------------------------------
for n in b a C Z_1; do write_conf "$n" "$GOOD_CONF"; done
write_conf "bad name" "$GOOD_CONF"
: > "$CONF/notes.txt"
run list
expect_out "$(printf 'C\nZ_1\na\nb')" "list prints valid names sorted"

# --- show -------------------------------------------------------------------
run show a
if [ "$CODE" = 0 ] && ! printf '%s' "$OUT" | grep -qi 'privatekey\|presharedkey\|cHJpdmF0ZQ\|c2VjcmV0\|b2xka2V5' \
  && printf '%s' "$OUT" | grep -q 'PublicKey = cHVibGlj' && printf '%s' "$OUT" | grep -q 'Address = 10.0.0.2/32'; then
  ok "show masks private and preshared keys"
else
  fail "show masks private and preshared keys" "code=$CODE out=[$OUT]"
fi
run show missing
expect_code 1 "show of unknown tunnel fails"
write_conf sp "$(printf '[Interface]\nPrivate Key = U0VDUkVU\nAddress = 10.0.0.3/32\n')"
run show sp; expect_code 1 "show refuses a conf failing the whitelist"
if printf '%s' "$OUT" | grep -q 'U0VDUkVU'; then fail "show never leaks a spaced private key"; else ok "show never leaks a spaced private key"; fi
rm -f "$CONF/sp.conf"

# --- usage / names ----------------------------------------------------------
for name in '../x' 'a b' 'abcdefghijklmnop' '' 'a/b' 'é' '.' '..' '.hidden'; do
  run show "$name"; expect_code 2 "show rejects name [$name]"
  run up "$name"; expect_code 2 "up rejects name [$name]"
done
run show a extra;  expect_code 2 "show rejects extra args"
run up a extra;    expect_code 2 "up rejects extra args"
run down a extra;  expect_code 2 "down rejects extra args"
run import a 0000000000000000000000000000000000000000000000000000000000000000 extra
expect_code 2 "import rejects extra args"
run list extra;    expect_code 2 "list rejects extra args"
run status extra;  expect_code 2 "status rejects extra args"
run version extra; expect_code 2 "version rejects extra args"
run show;          expect_code 2 "show requires a name"
run;               expect_code 2 "no subcommand"
run frobnicate;    expect_code 2 "unknown subcommand"
expect_no_wgquick "no wg-quick call on usage errors"

# --- up / down --------------------------------------------------------------
: > "$LOG"
run up a
# wg-quick gets a canonical copy named NAME.conf (it derives the interface
# name from the file name) in a root-only directory, removed afterwards.
COPY_RE="^wg-quick %s $CONF/\\.updown\\.[A-Za-z0-9]+/a\\.conf\$"
CANON_GOOD='[Interface]
PrivateKey = cHJpdmF0ZQ==
Address = 10.0.0.2/32
DNS = 10.0.0.1
[Peer]
PublicKey = cHVibGlj
PresharedKey = c2VjcmV0
AllowedIPs = 0.0.0.0/0
Endpoint = vpn.example.com:51820'
for verb in up down; do
  : > "$LOG"; rm -f "$WGQ".*
  run "$verb" a
  if [ "$CODE" = 0 ] && grep -Eq "$(printf "$COPY_RE" "$verb")" "$LOG"; then ok "$verb calls wg-quick on a copy named a.conf"
  else fail "$verb calls wg-quick on a copy named a.conf" "code=$CODE err=[$ERR] log=[$(cat "$LOG")]"; fi
  if [ "$(cat "$WGQ.conf" 2>/dev/null)" = "$CANON_GOOD" ]; then ok "  $verb copy is canonical, without comments"
  else fail "  $verb copy is canonical, without comments" "got=[$(cat "$WGQ.conf" 2>/dev/null)]"; fi
  if [ "$(cat "$WGQ.mode" 2>/dev/null)" = 700 ]; then ok "  $verb copy directory is mode 700"
  else fail "  $verb copy directory is mode 700" "mode=[$(cat "$WGQ.mode" 2>/dev/null)]"; fi
  if [ "$(cat "$WGQ.pwd" 2>/dev/null)" = / ]; then ok "  $verb runs wg-quick from /"
  else fail "  $verb runs wg-quick from /" "pwd=[$(cat "$WGQ.pwd" 2>/dev/null)]"; fi
  if ls -d "$CONF"/.updown.* >/dev/null 2>&1; then fail "  $verb removes the copy"; else ok "  $verb removes the copy"; fi
done
# A dead app must not stop wg-quick mid-up or mid-down: the helper's stdout
# and stderr are a pipe whose reader is gone (the app's), SIGPIPE at its
# default as Foundation's Process leaves it. wg-quick must run every step and
# its EXIT trap, never read the helper's stdin, and leave no copy behind.
printf 'from-the-app\n' > "$ROOT/stdin.txt"
for verb in up down; do
  touch "$ROOT/probe"; rm -f "$WGQ".* "$ROOT/rc"
  # ":" exits at once: by the time the helper runs, nobody reads the pipe.
  { /bin/sleep 0.3
    env -u SUDO_USER WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
      WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" "$verb" a < "$ROOT/stdin.txt" 2>&1
    echo "$?" > "$ROOT/rc"
  } | :
  rm -f "$ROOT/probe"
  if [ "$(cat "$WGQ.steps" 2>/dev/null | tr '\n' ' ')" = "1 2 3 " ]; then ok "  $verb: wg-quick runs every step with closed pipes"
  else fail "  $verb: wg-quick runs every step with closed pipes" "steps=[$(cat "$WGQ.steps" 2>/dev/null)]"; fi
  if [ "$(cat "$WGQ.trap" 2>/dev/null)" = cleaned ]; then ok "  $verb: and its EXIT trap"
  else fail "  $verb: and its EXIT trap"; fi
  if [ "$(cat "$ROOT/rc" 2>/dev/null)" = 0 ]; then ok "  $verb: the helper still succeeds"
  else fail "  $verb: the helper still succeeds" "rc=[$(cat "$ROOT/rc" 2>/dev/null)]"; fi
  if ls -d "$CONF"/.updown.* >/dev/null 2>&1; then fail "  $verb: copy and log removed with closed pipes"
  else ok "  $verb: copy and log removed with closed pipes"; fi
  if [ -f "$WGQ.stdin" ] && [ ! -s "$WGQ.stdin" ]; then ok "  $verb: wg-quick reads /dev/null"
  else fail "  $verb: wg-quick reads /dev/null" "stdin=[$(cat "$WGQ.stdin" 2>/dev/null)]"; fi
done
# Its output still reaches the app when the app is there.
touch "$ROOT/probe"; rm -f "$WGQ".*
run up a
rm -f "$ROOT/probe"
if [ "$CODE" = 0 ] && printf '%s\n' "$ERR" | grep -q '^\[#\] step 3$' && printf '%s\n' "$ERR" | grep -q '^out 3$'; then
  ok "  wg-quick's output is relayed on stderr"
else fail "  wg-quick's output is relayed on stderr" "code=$CODE err=[$ERR] out=[$OUT]"; fi
if cmp -s "$CONF/a.conf" <(printf '%s\n' "$GOOD_CONF"); then ok "  the original conf is untouched"
else fail "  the original conf is untouched"; fi
: > "$LOG"
run up missing; expect_code 1 "up of unknown tunnel fails"
ln -s "$CONF/a.conf" "$CONF/lnk.conf"
: > "$LOG"
run show lnk; expect_code 3 "show refuses a symlinked conf"
run up lnk; expect_code 3 "up refuses a symlinked conf"
expect_no_wgquick "  no wg-quick for a symlinked conf"
run list
if printf '%s\n' "$OUT" | grep -qx lnk; then fail "list skips symlinked confs" "out=[$OUT]"; else ok "list skips symlinked confs"; fi
rm -f "$CONF/lnk.conf"

# --- whitelist on up / down -------------------------------------------------
i=0
for bad in 'PostUp = touch /tmp/x' 'postup=touch /tmp/x' '  POSTUP   =   x' 'SaveConfig = true' 'PreDown = x'; do
  i=$((i + 1))
  write_conf "h$i" "$(printf '[Interface]\nPrivateKey = k\n%s\n' "$bad")"
  : > "$LOG"
  run up "h$i"; expect_code 1 "up refuses [$bad]"
  expect_no_wgquick "  no wg-quick for [$bad]"
  run down "h$i"; expect_code 1 "down refuses [$bad]"
done
# Sections and keys are matched without case (ASCII), spelled canonically.
write_conf mc "$(printf '[INTERFACE]\nprivatekey=k\n ADDRESS =10.0.0.9/32\nmtu = 1380\n[pEeR]\nPUBLICKEY = p\nallowedips = 10.0.0.0/8\n')"
run show mc
if [ "$CODE" = 0 ] && [ "$OUT" = "$(printf '[Interface]\nAddress = 10.0.0.9/32\nMTU = 1380\n[Peer]\nPublicKey = p\nAllowedIPs = 10.0.0.0/8')" ]; then
  ok "show accepts any case in sections and keys, canonical spelling"
else fail "show accepts any case in sections and keys, canonical spelling" "code=$CODE out=[$OUT] err=[$ERR]"; fi
write_conf mu "$(printf '[Interface]\nPrivateKey = k\npOsTuP = x\n')"
run up mu; expect_code 1 "up refuses [pOsTuP = x]"
rm -f "$CONF/mc.conf" "$CONF/mu.conf"
write_conf hp "$(printf '[interface ]\nPrivateKey = k\n')"
run up hp; expect_code 1 "up refuses padded section header"
write_conf hs "$(printf '[Interface]\nPrivateKey = k\n[Foo]\nBar = 1\n')"
run up hs; expect_code 1 "up refuses unknown section"
write_conf hk "$(printf '[Peer]\nAddress = 10.0.0.1/32\n')"
run up hk; expect_code 1 "up refuses Interface key in Peer section"
write_conf ho "$(printf 'PrivateKey = k\n[Interface]\n')"
run up ho; expect_code 1 "up refuses key outside section"
write_conf hm "$(printf '[Interface]\nPrivateKey\n')"
run up hm; expect_code 1 "up refuses line without ="
write_conf hc "$(printf '[INTERFACE]\n  privatekey = k # PostUp = x\nmtu=1420\n[peer]\nPUBLICKEY = p\n')"
: > "$LOG"
run up hc; expect_code 0 "up accepts mixed case keys, sections and comments"
if [ "$(cat "$WGQ.conf" 2>/dev/null)" = "$(printf '[Interface]\nPrivateKey = k\nMTU = 1420\n[Peer]\nPublicKey = p')" ]; then
  ok "  lowercase keys and sections are canonicalised"
else fail "  lowercase keys and sections are canonicalised" "got=[$(cat "$WGQ.conf" 2>/dev/null)]"; fi
run show hc
expect_out "$(printf '[Interface]\nMTU = 1420\n[Peer]\nPublicKey = p')" "show prints the canonical form"
run up h1
if printf '%s' "$ERR" | grep -q 'PostUp' && printf '%s' "$ERR" | grep -q 'ligne 3'; then ok "refusal names key and line"
else fail "refusal names key and line" "err=[$ERR]"; fi

# --- control bytes, line endings, glob characters ---------------------------
# bash 3.2 (the helper) truncates a line at a NUL byte, bash 5 (wg-quick)
# drops the NUL and keeps the rest: "\0PostUp = x" was empty for the
# whitelist and a hook for wg-quick. Every reader refuses control bytes.
write_raw() { printf "$2" > "$CONF/$1.conf"; chmod 600 "$CONF/$1.conf"; }
expect_ctrl_refused() { # expect_ctrl_refused NAME DESC
  : > "$LOG"
  run up "$1"; expect_code 1 "up refuses $2"
  if printf '%s' "$ERR" | grep -q 'caractère de contrôle'; then ok "  $2: refusal is explained"
  else fail "  $2: refusal is explained" "err=[$ERR]"; fi
  run down "$1"; expect_code 1 "  down refuses $2"
  expect_no_wgquick "  no wg-quick for $2"
  run show "$1"; expect_code 1 "  show refuses $2"
  [ -z "$OUT" ] && ok "  show prints nothing for $2" || fail "  show prints nothing for $2" "out=[$OUT]"
  run export "$1"; expect_code 1 "  export refuses $2"
  [ -z "$OUT" ] && ok "  export prints nothing for $2" || fail "  export prints nothing for $2" "out=[$OUT]"
  cp "$CONF/$1.conf" "$ROOT/ctrl.in"
  run_conf "$ROOT/ctrl.in" import "$1-i"; expect_code 1 "  import refuses $2"
  [ -e "$CONF/$1-i.conf" ] && fail "  refused import leaves no file ($2)" || ok "  refused import leaves no file ($2)"
  run_conf "$ROOT/ctrl.in" replace a; expect_code 1 "  replace refuses $2"
}
write_raw nul0 '[Interface]\nPrivateKey = k\n\000PostUp = touch /tmp/x\n'
expect_ctrl_refused nul0 "a NUL at line start"
write_raw nul1 '[Interface]\nPrivateKey = k\000PostUp = touch /tmp/x\n'
expect_ctrl_refused nul1 "a NUL mid-line"
write_raw nul2 '[Interface]\nPrivateKey = k\n# x\000\nPostUp = touch /tmp/x\n'
expect_ctrl_refused nul2 "a NUL in a comment"
write_raw nul3 '[Interface]\nPrivateKey = k\000'
expect_ctrl_refused nul3 "a NUL as the last byte, without a newline"
write_raw nul4 '\000\000\000\000'
expect_ctrl_refused nul4 "a file of NULs only"
write_raw nul5 '[Interface]\nPrivateKey = k\n# \377\376\000\nPostUp = touch /tmp/x\n'
expect_ctrl_refused nul5 "a NUL after invalid UTF-8"
i=0
for b in '\001' '\010' '\013' '\014' '\016' '\033' '\037' '\177'; do
  i=$((i + 1))
  write_raw "ct$i" "[Interface]\nPrivateKey = k\nAddress = 10.0.0.1/32$b\n"
  : > "$LOG"
  run up "ct$i"; expect_code 1 "up refuses control byte $b"
  expect_no_wgquick "  no wg-quick for control byte $b"
  run export "ct$i"; expect_code 1 "  export refuses control byte $b"
done
# A UTF-8 byte order mark: refused with its own message (the app refuses it
# the same way), for every reader of the whitelist.
write_raw bom '\357\273\277[Interface]\nPrivateKey = k\n'
cp "$CONF/bom.conf" "$ROOT/bom.in"
: > "$LOG"
for args in "up bom" "down bom" "show bom"; do
  run $args; expect_code 1 "$args refuses a byte order mark"
  if printf '%s' "$ERR" | grep -q 'marque d.ordre des octets (BOM) en début de fichier'; then ok "  $args: BOM refusal is explained"
  else fail "  $args: BOM refusal is explained" "err=[$ERR]"; fi
done
expect_no_wgquick "  no wg-quick for a BOM"
run_conf "$ROOT/bom.in" import bom-i; expect_code 1 "import refuses a byte order mark"
[ -e "$CONF/bom-i.conf" ] && fail "  refused BOM import leaves no file" || ok "  refused BOM import leaves no file"
# Address, DNS and AllowedIPs words go to ifconfig, route and networksetup:
# one starting with "-" would be an option there.
i=0
for v in 'Address = -alias' 'Address = 10.0.0.2/32, -6' 'Address = 10.0.0.2/32 -x' \
  'DNS = 1.1.1.1,-x' 'DNS = 1.1.1.1\t-x' 'AllowedIPs = -x' 'AllowedIPs = 0.0.0.0/0, -x'; do
  i=$((i + 1))
  case "$v" in AllowedIPs*) write_raw "dash$i" "[Interface]\nPrivateKey = k\n[Peer]\n$v\n"; want=4 ;;
    *) write_raw "dash$i" "[Interface]\nPrivateKey = k\n$v\n"; want=3 ;; esac
  : > "$LOG"
  run up "dash$i"; expect_code 1 "up refuses [$v]"
  if printf '%s' "$ERR" | grep -q "valeur commençant par « - » interdite ligne $want"; then ok "  [$v]: refusal names the line"
  else fail "  [$v]: refusal names the line" "err=[$ERR]"; fi
  expect_no_wgquick "  no wg-quick for [$v]"
done
write_raw dashok '[Interface]\nPrivateKey = -k\nAddress = fd00::1-2/128\n[Peer]\nPublicKey = -p\nEndpoint = vpn-1.example.com:51820\n'
run up dashok; expect_code 0 "up accepts a dash inside a word and in other keys"
# down of a tunnel whose configuration no longer passes (changed by hand
# while it was up): a first line says why down is refused, the next names
# the bad line.
write_raw dn1 '[Interface]\nPrivateKey = k\nPostUp = touch /tmp/x\n'
write_raw dn2 '[Interface]\nPrivateKey = k\n# x\000\n'
: > "$LOG"
for t in "dn1:clé interdite « PostUp » ligne 3" "dn2:caractère de contrôle interdit ligne 3"; do
  run down "${t%%:*}"; expect_code 1 "down refuses ${t%%:*}"
  first="$(printf '%s\n' "$ERR" | head -1)"
  if [ "$first" = "wg-multi : désactivation de « ${t%%:*} » refusée : sa configuration a changé et ne passe plus la vérification" ] \
    && printf '%s\n' "$ERR" | sed -n 2p | grep -qF "${t#*:}"; then ok "  down of ${t%%:*} explains and names the line"
  else fail "  down of ${t%%:*} explains and names the line" "err=[$ERR]"; fi
done
run up dn1
if [ "$(printf '%s\n' "$ERR" | wc -l | tr -d ' ')" = 1 ]; then ok "  up keeps a one-line refusal"; else fail "  up keeps a one-line refusal" "err=[$ERR]"; fi
expect_no_wgquick "  no wg-quick for a refused down"
write_raw crlf '[Interface]\r\nPrivateKey = k\r\nAddress = 10.0.0.1/32 \r\n\r\n[Peer]\r\nPublicKey = p\r\n'
: > "$LOG"
run up crlf; expect_code 0 "up accepts CRLF line endings"
if [ "$(cat "$WGQ.conf" 2>/dev/null)" = "$(printf '[Interface]\nPrivateKey = k\nAddress = 10.0.0.1/32\n[Peer]\nPublicKey = p')" ]; then
  ok "  the copy has no CR"; else fail "  the copy has no CR" "got=[$(od -c "$WGQ.conf" 2>/dev/null)]"; fi
run export crlf
if [ "$CODE" = 0 ] && [ "$OUT" = "$(cat "$CONF/crlf.conf")" ]; then ok "  export prints a CRLF conf as it is"
else fail "  export prints a CRLF conf as it is" "code=$CODE err=[$ERR]"; fi
write_raw cr '[Interface]\nPrivateKey = k\rPostUp = touch /tmp/x\n'
run up cr; expect_code 1 "up refuses a CR inside a line"
write_raw tab '[Interface]\n\tPrivateKey\t=\tk\t\n'
run up tab; expect_code 0 "up accepts tabs"
write_raw utf8 '# caf\303\251 \342\200\250 \342\234\223\n[Interface]\nPrivateKey = k # cl\303\251 \343\201\202\n'
run up utf8; expect_code 0 "up accepts UTF-8 in comments"
run export utf8
if [ "$CODE" = 0 ] && [ "$OUT" = "$(cat "$CONF/utf8.conf")" ]; then ok "  export prints UTF-8 comments"
else fail "  export prints UTF-8 comments" "code=$CODE err=[$ERR]"; fi
# wg-quick word-splits Address and DNS unquoted: a glob would be expanded.
i=0
# wg-quick also runs with extglob on: +(…), @(…) and !(…) need no * ? [.
for bad in 'Address = 10.0.0.*/32' 'DNS = 10.0.0.?' 'Address = [0-9]' 'MTU = *' \
  'Address = +(etc|usr)' 'DNS = @(tmp|var)' 'Address = !(x)' 'Table = )'; do
  i=$((i + 1))
  write_conf "gl$i" "$(printf '[Interface]\nPrivateKey = k\n%s\n' "$bad")"
  : > "$LOG"
  run up "gl$i"; expect_code 1 "up refuses [$bad]"
  expect_no_wgquick "  no wg-quick for [$bad]"
  if printf '%s' "$ERR" | grep -q 'ligne 3'; then ok "  [$bad]: refusal names the line"
  else fail "  [$bad]: refusal names the line" "err=[$ERR]"; fi
done
write_conf gl9 "$(printf '[Interface]\nPrivateKey = k\n[Peer]\nPublicKey = p\nAllowedIPs = 10.*\n')"
run up gl9; expect_code 1 "up refuses a glob in a Peer value"
write_conf gl10 "$(printf '[Interface]\nPrivateKey = k\n[Peer]\nPublicKey = p\nEndpoint = h*:1\n')"
run up gl10; expect_code 1 "up refuses * in Endpoint"
write_conf gl11 "$(printf '[Interface]\nPrivateKey = k\n[Peer]\nPublicKey = p\nEndpoint = @(a|b):1\n')"
run up gl11; expect_code 1 "up refuses an extglob in Endpoint"
if printf '%s' "$ERR" | grep -qF '(* ? [ ( ))'; then ok "  the refusal names the parentheses"
else fail "  the refusal names the parentheses" "err=[$ERR]"; fi
# Endpoint is never word-split by wg-quick, and IPv6 endpoints need brackets.
write_conf v6 "$(printf '[Interface]\nPrivateKey = k\n[Peer]\nPublicKey = p\nEndpoint = [2001:db8::1]:51820\n')"
run up v6; expect_code 0 "up accepts an IPv6 endpoint in brackets"
if grep -qx 'Endpoint = \[2001:db8::1\]:51820' "$WGQ.conf"; then ok "  the IPv6 endpoint reaches wg-quick"
else fail "  the IPv6 endpoint reaches wg-quick" "got=[$(cat "$WGQ.conf")]"; fi
printf '[Interface]\nPrivateKey = k\nAddress = 10.0.0.*\n' > "$ROOT/glob.in"
run_conf "$ROOT/glob.in" import globtun; expect_code 1 "import refuses a glob in a value"
rm -f "$CONF"/nul?.conf "$CONF"/ct?.conf "$CONF"/gl*.conf "$CONF"/{crlf,cr,tab,utf8,v6}.conf

# --- import -----------------------------------------------------------------
printf '%s\n' "$GOOD_CONF" > "$ROOT/good.in"
printf '[Interface]\nPrivateKey = k\n  postup = touch /tmp/x\n' > "$ROOT/bad.in"
run_conf "$ROOT/good.in" import newtun
if [ "$CODE" = 0 ] && cmp -s "$ROOT/good.in" "$CONF/newtun.conf" \
  && [ "$(stat -f '%Lp' "$CONF/newtun.conf")" = 600 ]; then ok "import writes conf with mode 600"
else fail "import writes conf with mode 600" "code=$CODE err=[$ERR]"; fi
run_conf "$ROOT/good.in" import newtun; expect_code 1 "import refuses existing file"
run_conf "$ROOT/bad.in" import badtun; expect_code 1 "import refuses postup"
if [ -e "$CONF/badtun.conf" ]; then fail "refused import leaves no file"; else ok "refused import leaves no file"; fi
OUT="$(env SUDO_USER=x WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
  WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" import sudotun "$(sha_of "$ROOT/good.in")" < "$ROOT/good.in" 2>/dev/null)"; CODE=$?
expect_code 1 "import refuses when SUDO_USER is set"
if [ -e "$CONF/sudotun.conf" ]; then fail "sudo import leaves no file"; else ok "sudo import leaves no file"; fi
run_conf "$ROOT/good.in" import '../x'; expect_code 2 "import rejects invalid name"
run_conf "$ROOT/good.in" import '.hidden'; expect_code 2 "import rejects name starting with a dot"
{ printf '[Interface]\n'; head -c 70000 /dev/zero | tr '\0' '#'; printf '\n'; } > "$ROOT/big.in"
run_conf "$ROOT/big.in" import bigtun; expect_code 1 "import refuses input over 64 KiB"
if [ -e "$CONF/bigtun.conf" ]; then fail "oversized import leaves no file"; else ok "oversized import leaves no file"; fi
if ls "$CONF"/.import* >/dev/null 2>&1; then fail "no temp files left in conf dir"; else ok "no temp files left in conf dir"; fi
# The digest of the validated content binds what root reads: a file swapped
# after validation is refused before anything is written.
printf '%s\n' "$GOOD_CONF" 'MTU = 1380' > "$ROOT/other.in"
GOOD_SHA="$(sha_of "$ROOT/good.in")"
run_stdin "$ROOT/good.in" import hashok "$GOOD_SHA"
if [ "$CODE" = 0 ] && cmp -s "$ROOT/good.in" "$CONF/hashok.conf"; then ok "import accepts the matching digest"
else fail "import accepts the matching digest" "code=$CODE err=[$ERR]"; fi
run_stdin "$ROOT/other.in" import hashbad "$GOOD_SHA"; expect_code 1 "import refuses a digest mismatch"
if printf '%s' "$ERR" | grep -q 'configuration différente de celle validée'; then ok "  mismatch is explained"
else fail "  mismatch is explained" "err=[$ERR]"; fi
if [ -e "$CONF/hashbad.conf" ]; then fail "  mismatched import leaves no file"; else ok "  mismatched import leaves no file"; fi
UPPER="$(printf '%s' "$GOOD_SHA" | tr '[:lower:]' '[:upper:]')"
for h in "" x "${GOOD_SHA%?}" "${GOOD_SHA}0" "$UPPER" "${GOOD_SHA%?}g" " $GOOD_SHA" "../$GOOD_SHA"; do
  run_stdin "$ROOT/good.in" import hashmal "$h"; expect_code 2 "import rejects malformed digest [$h]"
done
if printf '%s' "$ERR" | grep -q 'empreinte sha256 invalide'; then ok "  malformed digest is explained"
else fail "  malformed digest is explained" "err=[$ERR]"; fi
if [ -e "$CONF/hashmal.conf" ]; then fail "  malformed digest leaves no file"; else ok "  malformed digest leaves no file"; fi
run_stdin "$ROOT/good.in" import hashnone; expect_code 2 "import requires a digest"
if [ -e "$CONF/hashnone.conf" ]; then fail "  import without digest leaves no file"; else ok "  import without digest leaves no file"; fi
rm -f "$CONF/hashok.conf"
# Empty or incomplete input (e.g. a failed read upstream of the pipe) is refused.
: > "$ROOT/empty.in"
printf '# only a comment\n\n   \n' > "$ROOT/comment.in"
printf '[Peer]\nPublicKey = cHVibGlj\nAllowedIPs = 10.0.0.0/24\n' > "$ROOT/peeronly.in"
printf '[Interface]\nAddress = 10.0.0.3/32\n' > "$ROOT/nokey.in"
for kind in empty comment peeronly nokey; do
  run_conf "$ROOT/$kind.in" import "inc-$kind"; expect_code 1 "import refuses $kind input"
  if printf '%s' "$ERR" | grep -q 'configuration vide ou incomplète'; then ok "  $kind import is explained"
  else fail "  $kind import is explained" "err=[$ERR]"; fi
  if [ -e "$CONF/inc-$kind.conf" ]; then fail "  $kind import leaves no file"; else ok "  $kind import leaves no file"; fi
done

# --- admin commands: export / replace / rename / delete ---------------------
run_sudo() { # run_sudo args... (stdin inherited)
  OUT="$(env SUDO_USER=x WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
    WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" "$@" 2>"$ROOT/err")"
  CODE=$?
  ERR="$(cat "$ROOT/err")"
}
same_file() { cmp -s "$1" "$2"; }
# A tunnel is up when RUN/NAME.name names an interface whose socket exists.
make_active() { # make_active NAME IFACE
  printf '%s\n' "$2" > "$RUN/$1.name"
  /usr/bin/python3 -c 'import socket,sys; socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$RUN/$2.sock"
}
clear_active() { rm -f "$RUN/$1.name" "$RUN/$2.sock"; }

# export
run export a
expect_out "$GOOD_CONF" "export prints the full conf, private key included"
run export missing; expect_code 1 "export of unknown tunnel fails"
run export h1
expect_out "$(cat "$CONF/h1.conf")" "export prints a conf failing the whitelist, so it can be fixed"
run_conf "$ROOT/bad.in" replace h1; expect_code 1 "  but replace still validates on save"
run_sudo export a < /dev/null; expect_code 1 "export refuses when SUDO_USER is set"
if [ -z "$OUT" ]; then ok "  sudo export prints nothing"; else fail "  sudo export prints nothing" "out=[$OUT]"; fi
if printf '%s' "$ERR" | grep -q 'sudo'; then ok "  sudo refusal is explained"; else fail "  sudo refusal is explained" "err=[$ERR]"; fi
ln -s "$CONF/a.conf" "$CONF/lnk.conf"
run export lnk; expect_code 3 "export refuses a symlinked conf"
rm -f "$CONF/lnk.conf"

# replace
printf '[Interface]\nPrivateKey = bmV3\nAddress = 10.9.9.9/32\n' > "$ROOT/edit.in"
cp "$CONF/newtun.conf" "$ROOT/newtun.orig"
run_conf "$ROOT/edit.in" replace newtun
if [ "$CODE" = 0 ] && same_file "$ROOT/edit.in" "$CONF/newtun.conf" \
  && [ "$(stat -f '%Lp' "$CONF/newtun.conf")" = 600 ]; then ok "replace rewrites conf with mode 600"
else fail "replace rewrites conf with mode 600" "code=$CODE err=[$ERR]"; fi
cp "$CONF/newtun.conf" "$ROOT/newtun.cur"
run_conf "$ROOT/bad.in" replace newtun; expect_code 1 "replace refuses postup"
if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  refused replace keeps the conf"; else fail "  refused replace keeps the conf"; fi
run_stdin "$ROOT/good.in" replace newtun "$(sha_of "$ROOT/edit.in")"; expect_code 1 "replace refuses a digest mismatch"
if printf '%s' "$ERR" | grep -q 'configuration différente de celle validée'; then ok "  mismatch is explained"
else fail "  mismatch is explained" "err=[$ERR]"; fi
if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  mismatched replace keeps the conf"; else fail "  mismatched replace keeps the conf"; fi
run_stdin "$ROOT/good.in" replace newtun; expect_code 2 "replace requires a digest"
run_stdin "$ROOT/good.in" replace newtun "$(sha_of "$ROOT/good.in" | tr a-f A-F)"; expect_code 2 "replace rejects an uppercase digest"
if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  replace without a valid digest keeps the conf"
else fail "  replace without a valid digest keeps the conf"; fi
if ls "$CONF"/.import* >/dev/null 2>&1; then fail "  no temp file left by a refused digest"; else ok "  no temp file left by a refused digest"; fi
run_conf "$ROOT/big.in" replace newtun; expect_code 1 "replace refuses input over 64 KiB"
if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  oversized replace keeps the conf"; else fail "  oversized replace keeps the conf"; fi
for kind in empty comment peeronly nokey; do
  run_conf "$ROOT/$kind.in" replace newtun; expect_code 1 "replace refuses $kind input"
  if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  $kind replace keeps the conf"
  else fail "  $kind replace keeps the conf"; fi
done
run_conf "$ROOT/good.in" replace nosuch; expect_code 1 "replace of unknown tunnel fails"
if [ -e "$CONF/nosuch.conf" ]; then fail "  replace never creates a tunnel"; else ok "  replace never creates a tunnel"; fi
make_active newtun utun9
if [ -S "$RUN/utun9.sock" ]; then ok "test socket created"; else fail "test socket created"; fi
run_conf "$ROOT/good.in" replace newtun; expect_code 1 "replace refuses an active tunnel"
if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  active replace keeps the conf"; else fail "  active replace keeps the conf"; fi
clear_active newtun utun9
for garbage in 'evil;rm' '' 'utun' 'utun9 x' '../utun9'; do
  printf '%s\n' "$garbage" > "$RUN/newtun.name"
  run_conf "$ROOT/good.in" replace newtun; expect_code 1 "replace refuses with .name [$garbage]"
done
: > "$ROOT/empty.name"; cp "$ROOT/empty.name" "$RUN/newtun.name"
run_conf "$ROOT/good.in" replace newtun; expect_code 1 "replace refuses with an empty .name file"
printf 'utun9\n' > "$RUN/newtun.name"; chmod 000 "$RUN/newtun.name"
run_conf "$ROOT/good.in" replace newtun; expect_code 1 "replace refuses with an unreadable .name"
chmod 600 "$RUN/newtun.name"
if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  doubtful .name keeps the conf"; else fail "  doubtful .name keeps the conf"; fi
printf 'utun9\n' > "$RUN/newtun.name"
printf 'not a socket' > "$RUN/utun9.sock"
run_conf "$ROOT/edit.in" replace newtun; expect_code 0 "replace allowed when .sock is not a socket"
rm -f "$RUN/utun9.sock"
run_conf "$ROOT/newtun.cur" replace newtun; expect_code 0 "replace allowed with a stale .name (no socket)"
if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  stale .name replace writes the conf"; else fail "  stale .name replace writes the conf"; fi
rm -f "$RUN/newtun.name"
run_sudo replace newtun "$(sha_of "$ROOT/good.in")" < "$ROOT/good.in"; expect_code 1 "replace refuses when SUDO_USER is set"
if same_file "$ROOT/newtun.cur" "$CONF/newtun.conf"; then ok "  sudo replace keeps the conf"; else fail "  sudo replace keeps the conf"; fi
ln -s "$CONF/a.conf" "$CONF/lnk.conf"
run_conf "$ROOT/good.in" replace lnk; expect_code 3 "replace refuses a symlinked conf"
rm -f "$CONF/lnk.conf"
if same_file "$ROOT/good.in" "$CONF/a.conf" || [ "$(cat "$CONF/a.conf")" = "$GOOD_CONF" ]; then ok "  symlink target untouched"
else fail "  symlink target untouched"; fi
run_conf "$ROOT/good.in" replace '../x'; expect_code 2 "replace rejects invalid name"
run_stdin "$ROOT/good.in" replace newtun "$(sha_of "$ROOT/good.in")" extra; expect_code 2 "replace rejects extra args"

# rename
run rename newtun ren1
if [ "$CODE" = 0 ] && [ ! -e "$CONF/newtun.conf" ] && same_file "$ROOT/newtun.cur" "$CONF/ren1.conf" \
  && [ "$(stat -f '%Lp' "$CONF/ren1.conf")" = 600 ]; then ok "rename moves the conf"
else fail "rename moves the conf" "code=$CODE err=[$ERR]"; fi
if [ "$(stat -f '%l' "$CONF/ren1.conf")" = 1 ]; then ok "  rename leaves a single link"; else fail "  rename leaves a single link"; fi
run rename ren1 a; expect_code 1 "rename refuses an existing target"
if same_file "$ROOT/newtun.cur" "$CONF/ren1.conf" && [ "$(cat "$CONF/a.conf")" = "$GOOD_CONF" ]; then
  ok "  refused rename keeps both confs"; else fail "  refused rename keeps both confs"; fi
run rename nosuch ren2; expect_code 1 "rename of unknown tunnel fails"
make_active ren1 utun9
run rename ren1 ren2; expect_code 1 "rename refuses an active tunnel"
if [ -e "$CONF/ren1.conf" ] && [ ! -e "$CONF/ren2.conf" ]; then ok "  active rename keeps the conf"; else fail "  active rename keeps the conf"; fi
clear_active ren1 utun9
printf 'evil;rm\n' > "$RUN/ren1.name"
run rename ren1 ren2; expect_code 1 "rename refuses with a garbage .name"
printf 'utun9\n' > "$RUN/ren1.name"
run rename ren1 ren2; expect_code 0 "rename allowed with a stale .name"
run rename ren2 ren1; expect_code 0 "  and back"
rm -f "$RUN/ren1.name"
run_sudo rename ren1 ren2 < /dev/null; expect_code 1 "rename refuses when SUDO_USER is set"
if [ -e "$CONF/ren1.conf" ] && [ ! -e "$CONF/ren2.conf" ]; then ok "  sudo rename keeps the conf"; else fail "  sudo rename keeps the conf"; fi
run rename ren1 '../x'; expect_code 2 "rename rejects invalid new name"
run rename ren1 '.hidden'; expect_code 2 "rename rejects new name starting with a dot"
run rename '../x' ren2; expect_code 2 "rename rejects invalid old name"
run rename ren1; expect_code 2 "rename requires two names"
run rename ren1 ren2 extra; expect_code 2 "rename rejects extra args"
if [ -e "$CONF/ren1.conf" ]; then ok "  usage errors keep the conf"; else fail "  usage errors keep the conf"; fi

# delete
make_active ren1 utun9
run delete ren1; expect_code 1 "delete refuses an active tunnel"
if [ -e "$CONF/ren1.conf" ]; then ok "  active delete keeps the conf"; else fail "  active delete keeps the conf"; fi
clear_active ren1 utun9
printf 'evil;rm\n' > "$RUN/ren1.name"
run delete ren1; expect_code 1 "delete refuses with a garbage .name"
if [ -e "$CONF/ren1.conf" ]; then ok "  garbage .name delete keeps the conf"; else fail "  garbage .name delete keeps the conf"; fi
printf 'utun9\n' > "$RUN/ren1.name"
write_conf stale "$GOOD_CONF"; printf 'utun9\n' > "$RUN/stale.name"
run delete stale
if [ "$CODE" = 0 ] && [ ! -e "$CONF/stale.conf" ]; then ok "delete allowed with a stale .name"; else fail "delete allowed with a stale .name" "code=$CODE err=[$ERR]"; fi
rm -f "$RUN/ren1.name" "$RUN/stale.name"
run_sudo delete ren1 < /dev/null; expect_code 1 "delete refuses when SUDO_USER is set"
if [ -e "$CONF/ren1.conf" ]; then ok "  sudo delete keeps the conf"; else fail "  sudo delete keeps the conf"; fi
run delete ren1
if [ "$CODE" = 0 ] && [ ! -e "$CONF/ren1.conf" ]; then ok "delete removes the conf"; else fail "delete removes the conf" "code=$CODE err=[$ERR]"; fi
run delete ren1; expect_code 1 "delete of unknown tunnel fails"
run delete '../x'; expect_code 2 "delete rejects invalid name"
run delete a extra; expect_code 2 "delete rejects extra args"
run export a extra; expect_code 2 "export rejects extra args"
if ls "$CONF"/.import* >/dev/null 2>&1; then fail "no temp files left after admin commands"; else ok "no temp files left after admin commands"; fi

# --- stale up/down copies ---------------------------------------------------
# A copy left by a killed helper holds the PrivateKey: every command sweeps
# copies older than an hour, and delete, rename, replace and import remove
# the copies of their tunnel older than a minute (a running up is younger).
old_copy() { # old_copy ID NAME AGE_MINUTES
  local d="$CONF/.updown.$1" t
  mkdir -m 700 "$d"; printf 'PrivateKey = k\n' > "$d/$2.conf"
  t="$(date -v-"$3"M +%Y%m%d%H%M.%S)"
  touch -t "$t" "$d/$2.conf" "$d"
}
has_copy() { [ -e "$CONF/.updown.$1" ]; }
expect_copy() { # expect_copy ID gone|kept DESC
  if has_copy "$1"; then [ "$2" = kept ] && ok "$3" || fail "$3"
  else [ "$2" = gone ] && ok "$3" || fail "$3"; fi
}
old_copy oldA other 120; old_copy midA other 30
run list
expect_copy oldA gone "list sweeps a copy older than an hour"
expect_copy midA kept "  and keeps a younger one"
write_conf sw1 "$GOOD_CONF"
old_copy s1old sw1 5; old_copy s1new sw1 0; old_copy s1oth other 5
run delete sw1; expect_code 0 "delete with a stale copy"
expect_copy s1old gone "  delete removes a stale copy of the tunnel"
expect_copy s1new kept "  but not a copy from a running up/down"
expect_copy s1oth kept "  nor a copy of another tunnel"
write_conf sw2 "$GOOD_CONF"; old_copy s2old sw2 5; old_copy s2new sw3 5
run rename sw2 sw3; expect_code 0 "rename with a stale copy"
expect_copy s2old gone "  rename removes a stale copy of the old name"
expect_copy s2new gone "  and of the new name"
old_copy s3old sw3 5
run_conf "$ROOT/good.in" replace sw3; expect_code 0 "replace with a stale copy"
expect_copy s3old gone "  replace removes a stale copy of the tunnel"
run delete sw3
old_copy s4old sw4 5
run_conf "$ROOT/good.in" import sw4; expect_code 0 "import with a stale copy"
expect_copy s4old gone "  import removes a stale copy of the name"
run delete sw4
rm -rf "$CONF"/.updown.*

# A temp file of import or replace left by a killed helper holds the whole
# configuration: every command sweeps those older than an hour. Only plain
# files named exactly like mktemp's .import.XXXXXX go; nothing else does.
aged() { touch -t "$(date -v-"$2"M +%Y%m%d%H%M.%S)" "$1"; }
check() { # check DESC test-args...
  local desc="$1"; shift
  if "$@"; then ok "$desc"; else fail "$desc"; fi
}
printf 'PrivateKey = k\n' > "$CONF/.import.Ab12Cd"; aged "$CONF/.import.Ab12Cd" 120
printf 'PrivateKey = k\n' > "$CONF/.import.Yz98Xw"; aged "$CONF/.import.Yz98Xw" 30
printf 'x\n' > "$CONF/.import.toolong1"; aged "$CONF/.import.toolong1" 120
printf 'x\n' > "$CONF/.import.ab-cde"; aged "$CONF/.import.ab-cde" 120
printf 'x\n' > "$CONF/import.Ab12Cd"; aged "$CONF/import.Ab12Cd" 120
mkdir -m 700 "$CONF/.import.DirDir"; aged "$CONF/.import.DirDir" 120
printf 'x\n' > "$ROOT/import-target"
ln -s "$ROOT/import-target" "$CONF/.import.LnkLnk"
touch -h -t "$(date -v-120M +%Y%m%d%H%M.%S)" "$CONF/.import.LnkLnk"
run list; expect_code 0 "list with stale import temp files"
check "  sweeps an import temp file older than an hour" [ ! -e "$CONF/.import.Ab12Cd" ]
check "  keeps a younger one" [ -f "$CONF/.import.Yz98Xw" ]
check "  keeps a longer name" [ -f "$CONF/.import.toolong1" ]
check "  keeps a name with other characters" [ -f "$CONF/.import.ab-cde" ]
check "  keeps a name without the dot" [ -f "$CONF/import.Ab12Cd" ]
check "  keeps a directory" [ -d "$CONF/.import.DirDir" ]
check "  keeps a symbolic link" [ -L "$CONF/.import.LnkLnk" ]
check "  and its target" [ -f "$ROOT/import-target" ]
rm -rf "$CONF"/.import.* "$CONF/import.Ab12Cd" "$ROOT/import-target"

# --- Touch ID: enroll / unenroll --------------------------------------------
OSSL=/usr/bin/openssl
KEYS="$ROOT/keys"
mkdir -p "$KEYS"
for k in k1 k2; do
  $OSSL ecparam -name prime256v1 -genkey -noout -out "$KEYS/$k.key" 2>/dev/null
  $OSSL ec -in "$KEYS/$k.key" -pubout -out "$KEYS/$k.pub" 2>/dev/null
done
$OSSL ecparam -name secp384r1 -genkey -noout -out "$KEYS/p384.key" 2>/dev/null
$OSSL ec -in "$KEYS/p384.key" -pubout -out "$KEYS/p384.pub" 2>/dev/null
$OSSL genrsa -out "$KEYS/rsa.key" 2048 2>/dev/null
$OSSL rsa -in "$KEYS/rsa.key" -pubout -out "$KEYS/rsa.pub" 2>/dev/null
printf 'not a key\n' > "$KEYS/garbage.pub"
: > "$KEYS/empty.pub"
{ cat "$KEYS/k1.pub"; head -c 5000 /dev/zero | tr '\0' '#'; } > "$KEYS/big.pub"
PEM="$CONF/.touchid.pem"
LIST_BEFORE="$(env -u SUDO_USER WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
  WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" list 2>/dev/null)"
no_pem() { [ ! -e "$PEM" ] && [ ! -L "$PEM" ]; }
no_pem_tmp() { ! ls "$CONF"/.touchid.?* 2>/dev/null | grep -qv '/\.touchid\.pem$'; }

# keyid: SHA-256 hex of the enrolled key's DER (SubjectPublicKeyInfo), or
# "none". NOPASSWD, so it works for a sudo caller and reads no stdin.
der_sha() { $OSSL pkey -pubin -in "$1" -outform DER 2>/dev/null | shasum -a 256 | cut -d' ' -f1; }
run_sudo keyid < /dev/null; expect_out none "keyid prints none before enroll"
run_sudo keyid extra < /dev/null; expect_code 2 "keyid rejects extra args"
# Armored like a PEM, but the body is not base64.
printf -- '-----BEGIN PUBLIC KEY-----\nnot*base64!\n-----END PUBLIC KEY-----\n' > "$KEYS/badbody.pub"
for kind in rsa p384 garbage empty big badbody k1.key; do
  case "$kind" in *.key) f="$KEYS/$kind" ;; *) f="$KEYS/$kind.pub" ;; esac
  run_stdin "$f" enroll; expect_code 1 "enroll refuses $kind key"
  if no_pem; then ok "  $kind enroll stores nothing"; else fail "  $kind enroll stores nothing"; fi
done
run_sudo enroll < "$KEYS/k1.pub"; expect_code 1 "enroll refuses when SUDO_USER is set"
if no_pem; then ok "  sudo enroll stores nothing"; else fail "  sudo enroll stores nothing"; fi
run_stdin "$KEYS/k1.pub" enroll extra; expect_code 2 "enroll rejects extra args"
run_stdin "$KEYS/k1.pub" enroll
if [ "$CODE" = 0 ] && [ -f "$PEM" ] && [ "$(stat -f '%Lp' "$PEM")" = 600 ] \
  && [ "$($OSSL pkey -pubin -in "$PEM" -pubout 2>/dev/null)" = "$($OSSL pkey -pubin -in "$KEYS/k1.pub" -pubout)" ]; then
  ok "enroll stores the P-256 public key with mode 600"
else fail "enroll stores the P-256 public key with mode 600" "code=$CODE err=[$ERR]"; fi
if no_pem_tmp; then ok "  no enroll temp files left"; else fail "  no enroll temp files left" "$(ls -a "$CONF")"; fi
K1_ID="$(der_sha "$KEYS/k1.pub")"
run_sudo keyid < /dev/null; expect_out "$K1_ID" "keyid prints the SHA-256 of the enrolled key's DER"
[ "$K1_ID" != "$(der_sha "$KEYS/k2.pub")" ] && ok "  keyids differ between keys" || fail "  keyids differ between keys"
run keyid; expect_out "$K1_ID" "  keyid without SUDO_USER"
cp "$PEM" "$ROOT/k1.stored"
run_stdin "$KEYS/rsa.pub" enroll; expect_code 1 "re-enroll with a bad key fails"
if cmp -s "$PEM" "$ROOT/k1.stored"; then ok "  and keeps the enrolled key"; else fail "  and keeps the enrolled key"; fi
run list
expect_out "$LIST_BEFORE" "list does not show the enrolled key"
run_sudo unenroll < /dev/null; expect_code 1 "unenroll refuses when SUDO_USER is set"
if [ -f "$PEM" ]; then ok "  sudo unenroll keeps the key"; else fail "  sudo unenroll keeps the key"; fi
run unenroll extra; expect_code 2 "unenroll rejects extra args"
run unenroll
if [ "$CODE" = 0 ] && no_pem; then ok "unenroll removes the key"; else fail "unenroll removes the key" "code=$CODE err=[$ERR]"; fi
run_sudo keyid < /dev/null; expect_out none "keyid prints none after unenroll"
run unenroll; expect_code 0 "unenroll without a key is a no-op"
# Enroll as the app's admin script does it: the PEM inline, single-quoted,
# piped into the helper (no file anywhere).
inline_enroll() { # inline_enroll PEMFILE
  local q
  q="'$(sed "s/'/'\\\\''/g" "$1")'"
  OUT="$(env -u SUDO_USER WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
    WGM_TRUSTED_UID="$(id -u)" /bin/sh -c "printf '%s\\n' $q | '$BASE/helper' enroll" 2>"$ROOT/err")"
  CODE=$?
  ERR="$(cat "$ROOT/err")"
}
inline_enroll "$KEYS/k2.pub"; expect_code 0 "enroll with an inline PEM"
run_sudo keyid < /dev/null; expect_out "$(der_sha "$KEYS/k2.pub")" "  keyid names the inline key"
inline_enroll "$KEYS/badbody.pub"; expect_code 1 "inline enroll refuses a malformed PEM"
run_sudo keyid < /dev/null; expect_out "$(der_sha "$KEYS/k2.pub")" "  and keeps the enrolled key"
cp "$PEM" "$ROOT/k2.stored"; mv "$PEM" "$ROOT/k2.real"; ln -s "$ROOT/k2.real" "$PEM"
run_sudo keyid < /dev/null; expect_code 3 "keyid refuses a symlinked key file"
rm -f "$PEM" "$ROOT/k2.real"; printf 'garbage\n' > "$PEM"; chmod 600 "$PEM"
run_sudo keyid < /dev/null; expect_code 1 "keyid fails on an unreadable key"
if [ -z "$OUT" ]; then ok "  and prints nothing"; else fail "  and prints nothing" "out=[$OUT]"; fi
run unenroll

# --- Touch ID: challenge ----------------------------------------------------
# One file per pending nonce, STATE/nonce.NONCE holding "NONCE EPOCH".
nonce_file() { printf '%s/nonce.%s' "$STATE" "$1"; }
pending() { ls "$STATE" 2>/dev/null | grep -c '^nonce\.' ; }
run_sudo challenge < /dev/null; expect_code 1 "challenge refused when not enrolled"
if [ "$(pending)" = 0 ]; then ok "  no nonce stored"; else fail "  no nonce stored"; fi
run_stdin "$KEYS/k1.pub" enroll; expect_code 0 "enroll k1 again"
run_sudo challenge < /dev/null
N1="$OUT"
if [ "$CODE" = 0 ] && [[ $N1 =~ ^[0-9a-f]{64}$ ]]; then ok "challenge prints a 32-byte hex nonce"
else fail "challenge prints a 32-byte hex nonce" "code=$CODE out=[$OUT] err=[$ERR]"; fi
if [ -d "$STATE" ] && [ "$(stat -f '%Lp' "$STATE")" = 700 ]; then ok "  state dir created with mode 700"
else fail "  state dir created with mode 700"; fi
now="$(date +%s)"
sn=""; st=""; read -r sn st < "$(nonce_file "$N1")" 2>/dev/null
if [ "$sn" = "$N1" ] && [[ $st =~ ^[0-9]+$ ]] && [ $((now - st)) -ge 0 ] && [ $((now - st)) -le 5 ] \
  && [ "$(stat -f '%Lp' "$(nonce_file "$N1")")" = 600 ]; then ok "  nonce stored in its own file with its time, mode 600"
else fail "  nonce stored in its own file with its time, mode 600" "$(ls -A "$STATE")"; fi
run challenge; N2="$OUT"
if [ "$CODE" = 0 ] && [ "$N2" != "$N1" ] && [ -f "$(nonce_file "$N1")" ] && [ -f "$(nonce_file "$N2")" ] \
  && [ "$(pending)" = 2 ]; then ok "a new challenge keeps the earlier ones pending"
else fail "a new challenge keeps the earlier ones pending" "code=$CODE $(ls -A "$STATE")"; fi
# At most 16 pending: a new challenge drops the oldest, never fails.
i=0; while [ $i -lt 20 ]; do run challenge; i=$((i + 1)); done; NLAST="$OUT"
if [ "$CODE" = 0 ] && [ "$(pending)" = 16 ] && [ ! -e "$(nonce_file "$N1")" ] && [ ! -e "$(nonce_file "$N2")" ] \
  && [ -f "$(nonce_file "$NLAST")" ]; then ok "challenge keeps at most 16 nonces, dropping the oldest"
else fail "challenge keeps at most 16 nonces, dropping the oldest" "code=$CODE pending=$(pending)"; fi
# Expired nonces are dropped by the next challenge.
for f in "$STATE"/nonce.*; do n="${f##*/nonce.}"; printf '%s %s\n' "$n" "$(( $(date +%s) - 120 ))" > "$f"; done
run challenge
if [ "$CODE" = 0 ] && [ "$(pending)" = 1 ] && [ -f "$(nonce_file "$OUT")" ]; then ok "challenge drops expired nonces"
else fail "challenge drops expired nonces" "pending=$(pending)"; fi
# Entries that are not plain nonce files are skipped and never deleted.
HX="$(printf 'ef%.0s' $(seq 32))"; HY="$(printf '12%.0s' $(seq 32))"
mkdir "$STATE/nonce.$HX" "$STATE/nonce"; : > "$ROOT/target"; ln -s "$ROOT/target" "$STATE/nonce.$HY"
i=0; while [ $i -lt 18 ]; do run challenge; i=$((i + 1)); done
if [ "$CODE" = 0 ] && [ -d "$STATE/nonce.$HX" ] && [ -d "$STATE/nonce" ] && [ -L "$STATE/nonce.$HY" ] \
  && [ -f "$ROOT/target" ]; then ok "challenge skips non-file entries and keeps them"
else fail "challenge skips non-file entries and keeps them" "code=$CODE err=[$ERR] $(ls -A "$STATE")"; fi
rmdir "$STATE/nonce"
run challenge extra; expect_code 2 "challenge rejects extra args"
mkdir "$STATE/.signed.old" "$STATE/.challenge.old" "$STATE/.signed.new"
: > "$STATE/.signed.old/in"
touch -t 202001010000 "$STATE/.signed.old" "$STATE/.challenge.old"
run challenge
if [ "$CODE" = 0 ] && [ ! -e "$STATE/.signed.old" ] && [ ! -e "$STATE/.challenge.old" ] && [ -d "$STATE/.signed.new" ]; then
  ok "challenge sweeps scratch dirs older than one hour"
else fail "challenge sweeps scratch dirs older than one hour" "code=$CODE $(ls -A "$STATE")"; fi
rmdir "$STATE/.signed.new"
OUT="$(env SUDO_USER=x WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
  WGM_STATE_DIR="$ROOT/elsewhere" WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" challenge 2>/dev/null)"; CODE=$?
if [ "$CODE" = 0 ] && [ ! -e "$ROOT/elsewhere" ] && [ -f "$(nonce_file "$OUT")" ]; then
  ok "state dir is always under the conf dir (WGM_STATE_DIR ignored)"
else fail "state dir is always under the conf dir (WGM_STATE_DIR ignored)" "code=$CODE"; fi
run list
expect_out "$LIST_BEFORE" "list does not show the state dir"
chmod 770 "$STATE"; run challenge; expect_code 3 "challenge refuses a g+w state dir"; chmod 700 "$STATE"
chmod 660 "$PEM"; run challenge; expect_code 3 "challenge refuses a g+w key file"; chmod 600 "$PEM"
mv "$PEM" "$ROOT/k1.pem"; ln -s "$ROOT/k1.pem" "$PEM"
run challenge; expect_code 3 "challenge refuses a symlinked key file"
rm -f "$PEM"; mv "$ROOT/k1.pem" "$PEM"
mv "$STATE" "$ROOT/state.real"; ln -s /tmp "$STATE"
run challenge; expect_code 3 "challenge refuses a state dir linked to /tmp"
rm -f "$STATE"; mv "$ROOT/state.real" "$STATE"

# --- Touch ID: signed commands ----------------------------------------------
# Canonical signed message, reproduced byte for byte by the app:
#   wgm1\n NONCE\n COMMAND\n ARG\n [ARG\n] SHA256\n
# NONCE is the 64 lowercase hex digits printed by challenge, each argument is
# on its own line, SHA256 is the lowercase hex digest of the stdin content
# (import, replace) or of the empty string (export, rename, delete).
canon() { # canon NONCE CONTENT_FILE CMD ARGS...: message on stdout
  local nonce="$1" content="$2" sha a
  shift 2
  sha="$(shasum -a 256 < "$content")"; sha="${sha%% *}"
  printf 'wgm1\n%s\n' "$nonce"
  for a in "$@"; do printf '%s\n' "$a"; done
  printf '%s\n' "$sha"
}
NZ="$(printf 'ab%.0s' 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16 17 18 19 20 21 22 23 24 25 26 27 28 29 30 31 32)"
canon "$NZ" /dev/null rename old new > "$ROOT/canon.got"
printf 'wgm1\n%s\nrename\nold\nnew\ne3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855\n' "$NZ" > "$ROOT/canon.want"
if cmp -s "$ROOT/canon.got" "$ROOT/canon.want"; then ok "canonical message format (no content)"; else fail "canonical message format (no content)"; fi
printf 'x' > "$ROOT/x.in"
canon "$NZ" "$ROOT/x.in" import t1 > "$ROOT/canon.got"
printf 'wgm1\n%s\nimport\nt1\n2d711642b726b04401627ca9fbac32f5c8530fb1903cc4db02258717921a4881\n' "$NZ" > "$ROOT/canon.want"
if cmp -s "$ROOT/canon.got" "$ROOT/canon.want"; then ok "canonical message format (content)"; else fail "canonical message format (content)"; fi

NONCE=""; SIG=""
fresh_nonce() { run_sudo challenge < /dev/null; NONCE="$OUT"; }
sign_with() { # sign_with KEY NONCE CONTENT CMD ARGS...: sets SIG
  local key="$1"
  shift
  canon "$@" > "$ROOT/msg"
  $OSSL dgst -sha256 -sign "$key" -out "$ROOT/sig" "$ROOT/msg"
  SIG="$(base64 < "$ROOT/sig" | tr -d '\n')"
}
# Call form: helper signed COMMAND ARGS..., stdin = "NONCE\n" "SIG_B64\n"
# then content. The nonce sent is NONCE, or SEND when set.
SEND=""
sig_stdin() { # sig_stdin CONTENT: stdin for signed in $ROOT/stdin
  { printf '%s\n%s\n' "${SEND:-$NONCE}" "$SIG"; cat "$1"; } > "$ROOT/stdin"
}
expect_err() { # expect_err TEXT DESC: exit 1 and TEXT in the error
  if [ "$CODE" = 1 ] && printf '%s' "$ERR" | grep -qF "$1"; then ok "$2"; else fail "$2" "code=$CODE err=[$ERR]"; fi
}
signed_call() { # signed_call CONTENT ARGS...: signed ARGS with SIG + CONTENT on stdin, as a sudo caller
  local c="$1"
  shift
  sig_stdin "$c"
  run_sudo signed "$@" < "$ROOT/stdin"
}
snap() { (cd "$CONF" && ls -A && shasum -a 256 -- *.conf .touchid.pem) 2>&1; }
SNAP=""
expect_unchanged() { if [ "$(snap)" = "$SNAP" ]; then ok "  $1: nothing changed"; else fail "  $1: nothing changed"; fi; }
K1="$KEYS/k1.key"
printf '[Interface]\nPrivateKey = dHQ=\nAddress = 10.1.1.1/32\n' > "$ROOT/tt.in"

# Success, as the app calls it (sudo).
write_conf sd "$GOOD_CONF"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete sd; signed_call /dev/null delete sd
if [ "$CODE" = 0 ] && [ ! -e "$CONF/sd.conf" ]; then ok "signed delete"; else fail "signed delete" "code=$CODE err=[$ERR]"; fi
if [ ! -e "$(nonce_file "$NONCE")" ] && [ -z "$(ls -A "$STATE" | grep -v '^nonce\.')" ]; then ok "  nonce consumed, no scratch left"
else fail "  nonce consumed, no scratch left" "$(ls -A "$STATE")"; fi
write_conf sr1 "$GOOD_CONF"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null rename sr1 sr2; signed_call /dev/null rename sr1 sr2
if [ "$CODE" = 0 ] && [ ! -e "$CONF/sr1.conf" ] && [ "$(cat "$CONF/sr2.conf")" = "$GOOD_CONF" ]; then ok "signed rename"
else fail "signed rename" "code=$CODE err=[$ERR]"; fi
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null export a; signed_call /dev/null export a
expect_out "$GOOD_CONF" "signed export"
cp "$ROOT/tt.in" "$CONF/srp.conf"; chmod 600 "$CONF/srp.conf"
fresh_nonce; sign_with "$K1" "$NONCE" "$ROOT/edit.in" replace srp; signed_call "$ROOT/edit.in" replace srp
if [ "$CODE" = 0 ] && cmp -s "$ROOT/edit.in" "$CONF/srp.conf" && [ "$(stat -f '%Lp' "$CONF/srp.conf")" = 600 ]; then
  ok "signed replace"; else fail "signed replace" "code=$CODE err=[$ERR]"; fi
fresh_nonce; sign_with "$K1" "$NONCE" "$ROOT/good.in" import sim; signed_call "$ROOT/good.in" import sim
if [ "$CODE" = 0 ] && cmp -s "$ROOT/good.in" "$CONF/sim.conf" && [ "$(stat -f '%Lp' "$CONF/sim.conf")" = 600 ]; then
  ok "signed import"; else fail "signed import" "code=$CODE err=[$ERR]"; fi
run challenge; NONCE="$OUT"; sign_with "$K1" "$NONCE" /dev/null export a; sig_stdin /dev/null
run signed export a < "$ROOT/stdin"
expect_out "$GOOD_CONF" "signed export without SUDO_USER"

# Refusals: each one consumes its nonce and changes nothing.
cp "$ROOT/tt.in" "$CONF/tt.conf"; chmod 600 "$CONF/tt.conf"
write_conf tt2 "$GOOD_CONF"
SNAP="$(snap)"
fresh_nonce; SIG="$(head -c 70 /dev/urandom | base64 | tr -d '\n')"; signed_call /dev/null delete tt
expect_err "signature refusée" "signed refuses a random signature"; expect_unchanged "random signature"
sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "défi inconnu ou expiré" "  a refused attempt burns the nonce"; expect_unchanged "burnt nonce"
if printf '%s' "$ERR" | grep -q "signature refusée"; then fail "  a burnt nonce is not reported as a refused signature"
else ok "  a burnt nonce is not reported as a refused signature"; fi
fresh_nonce; sign_with "$KEYS/k2.key" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "signature refusée" "signed refuses a signature from another key"; expect_unchanged "other key"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call "$ROOT/edit.in" replace tt
expect_code 1 "signed refuses another command (delete signed, replace sent)"; expect_unchanged "other command"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null export tt
expect_code 1 "signed refuses another command (delete signed, export sent)"
if [ -z "$OUT" ]; then ok "  refused export prints nothing"; else fail "  refused export prints nothing" "out=[$OUT]"; fi
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt2
expect_code 1 "signed refuses another argument"; expect_unchanged "other argument"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null rename tt x1; signed_call /dev/null rename tt x2
expect_code 1 "signed refuses another rename target"; expect_unchanged "other rename target"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null rename tt x1; signed_call /dev/null rename x1 tt
expect_code 1 "signed refuses swapped arguments"; expect_unchanged "swapped arguments"
fresh_nonce; sign_with "$K1" "$NONCE" "$ROOT/edit.in" replace tt; signed_call "$ROOT/good.in" replace tt
expect_code 1 "signed refuses other replace content"; expect_unchanged "other replace content"
fresh_nonce; sign_with "$K1" "$NONCE" "$ROOT/edit.in" import ni; signed_call "$ROOT/good.in" import ni
expect_code 1 "signed refuses other import content"; expect_unchanged "other import content"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null replace tt; signed_call "$ROOT/edit.in" replace tt
expect_code 1 "signed refuses content when none was signed"; expect_unchanged "unsigned content"
# The nonce named on stdin is the one checked and consumed.
fresh_nonce; OLD="$NONCE"; fresh_nonce; sign_with "$K1" "$OLD" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "signature refusée" "signed refuses a signature over another pending nonce"; expect_unchanged "other nonce"
if [ ! -e "$(nonce_file "$NONCE")" ] && [ -f "$(nonce_file "$OLD")" ]; then ok "  only the named nonce is consumed"
else fail "  only the named nonce is consumed" "$(ls -A "$STATE")"; fi
SEND="$OLD"; sign_with "$K1" "$OLD" /dev/null export a; signed_call /dev/null export a; SEND=""
expect_out "$GOOD_CONF" "an older pending nonce still works when named"
for badn in "$(printf '%s' "$NONCE" | tr a-f A-F)" "${NONCE:0:63}" "${NONCE}0" "../../x" "" "zz"; do
  fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; SEND="$badn"; [ -n "$badn" ] || SEND=" "
  signed_call /dev/null delete tt; SEND=""
  expect_err "défi invalide" "signed refuses a malformed nonce line [${badn:0:12}]"
  if [ -f "$(nonce_file "$NONCE")" ]; then ok "  and consumes nothing"; else fail "  and consumes nothing"; fi
done
expect_unchanged "malformed nonce lines"
# A flood of challenges cannot block a legitimate one: 40 before ours, then
# up to 15 after it, and our signature still goes through.
i=0; while [ $i -lt 40 ]; do run challenge; i=$((i + 1)); done
fresh_nonce
i=0; while [ $i -lt 15 ]; do run challenge; i=$((i + 1)); done
sign_with "$K1" "$NONCE" /dev/null export a; signed_call /dev/null export a
expect_out "$GOOD_CONF" "a flood of challenges does not break a signature over its own nonce"
fresh_nonce
i=0; while [ $i -lt 16 ]; do run challenge; i=$((i + 1)); done
sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "défi inconnu ou expiré" "  16 newer challenges drop it: unknown nonce, not a refused signature"
expect_unchanged "dropped nonce"
fresh_nonce; sign_with "$K1" "$NONCE" "$ROOT/bad.in" import evil; signed_call "$ROOT/bad.in" import evil
expect_code 1 "signed import still applies the whitelist"; expect_unchanged "whitelist"
fresh_nonce; sign_with "$K1" "$NONCE" "$ROOT/empty.in" replace tt; signed_call "$ROOT/empty.in" replace tt
expect_code 1 "signed replace still refuses empty input"; expect_unchanged "empty input"
fresh_nonce; sign_with "$K1" "$NONCE" "$ROOT/big.in" import bigs; signed_call "$ROOT/big.in" import bigs
expect_code 1 "signed import still refuses input over 64 KiB"; expect_unchanged "oversized input"
make_active tt utun9
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_code 1 "signed delete still refuses an active tunnel"; expect_unchanged "active tunnel"
clear_active tt utun9
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete nosuch; signed_call /dev/null delete nosuch
expect_code 1 "signed delete of unknown tunnel fails"

# Nonce lifetime: single use, 60 seconds, must exist.
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null export a; signed_call /dev/null export a
expect_out "$GOOD_CONF" "signed export with a fresh nonce"
signed_call /dev/null export a; expect_err "défi inconnu ou expiré" "signed refuses a reused nonce"
if [ -z "$OUT" ]; then ok "  reused nonce prints nothing"; else fail "  reused nonce prints nothing"; fi
backdate() { printf '%s %s\n' "$NONCE" "$(( $(date +%s) - $1 ))" > "$(nonce_file "$NONCE")"; }
fresh_nonce; backdate 61; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "défi inconnu ou expiré" "signed refuses a nonce older than 60 s"; expect_unchanged "expired nonce"
fresh_nonce; backdate 50; sign_with "$K1" "$NONCE" /dev/null export a; signed_call /dev/null export a
expect_out "$GOOD_CONF" "signed accepts a 50 s old nonce"
fresh_nonce; backdate -120; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "défi inconnu ou expiré" "signed refuses a nonce from the future"; expect_unchanged "future nonce"
fresh_nonce; printf 'zz\n' > "$(nonce_file "$NONCE")"; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "défi invalide" "signed refuses a malformed stored nonce"; expect_unchanged "malformed stored nonce"
fresh_nonce; printf '%s %s\n' "$(printf 'cd%.0s' $(seq 32))" "$(date +%s)" > "$(nonce_file "$NONCE")"
sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "défi invalide" "signed refuses a stored nonce that names another"; expect_unchanged "mismatched stored nonce"
fresh_nonce; N_LINK="$NONCE"; printf '%s %s\n' "$N_LINK" "$(date +%s)" > "$ROOT/linked"
rm -f "$(nonce_file "$N_LINK")"; ln -s "$ROOT/linked" "$(nonce_file "$N_LINK")"
sign_with "$K1" "$N_LINK" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "défi invalide" "signed refuses a symlinked nonce file"; expect_unchanged "symlinked nonce"
if [ -L "$(nonce_file "$N_LINK")" ] && [ -f "$ROOT/linked" ]; then ok "  and leaves the link and its target"
else fail "  and leaves the link and its target"; fi
rm -f "$(nonce_file "$N_LINK")"
SEND="$HX"; sign_with "$K1" "$HX" /dev/null delete tt; signed_call /dev/null delete tt; SEND=""
expect_err "défi invalide" "signed refuses a nonce that is a directory"
if [ -d "$STATE/nonce.$HX" ]; then ok "  and keeps the directory"; else fail "  and keeps the directory"; fi
rmdir "$STATE/nonce.$HX"; rm -f "$STATE/nonce.$HY"
fresh_nonce; rm -f "$(nonce_file "$NONCE")"; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call /dev/null delete tt
expect_err "défi inconnu ou expiré" "signed refuses an unknown nonce"; expect_unchanged "missing nonce"

# Usage: only the five admin commands, with their exact arguments.
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt
for args in "list" "status" "version" "show a" "up a" "down a" "enroll" "unenroll" "challenge" "frobnicate a" \
  "signed $SIG delete tt" "delete" "delete tt tt2" "export" "export a b" "import" "replace" "replace tt x" \
  "rename tt" "rename tt x y" "delete ../x" "rename tt .hidden" "export a/b"; do
  # shellcheck disable=SC2086
  signed_call /dev/null $args; expect_code 2 "signed rejects [$args]"
done
expect_unchanged "usage errors"
# The signature never travels in argv (ps shows root argv to every user).
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null export a; sig_stdin /dev/null
run_sudo signed "$SIG" export a < "$ROOT/stdin"; expect_code 2 "signed rejects a signature in argv"
if [ -z "$OUT" ]; then ok "  argv signature exports nothing"; else fail "  argv signature exports nothing"; fi
run_sudo signed < /dev/null; expect_code 2 "signed requires a command"
# Malformed signature line on stdin.
A300="$(head -c 300 /dev/zero | tr '\0' 'A')"
A600="$(head -c 600 /dev/zero | tr '\0' 'A')"
for bad in '' '!!!!' 'abc$def' 'AAAA BBBB' "$A300" "$A600"; do
  fresh_nonce; printf '%s\n%s\n' "$NONCE" "$bad" > "$ROOT/stdin"
  run_sudo signed delete tt < "$ROOT/stdin"; expect_code 1 "signed rejects signature line [${bad:0:12}]"
done
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; printf '%s\n%s' "$NONCE" "$SIG" > "$ROOT/stdin"
run_sudo signed delete tt < "$ROOT/stdin"; expect_code 1 "signed rejects a signature line without newline"
fresh_nonce; run_sudo signed delete tt < /dev/null; expect_code 1 "signed rejects empty stdin"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; printf '%s\n' "$SIG" > "$ROOT/stdin"
run_sudo signed delete tt < "$ROOT/stdin"; expect_err "défi invalide" "signed rejects a signature without a nonce line"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; printf '%s\n%s\n' "$SIG" "$NONCE" > "$ROOT/stdin"
run_sudo signed delete tt < "$ROOT/stdin"; expect_err "défi invalide" "signed rejects the lines swapped"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt
printf '%s\n%s\0\n' "$NONCE" "$SIG" > "$ROOT/stdin"; run_sudo signed delete tt < "$ROOT/stdin"
expect_code 1 "signed rejects a NUL byte in the signature line"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt
printf '%s\n%s\r\n' "$NONCE" "$SIG" > "$ROOT/stdin"; run_sudo signed delete tt < "$ROOT/stdin"
expect_code 1 "signed rejects a CRLF signature line"
# Content after the signature line is an error for export, rename, delete.
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt; signed_call "$ROOT/good.in" delete tt
expect_code 1 "signed delete rejects content after the signature"
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null export a; signed_call "$ROOT/good.in" export a
expect_code 1 "signed export rejects content after the signature"
if [ -z "$OUT" ]; then ok "  and prints nothing"; else fail "  and prints nothing"; fi
fresh_nonce; printf 'x' > "$ROOT/one.in"; sign_with "$K1" "$NONCE" "$ROOT/one.in" delete tt; signed_call "$ROOT/one.in" delete tt
expect_code 1 "signed delete rejects content even when signed"
expect_unchanged "bad signatures and stray content"
# Before verification, import content is buffered in the state dir only.
mkfifo "$ROOT/fifo"
fresh_nonce; sign_with "$K1" "$NONCE" "$ROOT/good.in" import held
env SUDO_USER=x WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
  WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" signed import held < "$ROOT/fifo" > /dev/null 2>"$ROOT/err" &
HPID=$!
exec 9> "$ROOT/fifo"
printf '%s\n%s\n' "$NONCE" "$SIG" >&9; cat "$ROOT/good.in" >&9
sleep 2
if ! ls "$CONF"/.import* >/dev/null 2>&1 && ls -d "$STATE"/.signed.* >/dev/null 2>&1; then
  ok "unverified content stays in the state dir, not the conf dir"
else fail "unverified content stays in the state dir, not the conf dir" "$(ls -A "$CONF") / $(ls -A "$STATE")"; fi
exec 9>&-
wait "$HPID"; CODE=$?
if [ "$CODE" = 0 ] && cmp -s "$ROOT/good.in" "$CONF/held.conf"; then ok "  then imported once verified"
else fail "  then imported once verified" "code=$CODE err=[$(cat "$ROOT/err")]"; fi
rm -f "$CONF/held.conf" "$ROOT/fifo"
SNAP="$(snap)"

# Unenroll: challenge and signed fail afterwards.
fresh_nonce; sign_with "$K1" "$NONCE" /dev/null delete tt
run unenroll; expect_code 0 "unenroll with a pending challenge"
if [ "$(pending)" = 0 ]; then ok "  unenroll drops the pending nonces"; else fail "  unenroll drops the pending nonces"; fi
if [ ! -e "$STATE" ]; then ok "unenroll removes the state dir"; else fail "unenroll removes the state dir" "$(ls -A "$STATE")"; fi
signed_call /dev/null delete tt; expect_code 1 "signed refused after unenroll"
if [ -e "$CONF/tt.conf" ]; then ok "  unenrolled signed delete keeps the conf"; else fail "  unenrolled signed delete keeps the conf"; fi
run_sudo challenge < /dev/null; expect_code 1 "challenge refused after unenroll"
if [ -z "$(ls -A "$STATE" 2>/dev/null)" ]; then ok "no files left in the state dir"; else fail "no files left in the state dir" "$(ls -A "$STATE")"; fi
if ls "$CONF"/.import* "$CONF"/.touchid.* >/dev/null 2>&1; then fail "no Touch ID files left in conf dir"; else ok "no Touch ID files left in conf dir"; fi

# --- status -----------------------------------------------------------------
printf 'utun5\n' > "$RUN/work.name"
printf 'utun7\n' > "$RUN/home.name"
printf 'evil;rm\n' > "$RUN/bogus.name"
printf 'cGVlcjE=\t100\t1000\ncGVlcjI=\t200\t2000\n' > "$FIX/utun5.transfer"
printf 'cGVlcjM=\t5\t7\n' > "$FIX/utun7.transfer"
: > "$LOG"
run status
expect_out "$(printf 'home\tutun7\t5\t7\nwork\tutun5\t300\t3000')" "status sums transfer over peers"
if grep -q 'evil' "$LOG"; then fail "status skips invalid interface names"; else ok "status skips invalid interface names"; fi
# An unexpected wg line (a newer wg, a peer without counters) is skipped
# with a message: the other peers and tunnels are still reported.
printf 'cGVlcjE=\t100\t1000\ncGVlcjI=\t(none)\t-\ncGVlcjQ=\t200\t2000\n' > "$FIX/utun5.transfer"
run status
expect_out "$(printf 'home\tutun7\t5\t7\nwork\tutun5\t300\t3000')" "status skips an unexpected wg line"
if printf '%s' "$ERR" | grep -q 'sortie inattendue de wg pour utun5'; then ok "  and says so on stderr"
else fail "  and says so on stderr" "err=[$ERR]"; fi

# --- version ----------------------------------------------------------------
run version
SHA="$(shasum -a 256 "$BASE/helper" | awk '{print $1}')"
if [ "$CODE" = 0 ] && printf '%s' "$OUT" | grep -Eq "^[^[:space:]]+	$SHA\$"; then ok "version prints VERSION<TAB>sha256"
else fail "version prints VERSION<TAB>sha256" "code=$CODE out=[$OUT] sha=$SHA"; fi
# Version 2: import and replace take the SHA-256, sudoers has keyid. The app
# blocks those actions while an older helper is installed.
if [ "${OUT%%	*}" = 2 ]; then ok "helper protocol version is 2"
else fail "helper protocol version is 2" "out=[$OUT]"; fi

# --- trust check ------------------------------------------------------------
trust_case() { # trust_case PATH MODE DESC
  local old; old="$(stat -f '%Lp' "$1")"
  chmod "$2" "$1"
  : > "$LOG"
  run up a; expect_code 3 "$3"
  expect_no_wgquick "  no wg-quick when $3"
  run list; expect_code 3 "  list also blocked when $3"
  run export a; expect_code 3 "  export also blocked when $3"
  chmod "$old" "$1"
}
trust_case "$CONF" 770 "conf dir g+w -> 3"
trust_case "$CONF" 703 "conf dir o+w -> 3"
trust_case "$BASE/bin" 775 "bin dir g+w -> 3"
trust_case "$BASE/bin/wg-quick" 757 "bin file o+w -> 3"
trust_case "$BASE/helper" 775 "helper g+w -> 3"
trust_case "$BASE" 775 "base dir g+w -> 3"
trust_case "$ROOT" 770 "parent of conf dir g+w -> 3"

OUT="$(env -u SUDO_USER WGM_TEST=1 WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
  WGM_TRUSTED_UID=12345 "$BASE/helper" list 2>/dev/null)"; CODE=$?
expect_code 3 "owner not trusted uid -> 3"

ln -s /tmp "$BASE/bin/badlink"
run list; expect_code 3 "bin symlink to sticky world-writable dir -> 3"
rm "$BASE/bin/badlink"
run list; expect_code 0 "trust restored after cleanup"

# --- PATH hijack: helper must never run its own tools from bin/ -------------
MARK="$ROOT/hijack.marker"
PLANTED="dirname stat readlink basename tr sort head mktemp ln chmod rm shasum mv openssl base64 date grep env mkdir wc find cat"
for tool in $PLANTED; do
  printf '#!/bin/sh\ntouch "%s"\n' "$MARK" > "$BASE/bin/$tool"
  chmod 755 "$BASE/bin/$tool"
done
chmod 775 "$BASE/bin"
run list; expect_code 3 "planted tools in g+w bin/ -> 3"
if [ -e "$MARK" ]; then fail "planted tools not run during trust check"; else ok "planted tools not run during trust check"; fi
chmod 755 "$BASE/bin"
run list; run show a; run status; run version; run up a
run_conf "$ROOT/good.in" import hijack
run export a; run_conf "$ROOT/good.in" replace hijack; run rename hijack hijack2; run delete hijack2
run_stdin "$KEYS/k1.pub" enroll; HJ_ENROLL="$CODE"
run challenge; NONCE="$OUT"; sign_with "$K1" "$NONCE" /dev/null export a; sig_stdin /dev/null
run signed export a < "$ROOT/stdin"
HJ_SIGNED="$CODE"; run unenroll
if [ "$HJ_ENROLL" = 0 ] && [ "$HJ_SIGNED" = 0 ]; then ok "Touch ID commands work with planted tools"
else fail "Touch ID commands work with planted tools" "enroll=$HJ_ENROLL signed=$HJ_SIGNED err=[$ERR]"; fi
if [ -e "$MARK" ]; then fail "helper never runs its own tools from bin/"; else ok "helper never runs its own tools from bin/"; fi
for tool in $PLANTED; do rm -f "$BASE/bin/$tool"; done
rm -f "$MARK" "$CONF/hijack.conf"

# --- privileged mode: startup files from the environment are ignored --------
ENVMARK="$ROOT/bashenv.marker"
printf 'touch "%s"\n' "$ENVMARK" > "$ROOT/bashenv.sh"
OUT="$(env -u SUDO_USER BASH_ENV="$ROOT/bashenv.sh" ENV="$ROOT/bashenv.sh" WGM_TEST=1 WGM_BASE="$BASE" \
  WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" list 2>/dev/null)"; CODE=$?
expect_code 0 "list runs with BASH_ENV set"
if [ -e "$ENVMARK" ]; then fail "BASH_ENV is ignored"; else ok "BASH_ENV is ignored"; fi
chmod 757 "$BASE/bin/wg-quick"
OUT="$(env -u SUDO_USER GLOBIGNORE="$BASE/bin/*" WGM_TEST=1 WGM_BASE="$BASE" \
  WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" list 2>/dev/null)"; CODE=$?
expect_code 3 "GLOBIGNORE cannot hide bin/ entries from the trust check"
chmod 755 "$BASE/bin/wg-quick"

# Overrides must be ignored without WGM_TEST=1: real paths do not exist here.
OUT="$(env -u WGM_TEST -u SUDO_USER WGM_BASE="$BASE" WGM_CONF_DIR="$CONF" WGM_RUN_DIR="$RUN" \
  WGM_TRUSTED_UID="$(id -u)" "$BASE/helper" list 2>/dev/null)"; CODE=$?
if [ -e /usr/local/libexec/wg-multi/helper ]; then
  echo "skip - overrides ignored without WGM_TEST (real install present)"
else
  expect_code 3 "overrides ignored without WGM_TEST=1"
fi

echo
if [ "$FAILS" -ne 0 ]; then echo "$FAILS FAILED"; exit 1; fi
echo "ALL OK"

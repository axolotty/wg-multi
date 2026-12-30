#!/bin/bash
# Offline tests for scripts/build-tools.sh and scripts/tools.lock.
# No network: checks the lock file, the sha256 and commit checks, the
# otool -L dependency check and the argument handling.
set -u

HERE="$(cd -P "$(dirname "$0")" && pwd -P)"
SCRIPT="$HERE/../../scripts/build-tools.sh"
LOCK="$HERE/../../scripts/tools.lock"
FAILS=0
[ -f "$SCRIPT" ] || { echo "FAIL - build-tools.sh not found: $SCRIPT"; exit 1; }
[ -f "$LOCK" ] || { echo "FAIL - tools.lock not found: $LOCK"; exit 1; }

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wgm-build-tools.XXXXXX")" || exit 1
ROOT="$(cd -P "$ROOT" && pwd -P)"
trap 'rm -rf "$ROOT"' EXIT

ok() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; [ -n "${2:-}" ] && echo "       $2"; FAILS=$((FAILS + 1)); }
expect() { # expect DESC test-args...
  local desc="$1"; shift
  if "$@"; then ok "$desc"; else fail "$desc"; fi
}

OUT=""; CODE=0
fn() { # fn FUNCTION ARGS...: call a function of the sourced script
  OUT="$(/bin/bash -c '. "$1"; shift; "$@"' _ "$SCRIPT" "$@" 2>&1)"
  CODE=$?
}
cli() { # cli ARGS...: run the script
  OUT="$(/bin/bash "$SCRIPT" "$@" 2>&1)"
  CODE=$?
}
expect_code() { # expect_code WANT DESC
  if [ "$CODE" = "$1" ]; then ok "$2"; else fail "$2" "code=$CODE want=$1 out=[$OUT]"; fi
}
expect_fail() { # expect_fail DESC (any non-zero code)
  if [ "$CODE" != 0 ]; then ok "$1"; else fail "$1" "code=0 out=[$OUT]"; fi
}

# --- tools.lock -------------------------------------------------------------
fn lock_check "$LOCK"
expect_code 0 "tools.lock passes lock_check"

entries() { grep -v '^[[:space:]]*#' "$LOCK" | grep -v '^[[:space:]]*$'; }
has_entry() { # has_entry KIND NAME VERSION PIN
  entries | awk -v k="$1" -v n="$2" -v v="$3" -v p="$4" \
    '$1==k && $2==n && $3==v && $4==p {f=1} END {exit !f}'
}
expect "lock: bash 5.3 tarball pinned" has_entry tarball bash 5.3 \
  0d5cd86965f869a26cf64f4b71be7b96f90a3ba8b3d74e27e8e9d9d5550f31ba
expect "lock: wireguard-tools tag and commit pinned" has_entry git wireguard-tools \
  v1.0.20260223 49ce333da02056ae7b22ee2aeb6afe8aaed79b19
expect "lock: wireguard-go tag and commit pinned" has_entry git wireguard-go \
  0.0.20250522 f333402bd9cbe0f3eeb02507bd14e23d7d639280
expect "lock: bash tarball from ftp.gnu.org over https" \
  [ "$(entries | awk '$1=="tarball"{print $5}')" = https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz ]

patches_ok() { # 001..N in order, 64-hex sha256, official URLs
  entries | awk '$1=="patch" {
      n++; want=sprintf("%03d", n)
      if ($2!="bash" || $3!=want || $4 !~ /^[0-9a-f]+$/ || length($4)!=64) bad=1
      if ($5!="https://ftp.gnu.org/gnu/bash/bash-5.3-patches/bash53-" want) bad=1
    } END { exit (bad || n==0) }'
}
expect "lock: bash patches numbered from 001 with sha256 and official URL" patches_ok
expect "lock: bash patch level is 20" [ "$(entries | awk '$1=="patch"' | wc -l | tr -d ' ')" = 20 ]
expect "lock: every hash is 64 hex, every commit 40 hex" sh -c '
  grep -v "^[[:space:]]*#" "$1" | grep -v "^[[:space:]]*$" | awk "
    \$1==\"tarball\" || \$1==\"patch\" { if (\$4 !~ /^[0-9a-f]+\$/ || length(\$4)!=64) bad=1; next }
    \$1==\"git\" { if (\$4 !~ /^[0-9a-f]+\$/ || length(\$4)!=40) bad=1; next }
    { bad=1 } END { exit bad }"' _ "$LOCK"

# lock_check rejects malformed files.
bad_lock() { # bad_lock DESC SED-EXPR
  sed "$2" "$LOCK" > "$ROOT/bad.lock"
  fn lock_check "$ROOT/bad.lock"
  expect_fail "lock_check rejects $1"
}
bad_lock "a short sha256" 's/^\(tarball .* \)0d5cd86965f869a2/\10d5cd86965f869a/'
bad_lock "an uppercase sha256" 's/0d5cd86965f869a26cf6/0D5CD86965F869A26CF6/'
bad_lock "a 39-hex commit" 's/49ce333da02056ae7b22ee2aeb6afe8aaed79b19/49ce333da02056ae7b22ee2aeb6afe8aaed79b1/'
bad_lock "an http URL" 's#https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz#http://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz#'
bad_lock "an unknown kind" 's/^tarball /zip /'
bad_lock "a missing patch" '/^patch bash 005 /d'
bad_lock "a missing wireguard-go" '/^git wireguard-go /d'
bad_lock "an extra field" 's/^\(tarball .*\)$/\1 extra/'
bad_lock "no bash patch" '/^patch /d'
bad_lock "patches not starting at 001" '/^patch bash 001 /d'

# --- sha256 verification ----------------------------------------------------
F="$ROOT/blob"
printf 'pinned source\n' > "$F"
GOOD="$(shasum -a 256 "$F" | cut -d' ' -f1)"
fn verify_sha256 "$F" "$GOOD"
expect_code 0 "verify_sha256 accepts the right file"
printf 'pinned sourcf\n' > "$F"
fn verify_sha256 "$F" "$GOOD"
expect_fail "verify_sha256 rejects an altered file"
fn verify_sha256 "$ROOT/missing" "$GOOD"
expect_fail "verify_sha256 rejects a missing file"
fn verify_sha256 "$F" ""
expect_fail "verify_sha256 rejects an empty expected hash"

# --- commit verification ----------------------------------------------------
REPO="$ROOT/repo"
mkdir "$REPO"
git -C "$REPO" init -q
printf 'x\n' > "$REPO/f"
git -C "$REPO" add f
git -C "$REPO" -c user.name=t -c user.email=t@t commit -q -m t
HEAD_SHA="$(git -C "$REPO" rev-parse HEAD)"
fn verify_commit "$REPO" "$HEAD_SHA"
expect_code 0 "verify_commit accepts the pinned commit"
fn verify_commit "$REPO" 0000000000000000000000000000000000000000
expect_fail "verify_commit rejects another commit"
fn verify_commit "$REPO" "${HEAD_SHA%????}"
expect_fail "verify_commit rejects an abbreviated commit"

# --- otool -L dependency check ----------------------------------------------
printf 'int main(void){return 0;}\n' > "$ROOT/main.c"
printf 'int wgm_dep(void){return 1;}\n' > "$ROOT/dep.c"
printf 'int wgm_dep(void);\nint main(void){return wgm_dep()-1;}\n' > "$ROOT/uses.c"
mkdir "$ROOT/lib"
cc -o "$ROOT/clean" "$ROOT/main.c"
cc -dynamiclib -install_name "$ROOT/lib/libwgmdep.dylib" -o "$ROOT/lib/libwgmdep.dylib" "$ROOT/dep.c"
cc -o "$ROOT/dirty" "$ROOT/uses.c" -L"$ROOT/lib" -lwgmdep
expect "dirty test binary does link the test dylib" sh -c 'otool -L "$1" | grep -q libwgmdep' _ "$ROOT/dirty"

fn check_deps "$ROOT/clean"
expect_code 0 "check_deps accepts a binary linked only to libSystem"
fn check_deps "$ROOT/dirty"
expect_fail "check_deps rejects a binary linked to a dylib outside /usr/lib and /System"
expect "check_deps names the offending dylib" sh -c 'printf %s "$1" | grep -q libwgmdep' _ "$OUT"
cc -dynamiclib -install_name /System/Volumes/Data/wgm/libwgmdata.dylib \
  -o "$ROOT/lib/libwgmdata.dylib" "$ROOT/dep.c"
cc -o "$ROOT/datavol" "$ROOT/uses.c" -L"$ROOT/lib" -lwgmdata
fn check_deps "$ROOT/datavol"
expect_fail "check_deps rejects a dependency on the /System/Volumes/Data volume"

for p in /usr/lib/libSystem.B.dylib \
  /System/Library/Frameworks/CoreFoundation.framework/Versions/A/CoreFoundation; do
  fn dep_allowed "$p"
  expect_code 0 "dep_allowed accepts $p"
done
for p in /System/Volumes/Data/x.dylib /System/x.dylib /usr/local/lib/x.dylib \
  /usr/libx/x.dylib @rpath/x.dylib /usr/lib/../../tmp/x.dylib /opt/homebrew/lib/x.dylib; do
  fn dep_allowed "$p"
  expect_fail "dep_allowed rejects $p"
done
printf '#!/bin/sh\n' > "$ROOT/script"
fn check_deps "$ROOT/script"
expect_fail "check_deps rejects a file that is not Mach-O"

# --- build environments -----------------------------------------------------
# Hostile values inherited from the caller must not reach the builds.
HOSTILE_C="CC=/evil/cc CFLAGS=-DEVIL CPPFLAGS=-I/evil LDFLAGS=-L/evil MAKEFLAGS=-j99
  CPATH=/evil LIBRARY_PATH=/evil PKG_CONFIG_PATH=/evil SDKROOT=/evil"
HOSTILE_GO="GOFLAGS=-mod=mod GONOSUMDB=* GONOSUMCHECK=1 GOPRIVATE=* GOINSECURE=*
  GONOPROXY=* GOSUMDB=off GOPROXY=http://evil GOTOOLCHAIN=auto GOMODCACHE=/evil
  GOPATH=/evil GOCACHE=/evil GOWORK=/evil/go.work GOENV=/evil/env"
W="$ROOT/w"
envfn() { # envfn FUNCTION ARGS...: like fn, with the hostile environment
  # shellcheck disable=SC2086
  OUT="$(env PATH="/evil/bin:$PATH" $HOSTILE_C $HOSTILE_GO \
    /bin/bash -c '. "$1"; shift; "$@"' _ "$SCRIPT" "$@" 2>&1)"
  CODE=$?
}
has_line() { printf '%s\n' "$OUT" | grep -qxF -- "$1"; }
lacks_var() { ! printf '%s\n' "$OUT" | grep -q "^$1="; }

envfn c_env "$W" /usr/bin/env
expect_code 0 "c_env runs the command"
expect "c_env: minimal PATH" has_line "PATH=/usr/bin:/bin:/usr/sbin:/sbin"
expect "c_env: HOME in the work dir" has_line "HOME=$W/home"
expect "c_env: TMPDIR in the work dir" has_line "TMPDIR=$W/tmp"
expect "c_env: deployment target 14.0" has_line "MACOSX_DEPLOYMENT_TARGET=14.0"
for v in CC CFLAGS CPPFLAGS LDFLAGS MAKEFLAGS CPATH LIBRARY_PATH PKG_CONFIG_PATH SDKROOT \
  GOFLAGS GOPROXY; do
  expect "c_env: $v not inherited" lacks_var "$v"
done

envfn go_env "$W" /opt/go/bin /usr/bin/env
expect_code 0 "go_env runs the command"
expect "go_env: PATH is the Go dir then the system dirs" \
  has_line "PATH=/opt/go/bin:/usr/bin:/bin:/usr/sbin:/sbin"
expect "go_env: HOME in the work dir" has_line "HOME=$W/home"
expect "go_env: GOMODCACHE in the work dir" has_line "GOMODCACHE=$W/gomod"
expect "go_env: GOPATH in the work dir" has_line "GOPATH=$W/gopath"
expect "go_env: GOCACHE in the work dir" has_line "GOCACHE=$W/gocache"
expect "go_env: GOFLAGS readonly, trimpath, writable modcache" \
  has_line "GOFLAGS=-mod=readonly -trimpath -modcacherw"
expect "go_env: checksum database" has_line "GOSUMDB=sum.golang.org"
expect "go_env: official proxy" has_line "GOPROXY=https://proxy.golang.org"
expect "go_env: local toolchain only" has_line "GOTOOLCHAIN=local"
expect "go_env: no workspace" has_line "GOWORK=off"
expect "go_env: no go env file" has_line "GOENV=off"
for v in GONOSUMDB GONOSUMCHECK GOPRIVATE GOINSECURE GONOPROXY \
  CC CFLAGS CPPFLAGS LDFLAGS MAKEFLAGS CPATH LIBRARY_PATH PKG_CONFIG_PATH SDKROOT; do
  expect "go_env: $v not inherited" lacks_var "$v"
done
expect "go_env: hostile values gone" sh -c '! printf %s "$1" | grep -q evil' _ "$OUT"

# --- clone_pinned ignores the caller's git config ---------------------------
# A local repo with tag v1, cloned through a test lock file, while the
# caller's global git config sets a hook and rewrites the URL to another repo.
GSRC="$ROOT/gitsrc"; GEVIL="$ROOT/gitevil"
for r in "$GSRC" "$GEVIL"; do
  mkdir "$r"; git -C "$r" init -q
  printf '%s\n' "$r" > "$r/f"; git -C "$r" add f
  git -C "$r" -c user.name=t -c user.email=t@t commit -q -m t
  git -C "$r" tag v1
done
GPIN="$(git -C "$GSRC" rev-parse HEAD)"
printf 'git wireguard-tools v1 %s file://%s\n' "$GPIN" "$GSRC" > "$ROOT/git.lock"
mkdir "$ROOT/hooks"
printf '#!/bin/sh\ntouch "%s"\n' "$ROOT/hook-ran" > "$ROOT/hooks/post-checkout"
chmod 755 "$ROOT/hooks/post-checkout"
printf '[core]\n\thooksPath = %s\n[url "file://%s"]\n\tinsteadOf = file://%s\n' \
  "$ROOT/hooks" "$GEVIL" "$GSRC" > "$ROOT/hostile.gitconfig"
expect "hostile git config does run the hook and rewrite the URL" sh -c '
  GIT_CONFIG_GLOBAL="$1" git clone -q "file://$2" "$3/probe" 2>/dev/null &&
  [ -e "$3/hook-ran" ] && grep -q gitevil "$3/probe/f"' _ "$ROOT/hostile.gitconfig" "$GSRC" "$ROOT"
rm -rf "$ROOT/probe" "$ROOT/hook-ran"
OUT="$(GIT_CONFIG_GLOBAL="$ROOT/hostile.gitconfig" /bin/bash -c \
  '. "$1"; LOCK="$2"; clone_pinned wireguard-tools "$3"' _ "$SCRIPT" "$ROOT/git.lock" "$ROOT/clone" 2>&1)"
CODE=$?
expect_code 0 "clone_pinned: pinned clone ok under a hostile global git config"
expect "clone_pinned: URL not rewritten by the caller's config" grep -q gitsrc "$ROOT/clone/f"
expect "clone_pinned: caller's hooks not run" [ ! -e "$ROOT/hook-ran" ]

# --- GNU mirror fallback ----------------------------------------------------
fn gnu_mirror_url https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz
expect "gnu_mirror_url: tarball on ftpmirror.gnu.org" \
  [ "$CODE:$OUT" = "0:https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz" ]
fn gnu_mirror_url https://ftp.gnu.org/gnu/bash/bash-5.3-patches/bash53-001
expect "gnu_mirror_url: patch on ftpmirror.gnu.org" \
  [ "$CODE:$OUT" = "0:https://ftpmirror.gnu.org/bash/bash-5.3-patches/bash53-001" ]
fn gnu_mirror_url https://git.zx2c4.com/wireguard-tools
expect_fail "gnu_mirror_url: no mirror outside ftp.gnu.org/gnu/"
fn gnu_mirror_url https://ftp.gnu.org/gnu.evil/x
expect_fail "gnu_mirror_url: no mirror for a look-alike path"

# fetch_gnu with a stub fetch that logs each URL and fails on the given ones.
fetch_stub() { # fetch_stub FAILING-URLS URL DEST
  OUT="$(/bin/bash -c '. "$1"; fails="$2"
    fetch() { echo "GET $1"; case " $fails " in *" $1 "*) return 1 ;; esac; printf x > "$2"; }
    fetch_gnu "$3" "$4"' _ "$SCRIPT" "$@" 2>&1)"
  CODE=$?
}
U=https://ftp.gnu.org/gnu/bash/bash-5.3.tar.gz
M=https://ftpmirror.gnu.org/bash/bash-5.3.tar.gz
fetch_stub "" "$U" "$ROOT/g1"
expect_code 0 "fetch_gnu: primary ok -> 0"
expect "fetch_gnu: primary ok, mirror not tried" [ "$(printf '%s\n' "$OUT" | grep -c '^GET ')" = 1 ]
fetch_stub "$U" "$U" "$ROOT/g2"
expect_code 0 "fetch_gnu: primary down, mirror ok -> 0"
expect "fetch_gnu: mirror tried after primary" \
  [ "$(printf '%s\n' "$OUT" | grep '^GET ' | tr '\n' ' ')" = "GET $U GET $M " ]
fetch_stub "$U $M" "$U" "$ROOT/g3"
expect_fail "fetch_gnu: both down -> failure"
fetch_stub "https://example.org/x" "https://example.org/x" "$ROOT/g4"
expect_fail "fetch_gnu: no mirror for another host -> failure"
expect "fetch_gnu: other host tried once" [ "$(printf '%s\n' "$OUT" | grep -c '^GET ')" = 1 ]

# --- work dir cleanup -------------------------------------------------------
# Go leaves its module cache read-only; the EXIT cleanup must still remove
# the work dir and keep the script's own exit status.
cleanup_run() { # cleanup_run DIR BODY: arm the cleanup on DIR, then run BODY
  OUT="$(/bin/bash -c 'set -euo pipefail; . "$1"; arm_cleanup "$2"; eval "$3"' \
    _ "$SCRIPT" "$1" "$2" 2>&1)"
  CODE=$?
}
ro_tree() { # ro_tree DIR: a work dir holding a read-only tree, like the Go modcache
  mkdir -p "$1/gomod/mod@v1/sub"
  printf 'x\n' > "$1/gomod/mod@v1/sub/f.go"
  chmod -R a-w "$1/gomod"
}
ro_tree "$ROOT/c1"
cleanup_run "$ROOT/c1" 'true'
expect_code 0 "cleanup: success stays 0 with a read-only tree in the work dir"
expect "cleanup: read-only work dir removed" [ ! -e "$ROOT/c1" ]
ro_tree "$ROOT/c2"
cleanup_run "$ROOT/c2" 'exit 3'
expect_code 3 "cleanup: exit 3 stays 3"
expect "cleanup: work dir removed after a failure" [ ! -e "$ROOT/c2" ]
ro_tree "$ROOT/c3"
cleanup_run "$ROOT/c3" 'false'
expect_code 1 "cleanup: a failed command under set -e stays 1"
expect "cleanup: work dir removed after set -e" [ ! -e "$ROOT/c3" ]
mkdir "$ROOT/c4" "$ROOT/c4-keep"
printf 'keep\n' > "$ROOT/c4-keep/f"
chmod a-w "$ROOT/c4-keep/f"
ln -s "$ROOT/c4-keep" "$ROOT/c4/link"
cleanup_run "$ROOT/c4" 'true'
expect_code 0 "cleanup: work dir with a symlink -> 0"
expect "cleanup: symlink target not followed" sh -c '[ -f "$1/f" ] && [ ! -w "$1/f" ]' _ "$ROOT/c4-keep"
chmod u+w "$ROOT/c4-keep/f"
mkdir "$ROOT/c5 it's"
cleanup_run "$ROOT/c5 it's" 'true'
expect_code 0 "cleanup: work dir name with a quote and a space -> 0"
expect "cleanup: work dir with a quote removed" [ ! -e "$ROOT/c5 it's" ]

# --- Go licences -------------------------------------------------------------
# wireguard-go embeds the Go runtime and standard library and the modules it
# links (golang.org/x/*): their licences ship with it. The modules come from
# the binary's own build info (`go version -m`), never from a list kept here.
VM="$ROOT/vm.txt"
printf 'wireguard-go: go1.26.12\n\tpath\tgolang.zx2c4.com/wireguard\n\tmod\tgolang.zx2c4.com/wireguard\t(devel)\t\n\tdep\tgolang.org/x/crypto\tv0.37.0\th1:kJNSjF/Xp7kU0iB2Z+9viTPMW4EqqsrywMXLJOOsXSE=\n\tdep\tgolang.org/x/net\tv0.39.0\th1:ZCu7HMWDxpXpaiKdhzIfaltL9Lp31x/3fCP11bc6/fY=\n\tdep\tgolang.org/x/sys\tv0.32.0\th1:s77OFDvIQeibCmezSnk/q6iAfkdiQaJi4VzroCFrN20=\n\tbuild\t-trimpath=true\n' > "$VM"
deps_run() { # deps_run FILE: go_deps on FILE
  OUT="$(/bin/bash -c 'set -euo pipefail; . "$1"; go_deps < "$2"' _ "$SCRIPT" "$1" 2>&1)"
  CODE=$?
}
deps_run "$VM"
expect_code 0 "go_deps reads go version -m"
expect "go_deps lists the dep lines, path and version" \
  [ "$OUT" = "$(printf 'golang.org/x/crypto v0.37.0\ngolang.org/x/net v0.39.0\ngolang.org/x/sys v0.32.0')" ]
printf '\tdep\tgolang.org/x/crypto\tv0.37.0\th1:x\n\t=>\t/tmp/fork\t(devel)\t\n' > "$ROOT/vm-replace.txt"
deps_run "$ROOT/vm-replace.txt"
expect_fail "go_deps refuses a replaced module"
printf 'wireguard-go: go1.26.12\n\tpath\tx\n' > "$ROOT/vm-nodeps.txt"
deps_run "$ROOT/vm-nodeps.txt"
expect_fail "go_deps refuses build info without any module"
printf '\tdep\tgolang.org/x/../../etc\tv1.0.0\th1:x\n' > "$ROOT/vm-bad.txt"
deps_run "$ROOT/vm-bad.txt"
expect_fail "go_deps refuses a module path with .."

fn go_license_name golang.org/x/crypto
expect "go_license_name: golang.org/x/crypto" [ "$OUT" = go-module-golang.org_x_crypto-LICENSE ]

# A fake Go toolchain: GOROOT with its LICENSE, a module cache, and a go
# command answering version -m and mod download -json as the real one does.
FG="$ROOT/fakego"
mkdir -p "$FG/root/bin" "$FG/mod/golang.org/x/crypto@v0.37.0" "$FG/mod/golang.org/x/net@v0.39.0" "$FG/mod/golang.org/x/sys@v0.32.0"
printf 'Go licence\n' > "$FG/root/LICENSE"
printf 'x/crypto licence\n' > "$FG/mod/golang.org/x/crypto@v0.37.0/LICENSE"
printf 'x/net licence\n' > "$FG/mod/golang.org/x/net@v0.39.0/LICENSE"
printf 'x/sys licence\n' > "$FG/mod/golang.org/x/sys@v0.32.0/LICENSE"
{
  printf '#!/bin/sh\n'
  printf 'case "$1 $2" in\n'
  printf '  "version -m") cat "%s" ;;\n' "$VM"
  printf '  "mod download") p="${4%%@*}"; v="${4#*@}"\n'
  printf '    printf '"'"'{\\n\\t"Path": "%%s",\\n\\t"Version": "%%s",\\n\\t"Dir": "%%s"\\n}\\n'"'"' "$p" "$v" "%s/mod/$p@$v" ;;\n' "$FG"
  printf '  *) exit 1 ;;\n'
  printf 'esac\n'
} > "$FG/root/bin/go"
chmod 755 "$FG/root/bin/go"
licenses_run() { # licenses_run DEST SOURCES
  OUT="$(/bin/bash -c 'set -euo pipefail; . "$1"; collect_go_licenses "$2" "$3/root/bin" "$3/root" "$2" "$2/wireguard-go" "$4" "$5"' \
    _ "$SCRIPT" "$ROOT/lw" "$FG" "$1" "$2" 2>&1)"
  CODE=$?
}
mkdir -p "$ROOT/lw/home" "$ROOT/lw/tmp"; : > "$ROOT/lw/wireguard-go"
expect "fake go answers mod download" sh -c '"$1" mod download -json golang.org/x/net@v0.39.0 | grep -q "\"Dir\": \"$2/mod/golang.org/x/net@v0.39.0\""' _ "$FG/root/bin/go" "$FG"
: > "$ROOT/lw-sources.txt"
licenses_run "$ROOT/lic1" "$ROOT/lw-sources.txt"
expect_code 0 "collect_go_licenses with every licence present"
expect "Go licence copied as go-LICENSE" cmp -s "$FG/root/LICENSE" "$ROOT/lic1/go-LICENSE"
expect "x/crypto licence copied" cmp -s "$FG/mod/golang.org/x/crypto@v0.37.0/LICENSE" "$ROOT/lic1/go-module-golang.org_x_crypto-LICENSE"
expect "x/net licence copied" cmp -s "$FG/mod/golang.org/x/net@v0.39.0/LICENSE" "$ROOT/lic1/go-module-golang.org_x_net-LICENSE"
expect "x/sys licence copied" cmp -s "$FG/mod/golang.org/x/sys@v0.32.0/LICENSE" "$ROOT/lic1/go-module-golang.org_x_sys-LICENSE"
expect "only the four Go licences" [ "$(ls "$ROOT/lic1" | tr '\n' ' ')" = "go-LICENSE go-module-golang.org_x_crypto-LICENSE go-module-golang.org_x_net-LICENSE go-module-golang.org_x_sys-LICENSE " ]
expect "SOURCES.txt lists each module and its licence file" [ "$(grep '^go-module ' "$ROOT/lw-sources.txt")" = "$(printf 'go-module golang.org/x/crypto v0.37.0 go-module-golang.org_x_crypto-LICENSE\ngo-module golang.org/x/net v0.39.0 go-module-golang.org_x_net-LICENSE\ngo-module golang.org/x/sys v0.32.0 go-module-golang.org_x_sys-LICENSE')" ]
rm "$FG/mod/golang.org/x/net@v0.39.0/LICENSE"
licenses_run "$ROOT/lic2" "$ROOT/lw-sources2.txt"
expect_fail "collect_go_licenses fails when a module has no licence"
expect "  and names the module" sh -c 'printf %s "$1" | grep -q golang.org/x/net' _ "$OUT"
printf 'x/net licence\n' > "$FG/mod/golang.org/x/net@v0.39.0/LICENSE"
mv "$FG/root/LICENSE" "$FG/root/LICENSE.off"
licenses_run "$ROOT/lic3" "$ROOT/lw-sources3.txt"
expect_fail "collect_go_licenses fails without the Go licence"
mv "$FG/root/LICENSE.off" "$FG/root/LICENSE"
rm "$FG/mod/golang.org/x/sys@v0.32.0/LICENSE"
ln -s /etc/hosts "$FG/mod/golang.org/x/sys@v0.32.0/LICENSE"
licenses_run "$ROOT/lic4" "$ROOT/lw-sources4.txt"
expect_fail "collect_go_licenses refuses a licence that is a symlink"

# --- command line -----------------------------------------------------------
cli
expect_code 2 "no argument -> 2"
cli --skip-go
expect_code 2 "--skip-go without OUT_DIR -> 2"
cli --bogus "$ROOT/o"
expect_code 2 "unknown option -> 2"
cli "$ROOT/o1" "$ROOT/o2"
expect_code 2 "two OUT_DIRs -> 2"

mkdir "$ROOT/full"
printf x > "$ROOT/full/old"
cli --skip-go "$ROOT/full"
expect_fail "non-empty OUT_DIR refused"
expect "non-empty OUT_DIR left untouched" [ "$(ls -A "$ROOT/full")" = old ]

# Without go on PATH and without --skip-go: stop before any download.
OUT="$(env PATH=/usr/bin:/bin /bin/bash "$SCRIPT" "$ROOT/nogo" 2>&1)"; CODE=$?
expect_fail "no go on PATH -> failure"
expect "no go on PATH: message names Go and --skip-go" \
  sh -c 'printf %s "$1" | grep -q "Go" && printf %s "$1" | grep -q -- "--skip-go"' _ "$OUT"
expect "no go on PATH: OUT_DIR not created" [ ! -e "$ROOT/nogo" ]

echo
if [ "$FAILS" -ne 0 ]; then echo "$FAILS FAILED"; exit 1; fi
echo "ALL OK"

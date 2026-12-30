#!/bin/bash
# Builds the command-line tools bundled in WG-Multi from the pinned official
# sources listed in tools.lock: bash 5.3 with its official patches, wg and
# wg-quick (wireguard-tools) and wireguard-go.
#
# Usage: build-tools.sh [--skip-go] OUT_DIR
#   OUT_DIR    new or empty directory; receives bash, wg, wg-quick,
#              wireguard-go, SOURCES.txt and licenses/ (the licences of the
#              Go toolchain and modules built into wireguard-go).
#   --skip-go  build everything except wireguard-go (local use without Go;
#              release builds never pass it).
#
# Every download is checked against tools.lock (sha256 or commit) before it
# is extracted or built; any mismatch stops the build. All work happens in a
# fresh temporary directory, never in the repository. Runs as a normal user
# and needs the Command Line Tools (cc, make, patch, otool, codesign), curl,
# git, and Go for wireguard-go. The builds run in a clean environment (see
# c_env and go_env); Go modules are fetched into a fresh cache and verified.
#
# The functions can be sourced on their own (the build runs only when the
# file is executed), which the offline tests use.
#
# Exit codes: 0 ok, 1 failure, 2 usage.
# Must stay compatible with the system bash 3.2.
set -euo pipefail
export LC_ALL=C

HERE="$(cd -P "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
LOCK="$HERE/tools.lock"
HEX64='^[0-9a-f]{64}$'
HEX40='^[0-9a-f]{40}$'
URL_RE='^https://[A-Za-z0-9._/-]+$'
VERSION_RE='^[A-Za-z0-9._-]+$'

die() { printf 'build-tools: %s\n' "$*" >&2; exit 1; }
warn() { printf 'build-tools: %s\n' "$*" >&2; }
say() { printf '==> %s\n' "$*"; }
usage() { printf 'usage: build-tools.sh [--skip-go] OUT_DIR\n' >&2; exit 2; }

# --- tools.lock -------------------------------------------------------------

# lock_lines FILE: the entries of FILE, without comments and blank lines.
lock_lines() {
  grep -v -e '^[[:space:]]*#' -e '^[[:space:]]*$' "$1" || true
}

# lock_check FILE: succeeds if FILE is a well-formed lock file with exactly
# one bash tarball, one wireguard-tools and one wireguard-go entry, and bash
# patches numbered 001, 002, ... in order, at least one.
lock_check() {
  local file="$1" kind name ver pin url mirror extra
  local tarballs=0 patches=0 tools=0 gos=0 bad=0 want
  [ -f "$file" ] || { warn "lock file not found: $file"; return 1; }
  while read -r kind name ver pin url mirror extra; do
    if [ -n "$extra" ] || [ -z "$url" ] || [[ ! "$url" =~ $URL_RE ]] \
      || [[ ! "$ver" =~ $VERSION_RE ]]; then
      warn "malformed lock entry: $kind $name $ver"; bad=1; continue
    fi
    case "$kind" in
      tarball|patch)
        if [ "$name" != bash ] || [ -n "$mirror" ] || [[ ! "$pin" =~ $HEX64 ]]; then
          warn "malformed $kind entry: $name $ver"; bad=1; continue
        fi
        if [ "$kind" = tarball ]; then
          tarballs=$((tarballs + 1))
        else
          patches=$((patches + 1))
          want="$(printf '%03d' "$patches")"
          [ "$ver" = "$want" ] || { warn "bash patch $ver out of order (want $want)"; bad=1; }
        fi
        ;;
      git)
        if [[ ! "$pin" =~ $HEX40 ]] || { [ -n "$mirror" ] && [[ ! "$mirror" =~ $URL_RE ]]; }; then
          warn "malformed git entry: $name $ver"; bad=1; continue
        fi
        case "$name" in
          wireguard-tools) tools=$((tools + 1)) ;;
          wireguard-go) gos=$((gos + 1)) ;;
          *) warn "unknown git source: $name"; bad=1 ;;
        esac
        ;;
      *) warn "unknown lock entry kind: $kind"; bad=1 ;;
    esac
  done <<EOF
$(lock_lines "$file")
EOF
  [ "$tarballs" = 1 ] || { warn "want exactly one bash tarball, found $tarballs"; bad=1; }
  [ "$patches" -ge 1 ] || { warn "want at least one bash patch (001), found none"; bad=1; }
  [ "$tools" = 1 ] || { warn "want exactly one wireguard-tools entry, found $tools"; bad=1; }
  [ "$gos" = 1 ] || { warn "want exactly one wireguard-go entry, found $gos"; bad=1; }
  return "$bad"
}

# lock_get FILE KIND NAME: VERSION PIN URL [MIRROR] of the single entry.
lock_get() {
  lock_lines "$1" | awk -v k="$2" -v n="$3" '$1==k && $2==n {print $3, $4, $5, $6}'
}

# --- verification -----------------------------------------------------------

# verify_sha256 FILE SHA256: succeeds only if FILE is a regular file whose
# sha256 is SHA256.
verify_sha256() {
  local file="$1" want="$2" got
  [[ "$want" =~ $HEX64 ]] || { warn "invalid expected sha256: [$want]"; return 1; }
  if [ ! -f "$file" ] || [ -L "$file" ]; then warn "not a regular file: $file"; return 1; fi
  got="$(/usr/bin/shasum -a 256 "$file" | cut -d' ' -f1)" || { warn "cannot hash $file"; return 1; }
  if [ "$got" != "$want" ]; then
    warn "sha256 mismatch for $file"
    warn "  expected $want"
    warn "  got      $got"
    return 1
  fi
}

# git_clean ARGS...: git without the caller's global or system config (URL
# rewrites, hooks, credential helpers, ...) and without prompts.
git_clean() {
  GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 \
    git -c core.hooksPath=/dev/null "$@"
}

# verify_commit DIR COMMIT: succeeds only if the checkout in DIR is at the
# full commit id COMMIT.
verify_commit() {
  local dir="$1" want="$2" got
  [[ "$want" =~ $HEX40 ]] || { warn "invalid expected commit: [$want]"; return 1; }
  got="$(git_clean -C "$dir" rev-parse --verify 'HEAD^{commit}' 2>/dev/null)" \
    || { warn "no git checkout in $dir"; return 1; }
  if [ "$got" != "$want" ]; then
    warn "commit mismatch in $dir"
    warn "  expected $want"
    warn "  got      $got"
    return 1
  fi
}

# dep_allowed PATH: succeeds only for a library path under /usr/lib/ or
# /System/Library/ (the sealed system volume). The rest of /System is refused:
# it holds /System/Volumes/Data, the writable data volume.
dep_allowed() {
  case "$1" in
    *..*) return 1 ;;
    /usr/lib/*|/System/Library/*) return 0 ;;
    *) return 1 ;;
  esac
}

# check_deps FILE: succeeds only if FILE is Mach-O and every library it
# loads, in every architecture, passes dep_allowed.
check_deps() {
  local file="$1" out line dep deps=0 bad=0
  [ -f "$file" ] || { warn "not a file: $file"; return 1; }
  out="$(otool -L -arch all "$file" 2>&1)" || { warn "otool failed on $file"; return 1; }
  while IFS= read -r line; do
    case "$line" in
      "	"*) ;;          # a dependency line starts with a tab
      *) continue ;;    # the file name and architecture headers
    esac
    dep="${line#	}"
    dep="${dep% (*}"
    deps=$((deps + 1))
    dep_allowed "$dep" \
      || { warn "$file: dependency outside /usr/lib and /System/Library: $dep"; bad=1; }
  done <<EOF
$out
EOF
  [ "$deps" -gt 0 ] || { warn "$file: not a Mach-O binary"; return 1; }
  return "$bad"
}

# --- Go licences -------------------------------------------------------------
# wireguard-go is a static Go binary: it embeds the Go runtime and standard
# library and the modules it links (golang.org/x/*, BSD-3-Clause), whose
# notices must ship with it. The modules are read from the binary's own build
# info (go version -m): exactly what was linked for macOS, not every module of
# go.mod (which also lists Windows and gVisor modules never built in).

MODPATH_RE='^[A-Za-z0-9][A-Za-z0-9._~/-]*$'
MODVER_RE='^v[0-9][A-Za-z0-9.+-]*$'

# go_deps: from `go version -m` output on stdin, "PATH VERSION" per linked
# module. Fails on a replaced module, an unexpected path or no module at all.
go_deps() {
  local line kind path ver rest n=0
  while IFS= read -r line; do
    IFS=$'\t' read -r kind path ver rest <<< "$line"
    case "$kind" in
      dep)
        if [[ ! "$path" =~ $MODPATH_RE ]] || [[ "$path" == *..* ]] || [[ ! "$ver" =~ $MODVER_RE ]]; then
          warn "unexpected module in build info: [$path] [$ver]"; return 1
        fi
        printf '%s %s\n' "$path" "$ver"
        n=$((n + 1))
        ;;
      "=>") warn "replaced module in build info: $line"; return 1 ;;
    esac
  done
  [ "$n" -gt 0 ] || { warn "no module in build info"; return 1; }
}

# go_license_name PATH: the file name of a module's licence in licenses/.
go_license_name() {
  printf 'go-module-%s-LICENSE\n' "${1//\//_}"
}

# module_license DIR: the licence file at the root of a module, a regular
# file (never a link).
module_license() {
  local f
  for f in LICENSE LICENSE.txt LICENSE.md COPYING; do
    if [ -L "$1/$f" ]; then warn "licence is a symlink: $1/$f"; return 1; fi
    if [ -f "$1/$f" ]; then printf '%s\n' "$1/$f"; return 0; fi
  done
  return 1
}

# collect_go_licenses WORK GODIR GOROOT MODDIR BINARY DEST SOURCES: copy the
# Go licence (GOROOT/LICENSE) as DEST/go-LICENSE and the licence of every
# module linked into BINARY as DEST/go-module-PATH-LICENSE, each module
# found in the module cache by go mod download (run in MODDIR, the module
# that was built); one "go-module PATH VERSION FILE" line per module goes to
# SOURCES. Fails if any licence is missing.
collect_go_licenses() {
  local work="$1" godir="$2" goroot="$3" moddir="$4" bin="$5" dest="$6" sources="$7"
  local info deps path ver json dir lic name
  mkdir -p "$dest"
  if [ ! -f "$goroot/LICENSE" ] || [ -L "$goroot/LICENSE" ]; then
    warn "no Go licence at $goroot/LICENSE"; return 1
  fi
  cp "$goroot/LICENSE" "$dest/go-LICENSE"
  info="$(go_env "$work" "$godir" go version -m "$bin")" || { warn "cannot read the build info of $bin"; return 1; }
  deps="$(go_deps <<< "$info")" || return 1
  while read -r path ver; do
    json="$(cd "$moddir" && go_env "$work" "$godir" go mod download -json "$path@$ver")" \
      || { warn "cannot locate module $path $ver"; return 1; }
    dir="$(printf '%s\n' "$json" | sed -n 's/^[[:space:]]*"Dir": "\(.*\)",\{0,1\}$/\1/p')"
    if [ -z "$dir" ] || [ ! -d "$dir" ]; then warn "no directory for module $path $ver"; return 1; fi
    lic="$(module_license "$dir")" || { warn "no licence file in module $path $ver ($dir)"; return 1; }
    name="$(go_license_name "$path")"
    cp "$lic" "$dest/$name"
    printf 'go-module %s %s %s\n' "$path" "$ver" "$name" >> "$sources"
  done <<EOF
$deps
EOF
}

# --- build environments -----------------------------------------------------
# The builds start from an empty environment, so nothing inherited from the
# caller (CC, CFLAGS, LDFLAGS, MAKEFLAGS, CPATH, GOFLAGS, GOPROXY, ...)
# reaches them.
SYS_PATH="/usr/bin:/bin:/usr/sbin:/sbin"

# c_env WORK CMD...: run CMD for the C builds, with the system PATH only.
c_env() {
  local work="$1"; shift
  env -i PATH="$SYS_PATH" HOME="$work/home" TMPDIR="$work/tmp" LC_ALL=C \
    MACOSX_DEPLOYMENT_TARGET=14.0 "$@"
}

# go_env WORK GODIR CMD...: run CMD for the Go build. GODIR (the bin
# directory of the Go toolchain) comes first on PATH. Module and build
# caches are fresh in WORK, so nothing cached by an earlier build is
# trusted; modules come from the official proxy and are checked against
# go.sum and the checksum database; go.mod is never rewritten; the local
# toolchain is used as is, never a downloaded one; go env files and
# workspaces are ignored. -modcacherw keeps the module cache removable.
go_env() {
  local work="$1" godir="$2"; shift 2
  env -i PATH="$godir:$SYS_PATH" HOME="$work/home" TMPDIR="$work/tmp" LC_ALL=C \
    MACOSX_DEPLOYMENT_TARGET=14.0 \
    GOENV=off GOWORK=off GOTOOLCHAIN=local \
    GOMODCACHE="$work/gomod" GOPATH="$work/gopath" GOCACHE="$work/gocache" \
    GOFLAGS="-mod=readonly -trimpath -modcacherw" \
    GOPROXY=https://proxy.golang.org GOSUMDB=sum.golang.org \
    "$@"
}

# --- work dir cleanup -------------------------------------------------------

# The work dir removed on exit; set by arm_cleanup, read by the EXIT trap.
WGM_WORK=""

# cleanup_work: remove WGM_WORK, read-only parts included (the Go module
# cache). chmod -R does not follow symlinks (-P is the default). A cleanup
# failure is only reported: it never changes the exit status.
cleanup_work() {
  [ -n "$WGM_WORK" ] && [ -d "$WGM_WORK" ] || return 0
  chmod -R u+w "$WGM_WORK" 2>/dev/null || true
  rm -rf "$WGM_WORK" 2>/dev/null || warn "cannot remove work dir: $WGM_WORK"
  return 0
}

# arm_cleanup DIR: remove DIR on exit and keep the exit status the script
# had. The trap text is fixed; DIR is only read from WGM_WORK.
arm_cleanup() {
  WGM_WORK="$1"
  trap 'wgm_status=$?; cleanup_work; exit "$wgm_status"' EXIT
}

# --- build ------------------------------------------------------------------

# fetch URL DEST: download over https only (redirects included: --proto also
# limits them). A mirror that does not answer is given up after 30 s.
fetch() {
  curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 30 --retry 3 -o "$2" "$1"
}

# gnu_mirror_url URL: the ftpmirror.gnu.org URL of a https://ftp.gnu.org/gnu/
# URL; fails for any other URL.
gnu_mirror_url() {
  case "$1" in
    https://ftp.gnu.org/gnu/?*) printf 'https://ftpmirror.gnu.org/%s\n' "${1#https://ftp.gnu.org/gnu/}" ;;
    *) return 1 ;;
  esac
}

# fetch_gnu URL DEST: fetch URL, else its ftpmirror.gnu.org copy. The caller
# checks the sha256 pinned in tools.lock either way.
fetch_gnu() {
  local mirror
  fetch "$1" "$2" && return 0
  mirror="$(gnu_mirror_url "$1")" || return 1
  warn "download failed from $1, trying $mirror"
  rm -f "$2"
  fetch "$mirror" "$2"
}

# logged LOG CMD...: run CMD with its output in LOG; show the end on failure.
logged() {
  local log="$1"; shift
  if ! "$@" > "$log" 2>&1; then
    tail -n 40 "$log" >&2
    die "command failed: $* (log: $log)"
  fi
}

# clone_pinned NAME DEST: shallow clone of the pinned tag, from the URL or
# else the mirror, checked against the pinned commit. Prints the URL used.
clone_pinned() {
  local name="$1" dest="$2" tag pin url mirror u
  read -r tag pin url mirror <<EOF
$(lock_get "$LOCK" git "$name")
EOF
  for u in "$url" $mirror; do
    rm -rf "$dest"
    if git_clean -c advice.detachedHead=false \
      clone -q --depth 1 --branch "$tag" "$u" "$dest" >&2; then
      verify_commit "$dest" "$pin" >&2 || die "$name $tag from $u is not the pinned commit"
      printf '%s\n' "$u"
      return 0
    fi
    warn "clone of $name failed from $u"
  done
  die "cannot fetch $name $tag"
}

main() {
  local skip_go=0 out="" arg
  for arg in "$@"; do
    case "$arg" in
      --skip-go) skip_go=1 ;;
      -*) usage ;;
      *) [ -z "$out" ] || usage; out="$arg" ;;
    esac
  done
  [ -n "$out" ] || usage

  if [ "$skip_go" = 0 ] && ! command -v go >/dev/null 2>&1; then
    die "Go is required to build wireguard-go but 'go' is not on PATH; install Go, or pass --skip-go to build the other tools only"
  fi
  local t
  for t in curl git cc make patch tar otool codesign; do
    command -v "$t" >/dev/null 2>&1 || die "missing tool: $t"
  done
  if [ -e "$out" ] || [ -L "$out" ]; then
    [ -d "$out" ] && [ ! -L "$out" ] || die "OUT_DIR is not a directory: $out"
    [ -z "$(ls -A "$out")" ] || die "OUT_DIR is not empty: $out"
  fi
  lock_check "$LOCK" || die "invalid lock file: $LOCK"

  local jobs work dl src stage
  jobs="$(sysctl -n hw.ncpu 2>/dev/null || echo 2)"
  work="$(mktemp -d "${TMPDIR:-/tmp}/wgm-tools.XXXXXX")"
  work="$(cd -P "$work" && pwd -P)"
  arm_cleanup "$work"
  dl="$work/dl"; src="$work/src"; stage="$work/out"
  mkdir "$dl" "$src" "$stage" "$work/home" "$work/tmp"
  local sources="$stage/SOURCES.txt"
  printf '# Sources of the WG-Multi bundled tools, verified by build-tools.sh.\n' > "$sources"

  # Go: resolve the toolchain once; it is then run only through go_env with
  # its own bin directory on PATH.
  local godir="" gover=""
  if [ "$skip_go" = 0 ]; then
    local gobin goroot
    gobin="$(command -v go)"
    case "$gobin" in /*) ;; *) die "go must resolve to an absolute path, got: $gobin" ;; esac
    goroot="$(go_env "$work" /var/empty "$gobin" env GOROOT)" || die "cannot query GOROOT from $gobin"
    case "$goroot" in /*) ;; *) die "unexpected GOROOT: $goroot" ;; esac
    godir="$goroot/bin"
    [ -x "$godir/go" ] || die "no go binary in $godir"
    gover="$(go_env "$work" "$godir" go version)" || die "cannot run $godir/go"
    say "Go toolchain: $gover ($godir)"
  fi

  # bash: download and verify the tarball and every patch, then build.
  local bver bpin burl pver ppin purl npatch=0
  read -r bver bpin burl <<EOF
$(lock_get "$LOCK" tarball bash)
EOF
  say "bash $bver: download and verify"
  fetch_gnu "$burl" "$dl/bash.tar.gz" || die "download failed: $burl"
  verify_sha256 "$dl/bash.tar.gz" "$bpin" || die "bash tarball does not match tools.lock"
  printf 'bash %s %s sha256 %s\n' "$bver" "$burl" "$bpin" >> "$sources"
  while read -r pver ppin purl; do
    [ -n "$pver" ] || continue
    fetch_gnu "$purl" "$dl/patch-$pver" || die "download failed: $purl"
    verify_sha256 "$dl/patch-$pver" "$ppin" || die "bash patch $pver does not match tools.lock"
    printf 'bash-patch %s %s sha256 %s\n' "$pver" "$purl" "$ppin" >> "$sources"
    npatch=$((npatch + 1))
  done <<EOF
$(lock_lines "$LOCK" | awk '$1=="patch" && $2=="bash" {print $3, $4, $5}')
EOF
  printf 'bash patch level %s\n' "$npatch" >> "$sources"

  say "bash $bver: extract, apply $npatch patches, build"
  tar -xzf "$dl/bash.tar.gz" -C "$src"
  local bsrc="$src/bash-$bver"
  [ -d "$bsrc" ] || die "unexpected bash tarball layout"
  local i=1
  while [ "$i" -le "$npatch" ]; do
    pver="$(printf '%03d' "$i")"
    (cd "$bsrc" && patch -p0 -s -i "$dl/patch-$pver") || die "bash patch $pver does not apply"
    i=$((i + 1))
  done
  (cd "$bsrc" && logged "$work/bash-configure.log" c_env "$work" ./configure --disable-nls --without-bash-malloc)
  (cd "$bsrc" && logged "$work/bash-make.log" c_env "$work" make -j"$jobs")
  local got_ver
  got_ver="$("$bsrc/bash" -c 'printf %s "${BASH_VERSINFO[0]}.${BASH_VERSINFO[1]}.${BASH_VERSINFO[2]}"')"
  [ "$got_ver" = "$bver.$npatch" ] || die "built bash reports $got_ver, expected $bver.$npatch"
  cp "$bsrc/bash" "$stage/bash"

  # wireguard-tools: wg and wg-quick (darwin.bash, unchanged).
  local tag pin used
  read -r tag pin _ <<EOF
$(lock_get "$LOCK" git wireguard-tools)
EOF
  say "wireguard-tools $tag: clone and verify"
  used="$(clone_pinned wireguard-tools "$src/wireguard-tools")"
  printf 'wireguard-tools %s %s commit %s\n' "$tag" "$used" "$pin" >> "$sources"
  say "wireguard-tools $tag: build wg"
  logged "$work/wg-make.log" c_env "$work" make -C "$src/wireguard-tools/src" wg
  cp "$src/wireguard-tools/src/wg" "$stage/wg"
  cp "$src/wireguard-tools/src/wg-quick/darwin.bash" "$stage/wg-quick"

  # wireguard-go.
  local bins="bash wg"
  if [ "$skip_go" = 1 ]; then
    say "--skip-go: wireguard-go NOT built; OUT_DIR is incomplete and unfit for a release"
    printf 'wireguard-go not built (--skip-go)\n' >> "$sources"
  else
    read -r tag pin _ <<EOF
$(lock_get "$LOCK" git wireguard-go)
EOF
    say "wireguard-go $tag: clone and verify"
    used="$(clone_pinned wireguard-go "$src/wireguard-go")"
    printf 'wireguard-go %s %s commit %s\n' "$tag" "$used" "$pin" >> "$sources"
    printf 'go-toolchain %s\n' "$gover" >> "$sources"
    say "wireguard-go $tag: download and verify modules"
    (cd "$src/wireguard-go" && logged "$work/go-mod-download.log" go_env "$work" "$godir" go mod download)
    (cd "$src/wireguard-go" && logged "$work/go-mod-verify.log" go_env "$work" "$godir" go mod verify)
    say "go mod verify: $(cat "$work/go-mod-verify.log")"
    say "wireguard-go $tag: build"
    logged "$work/wireguard-go-make.log" go_env "$work" "$godir" make -C "$src/wireguard-go"
    cp "$src/wireguard-go/wireguard-go" "$stage/wireguard-go"
    bins="$bins wireguard-go"
    say "wireguard-go $tag: collect the Go licences"
    collect_go_licenses "$work" "$godir" "$goroot" "$src/wireguard-go" "$stage/wireguard-go" \
      "$stage/licenses" "$sources" || die "a Go licence is missing (see above)"
    chmod 755 "$stage/licenses"
    chmod 644 "$stage/licenses"/*
  fi

  local b msg
  for b in $bins; do
    check_deps "$stage/$b" || die "$b links outside /usr/lib and /System/Library"
    msg="$(codesign -s - --force "$stage/$b" 2>&1)" || die "codesign failed: $b: $msg"
    msg="$(codesign -v "$stage/$b" 2>&1)" || die "signature check failed: $b: $msg"
  done
  chmod 755 "$stage"/bash "$stage"/wg "$stage"/wg-quick
  [ "$skip_go" = 1 ] || chmod 755 "$stage/wireguard-go"
  chmod 644 "$sources"

  # Publish only a complete build.
  mkdir -p "$out"
  [ -z "$(ls -A "$out")" ] || die "OUT_DIR is not empty: $out"
  cp -pR "$stage"/* "$out"/
  say "done: $(cd "$out" && ls | tr '\n' ' ')in $out"
}

if [ "${BASH_SOURCE[0]}" = "$0" ]; then
  main "$@"
fi

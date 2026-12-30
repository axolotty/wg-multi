#!/bin/bash -p
# WG-Multi installer.
#
# Usage: install.sh USER SRC_HELPER SRC_TOOLS [APP_VERSION]
# Run as root through an administrator prompt. Copies the helper and the
# bundled tools (bash, wg, wg-quick, wireguard-go) from the app into a
# root-owned tree, prepares the configuration directory and installs the
# sudoers rule that lets USER run the helper's read and up/down commands and
# its Touch ID keyid, challenge and signed commands.
# APP_VERSION (MAJOR.MINOR.PATCH) is the version of the app installing; it is
# kept in the tree as app-version (root-owned, 644). The app compares it with
# its own: files that differ from the installed ones while the app is not
# newer means the app was modified after this install, not updated. For the
# same check, the installer keeps a copy of itself in the tree (install.sh,
# 644), compared like the helper and the tools.
#
# Exit codes: 0 ok, 1 failure, 2 usage or invalid user, 3 untrusted source.
# Must stay compatible with the system bash 3.2.
set -euo pipefail
unset CDPATH GLOBIGNORE
umask 022
export LC_ALL=C
IFS=$' \t\n'
export PATH="/usr/bin:/bin:/usr/sbin:/sbin"

PREFIX="/usr/local"
ETC="/etc"
TEST=0
TRUSTED_UID=0

# Test mode: overrides are honored only for a non-root caller.
if [ "${WGM_TEST:-}" = 1 ] && [ "$EUID" -ne 0 ]; then
  TEST=1
  PREFIX="${WGM_PREFIX:-$PREFIX}"
  ETC="${WGM_ETC:-$ETC}"
  TRUSTED_UID="${WGM_TRUSTED_UID:-$EUID}"
fi

TOOLS="bash wg wg-quick wireguard-go"
USER_RE='^[a-z_][a-z0-9_.-]{0,31}$'
VERSION_RE='^(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})$'
# Characters a path may use inside the sudoers rule without quoting.
PATH_RE='^/[A-Za-z0-9/._-]+$'

die() { # die CODE MESSAGE
  local code="$1"
  shift
  printf 'wg-multi : %s\n' "$*" >&2
  exit "$code"
}

usage() { die 2 "usage : install.sh UTILISATEUR HELPER DOSSIER_OUTILS [VERSION_APP]"; }

own() { # own PATH...: root:wheel, skipped in test mode
  if [ "$TEST" = 0 ]; then /usr/sbin/chown root:wheel "$@"; fi
}

# A source file from the app bundle: a regular file, never a link.
check_source() { # check_source PATH
  if [ -L "$1" ]; then die 3 "fichier non fiable (lien symbolique) : $1"; fi
  [ -f "$1" ] || die 1 "app incomplète, retélécharge-la (manquant : $1)"
  # A second name could point at any file the user can link but not read.
  [ "$(/usr/bin/stat -f '%l' "$1")" = 1 ] || die 3 "fichier non fiable (lien physique) : $1"
}

check_user() {
  [[ $1 =~ $USER_RE ]] && [ "$1" != root ] || die 2 "utilisateur invalide : « $1 »"
  if [ "$TEST" = 0 ]; then
    local uid
    uid="$(/usr/bin/id -u "$1" 2>/dev/null)" || die 2 "utilisateur inconnu : « $1 »"
    [[ $uid =~ ^[0-9]+$ ]] && [ "$uid" -ge 501 ] || die 2 "utilisateur système refusé : « $1 »"
  fi
}

# Same rule as the helper's trust check: the nearest existing directory and
# every parent up to / must be owned by root (or TRUSTED_UID) and not
# writable by group or other. Otherwise the helper would refuse the install,
# and the owner of a parent could swap files under the root chmod/chown.
check_parents() { # check_parents PATH
  local d="$1" st uid mode
  while [ ! -e "$d" ] && [ ! -L "$d" ]; do d="$(/usr/bin/dirname "$d")"; done
  d="$(cd -P "$d" 2>/dev/null && pwd -P)" || die 3 "installation non fiable : dossier illisible pour $1"
  while :; do
    st="$(/usr/bin/stat -f '%u %Lp' "$d" 2>/dev/null)" || die 3 "installation non fiable : impossible de lire $d"
    uid="${st%% *}"
    mode="${st##* }"
    if [ "$uid" != 0 ] && [ "$uid" != "$TRUSTED_UID" ]; then
      die 3 "installation non fiable : $d appartient à l'utilisateur $uid"
    fi
    if [ $((8#$mode & 8#022)) -ne 0 ]; then
      die 3 "installation non fiable : $d est modifiable par le groupe ou les autres (mode $mode)"
    fi
    [ "$d" = / ] && break
    d="$(/usr/bin/dirname "$d")"
  done
}

WORK=""
SUDO_TMP=""
cleanup() {
  if [ -n "$WORK" ]; then /bin/rm -rf "$WORK"; fi
  if [ -n "$SUDO_TMP" ]; then /bin/rm -f "$SUDO_TMP"; fi
}

# Copy one file into the new tree. The source is read with the user's own
# privileges, so swapping it for a link or a hard link to a file the user
# cannot read gains nothing. In test mode the caller is already that user.
INSTALL_USER=""
copy_in() { # copy_in SRC DEST
  if [ "$TEST" = 1 ]; then
    /bin/cat -- "$1" > "$2" || die 1 "copie impossible : $1"
  else
    /usr/bin/sudo -n -u "$INSTALL_USER" -- /bin/cat -- "$1" > "$2" || die 1 "copie impossible : $1"
  fi
  if [ -L "$2" ] || [ ! -f "$2" ]; then die 3 "fichier non fiable : $1"; fi
  /bin/chmod 755 "$2"
}

main() {
  [ $# -eq 3 ] || [ $# -eq 4 ] || usage
  local user="$1" src_helper="$2" src_tools="$3" app_version="${4-}"
  if [ $# -eq 4 ] && [[ ! $app_version =~ $VERSION_RE ]]; then usage; fi
  local lib="$PREFIX/libexec" dest="$PREFIX/libexec/wg-multi"
  local helper="$dest/helper" conf="$ETC/wireguard" sudoers_d="$ETC/sudoers.d"
  local t new

  check_user "$user"
  INSTALL_USER="$user"
  if [ "$TEST" = 0 ] && [ "$EUID" -ne 0 ]; then die 1 "l'installation doit être lancée en root"; fi
  [[ $helper =~ $PATH_RE ]] || die 1 "chemin d'installation non pris en charge : $helper"

  check_source "$src_helper"
  # The script running: "/bin/bash -p PATH ...", as the app calls it.
  check_source "$0"
  if [ -L "$src_tools" ]; then die 3 "dossier non fiable (lien symbolique) : $src_tools"; fi
  [ -d "$src_tools" ] || die 1 "app incomplète, retélécharge-la (manquant : $src_tools)"
  for t in $TOOLS; do check_source "$src_tools/$t"; done

  if [ -L "$conf" ]; then die 3 "dossier non fiable (lien symbolique) : $conf"; fi
  if [ -e "$conf" ] && [ ! -d "$conf" ]; then die 1 "$conf existe et n'est pas un dossier"; fi

  check_parents "$lib"
  check_parents "$sudoers_d"
  check_parents "$ETC"

  trap cleanup EXIT

  # New tree, built next to the final location so the swap is a rename.
  if [ ! -d "$lib" ]; then
    /bin/mkdir -p "$lib" || die 1 "création impossible : $lib"
    own "$lib"
    /bin/chmod 755 "$lib"
  fi
  WORK="$(/usr/bin/mktemp -d "$lib/.wg-multi.XXXXXX")" || die 1 "dossier temporaire impossible à créer"
  new="$WORK/new"
  /bin/mkdir -p "$new/bin" || die 1 "création impossible : $new/bin"
  copy_in "$src_helper" "$new/helper"
  copy_in "$0" "$new/install.sh"
  /bin/chmod 644 "$new/install.sh"
  for t in $TOOLS; do copy_in "$src_tools/$t" "$new/bin/$t"; done
  if [ -n "$app_version" ]; then
    printf '%s\n' "$app_version" > "$new/app-version" || die 1 "création impossible : $new/app-version"
    /bin/chmod 644 "$new/app-version"
    own "$new/app-version"
  fi
  own "$new" "$new/helper" "$new/install.sh" "$new/bin" "$new"/bin/*
  /bin/chmod 755 "$new" "$new/bin"

  # sudoers rule, written where sudo ignores it (name contains a dot) and
  # checked before anything is replaced.
  if [ ! -d "$sudoers_d" ]; then
    /bin/mkdir -p "$sudoers_d" || die 1 "création impossible : $sudoers_d"
    own "$sudoers_d"
    /bin/chmod 755 "$sudoers_d"
  fi
  SUDO_TMP="$(/usr/bin/mktemp "$sudoers_d/.wg-multi.XXXXXX")" || die 1 "fichier temporaire impossible à créer"
  # keyid, challenge and signed are safe without a password: keyid only
  # prints the hash of a public key, and signed only runs an admin command
  # whose request carries a valid Touch ID signature.
  printf '%s ALL=(root) NOPASSWD: %s list, %s status, %s version, %s show *, %s up *, %s down *, %s keyid, %s challenge, %s signed *\n' \
    "$user" "$helper" "$helper" "$helper" "$helper" "$helper" "$helper" "$helper" "$helper" "$helper" > "$SUDO_TMP"
  own "$SUDO_TMP"
  /bin/chmod 440 "$SUDO_TMP"
  /usr/sbin/visudo -c -q -f "$SUDO_TMP" > /dev/null || die 1 "règle sudoers refusée par visudo"

  # Configuration directory: created if missing, contents never touched.
  if [ ! -d "$conf" ]; then
    /bin/mkdir "$conf" || die 1 "création impossible : $conf"
  fi
  own "$conf"
  /bin/chmod 700 "$conf"

  # Swap: the old tree (or a link in its place) is moved aside, never followed.
  if [ -e "$dest" ] || [ -L "$dest" ]; then
    /bin/mv "$dest" "$WORK/old" || die 1 "remplacement impossible : $dest"
  fi
  if ! /bin/mv "$new" "$dest"; then
    if [ -e "$WORK/old" ] || [ -L "$WORK/old" ]; then /bin/mv "$WORK/old" "$dest" || true; fi
    die 1 "remplacement impossible : $dest"
  fi
  /bin/mv "$SUDO_TMP" "$sudoers_d/wg-multi" || die 1 "installation de la règle sudoers impossible"
  SUDO_TMP=""
}

main "$@"

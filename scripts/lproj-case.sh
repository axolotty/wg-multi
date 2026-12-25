# Sourced by build-app.sh (and its test). Xcode's SwiftPM lowercases the
# .lproj folders it copies (zh-Hans.lproj becomes zh-hans.lproj); the Command
# Line Tools keep the case. match_lproj_case gives every .lproj folder under
# BUNDLE the case of the matching code in PLIST's CFBundleLocalizations, so the
# app is the same whatever toolchain built it.
match_lproj_case() { # match_lproj_case BUNDLE PLIST
  local bundle="$1" plist="$2" langs dirs dir name want
  langs="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleLocalizations' "$plist" 2>/dev/null \
    | sed -n 's/^ *\([A-Za-z-]*\)$/\1/p')" || return 1
  [ -n "$langs" ] || return 1
  dirs="$(find "$bundle" -type d -name '*.lproj' -prune)" || return 1
  # The list is read in full before any rename, so find never walks a moved folder.
  printf '%s\n' "$dirs" | while IFS= read -r dir; do
    [ -n "$dir" ] || continue
    name="$(basename "$dir" .lproj)"
    want="$(printf '%s\n' "$langs" | awk -v n="$name" 'tolower($0) == tolower(n) { print; exit }')"
    [ -n "$want" ] && [ "$want" != "$name" ] || continue
    # Two steps: on a case-insensitive volume a direct rename may be a no-op.
    mv "$dir" "$dir.case-$$" && mv "$dir.case-$$" "$(dirname "$dir")/$want.lproj" || exit 1
  done
}

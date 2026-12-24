#!/bin/bash
# Tests for scripts/sign-update.swift with a throwaway key: the signature it
# writes verifies with CryptoKit, and a missing or bad key is refused
# without writing a signature or printing the key.
set -u

HERE="$(cd -P "$(dirname "$0")" && pwd -P)"
SCRIPT="$HERE/../../scripts/sign-update.swift"
FAILS=0
[ -f "$SCRIPT" ] || { echo "FAIL - sign-update.swift not found: $SCRIPT"; exit 1; }

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wgm-sign.XXXXXX")" || exit 1
ROOT="$(cd -P "$ROOT" && pwd -P)"
trap 'rm -rf "$ROOT"' EXIT

ok() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; [ -n "${2:-}" ] && echo "       $2"; FAILS=$((FAILS + 1)); }
expect() { # expect DESC test-args...
  local desc="$1"; shift
  if "$@"; then ok "$desc"; else fail "$desc"; fi
}

OUT=""; CODE=0
sign() { # sign KEY|-unset ARGS...: run the script with WGM_SIGNING_KEY=KEY
  local key="$1"; shift
  if [ "$key" = -unset ]; then
    OUT="$(env -u WGM_SIGNING_KEY swift "$SCRIPT" "$@" 2>&1)"
  else
    OUT="$(WGM_SIGNING_KEY="$key" swift "$SCRIPT" "$@" 2>&1)"
  fi
  CODE=$?
}
expect_code() { # expect_code WANT DESC
  if [ "$CODE" = "$1" ]; then ok "$2"; else fail "$2" "code=$CODE want=$1 out=[$OUT]"; fi
}
no_key_in_output() { # no_key_in_output KEY
  case "$OUT" in *"$1"*) return 1 ;; esac
}

# Throwaway key pair, test only.
cat > "$ROOT/genkey.swift" <<'EOF'
import CryptoKit
let k = Curve25519.Signing.PrivateKey()
print(k.rawRepresentation.base64EncodedString())
print(k.publicKey.rawRepresentation.base64EncodedString())
EOF
KEYS="$(swift "$ROOT/genkey.swift")" || { echo "FAIL - cannot generate a test key"; exit 1; }
PRIV="$(printf '%s\n' "$KEYS" | sed -n 1p)"
PUB="$(printf '%s\n' "$KEYS" | sed -n 2p)"

cat > "$ROOT/verify.swift" <<'EOF'
import CryptoKit
import Foundation
// verify.swift PUBLIC_BASE64 FILE SIG_FILE: exit 0 only if the signature
// in SIG_FILE (base64, one line) is valid for FILE.
let a = CommandLine.arguments
guard a.count == 4,
      let pubData = Data(base64Encoded: a[1]),
      let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData),
      let file = FileManager.default.contents(atPath: a[2]),
      let sigText = try? String(contentsOfFile: a[3], encoding: .utf8),
      sigText.hasSuffix("\n"),
      let sig = Data(base64Encoded: String(sigText.dropLast()))
else { exit(2) }
exit(pub.isValidSignature(sig, for: file) ? 0 : 1)
EOF
verify() { swift "$ROOT/verify.swift" "$@" >/dev/null 2>&1; }

ZIP="$ROOT/WG-Multi-1.2.3.zip"
head -c 70000 /dev/urandom > "$ZIP"

# --- good key ---------------------------------------------------------------
sign "$PRIV" "$ZIP"
expect_code 0 "valid key -> 0"
expect "valid key: ZIP.sig written" [ -f "$ZIP.sig" ]
expect "valid key: signature verifies with the public key" verify "$PUB" "$ZIP" "$ZIP.sig"
expect "valid key: signature file is one base64 line" \
  sh -c '[ "$(wc -l < "$1" | tr -d " ")" = 1 ] && grep -Eq "^[A-Za-z0-9+/]+=*$" "$1"' _ "$ZIP.sig"
expect "valid key: output names the public key" sh -c 'printf %s "$1" | grep -qF -- "$2"' _ "$OUT" "$PUB"
expect "valid key: private key never printed" no_key_in_output "$PRIV"

cp "$ZIP" "$ROOT/tampered.zip"
printf 'x' >> "$ROOT/tampered.zip"
expect "tampered file: signature refused" sh -c '! swift "$1" "$2" "$3" "$4" >/dev/null 2>&1' \
  _ "$ROOT/verify.swift" "$PUB" "$ROOT/tampered.zip" "$ZIP.sig"

# Signing again replaces the old signature.
head -c 1000 /dev/urandom > "$ZIP"
sign "$PRIV" "$ZIP"
expect_code 0 "re-sign -> 0"
expect "re-sign: new signature verifies" verify "$PUB" "$ZIP" "$ZIP.sig"

# --- refusals ---------------------------------------------------------------
refused() { # refused DESC KEY: non-zero, no .sig, key not printed
  local desc="$1" key="$2"
  rm -f "$ZIP.sig"
  sign "$key" "$ZIP"
  if [ "$CODE" != 0 ]; then ok "$desc -> refused"; else fail "$desc -> refused" "out=[$OUT]"; fi
  expect "$desc: no signature written" [ ! -e "$ZIP.sig" ]
  if [ -n "$key" ] && [ "$key" != -unset ]; then
    expect "$desc: key not printed" no_key_in_output "$key"
  fi
}
SHORT="$(head -c 31 /dev/urandom | base64)"
LONG="$(head -c 33 /dev/urandom | base64)"
refused "missing key" -unset
refused "empty key" ""
refused "31-byte key" "$SHORT"
refused "33-byte key" "$LONG"
refused "not base64" "not*base64*at*all*not*base64*at*all*xx"
refused "key with trailing garbage" "$PRIV#"

rm -f "$ZIP.sig"
sign "$PRIV"
expect_code 2 "no ZIP argument -> 2"
sign "$PRIV" "$ZIP" extra
expect_code 2 "extra argument -> 2"
expect "bad usage: no signature written" [ ! -e "$ZIP.sig" ]
sign "$PRIV" "$ROOT/missing.zip"
expect "missing ZIP -> refused" [ "$CODE" != 0 ]
expect "missing ZIP: no signature written" [ ! -e "$ROOT/missing.zip.sig" ]

echo
if [ "$FAILS" -ne 0 ]; then echo "$FAILS FAILED"; exit 1; fi
echo "ALL OK"

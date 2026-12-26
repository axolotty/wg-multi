#!/bin/bash
# Tests for scripts/sign-update.sh (OpenSSL 3, used by the release on Linux)
# with a throwaway key: the signature verifies with CryptoKit (the app's
# check), the public key matches, and bad input is refused without
# writing a signature or printing the key.
set -u

HERE="$(cd -P "$(dirname "$0")" && pwd -P)"
SH="$HERE/../../scripts/sign-update.sh"
FAILS=0

# OpenSSL 3: $OPENSSL, else Homebrew's, else the one on PATH.
if [ -z "${OPENSSL:-}" ]; then
  for c in /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl openssl; do
    if "$c" version 2>/dev/null | grep -q '^OpenSSL 3'; then OPENSSL="$c"; break; fi
  done
fi
if [ -z "${OPENSSL:-}" ]; then
  echo "FAIL - OpenSSL 3 not found (set OPENSSL)"; exit 1
fi
export OPENSSL

ROOT="$(mktemp -d "${TMPDIR:-/tmp}/wgm-signsh.XXXXXX")" || exit 1
trap 'rm -rf "$ROOT"' EXIT

ok() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; [ -n "${2:-}" ] && echo "       $2"; FAILS=$((FAILS + 1)); }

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
let a = CommandLine.arguments
guard a.count == 4,
      let pubData = Data(base64Encoded: a[1]),
      let pub = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData),
      let file = FileManager.default.contents(atPath: a[2]),
      let sigText = try? String(contentsOfFile: a[3], encoding: .utf8),
      let sig = Data(base64Encoded: sigText.trimmingCharacters(in: .whitespacesAndNewlines)),
      pub.isValidSignature(sig, for: file)
else { exit(1) }
EOF

mkdir -p "$ROOT/a"
head -c 300000 /dev/urandom > "$ROOT/a/app.zip"

OUT="$(WGM_SIGNING_KEY="$PRIV" bash "$SH" "$ROOT/a/app.zip" 2>&1)"; CODE=$?
if [ "$CODE" = 0 ]; then ok "signs (exit 0)"; else fail "signs (exit 0)" "code=$CODE out=[$OUT]"; fi
case "$OUT" in *"$PRIV"*) fail "private key not printed" ;; *) ok "private key not printed" ;; esac
if printf '%s\n' "$OUT" | grep -qx "public key: $PUB"; then ok "prints the matching public key"
else fail "prints the matching public key" "out=[$OUT]"; fi
if swift "$ROOT/verify.swift" "$PUB" "$ROOT/a/app.zip" "$ROOT/a/app.zip.sig"; then ok "signature verifies with CryptoKit"
else fail "signature verifies with CryptoKit"; fi
if [ "$(tail -c 1 "$ROOT/a/app.zip.sig" | od -An -c | tr -d ' ')" = '\n' ] \
   && [ "$(wc -l < "$ROOT/a/app.zip.sig" | tr -d ' ')" = 1 ]; then ok "sig file is one line"
else fail "sig file is one line"; fi


printf 'x' >> "$ROOT/a/app.zip"
if swift "$ROOT/verify.swift" "$PUB" "$ROOT/a/app.zip" "$ROOT/a/app.zip.sig"; then fail "altered zip rejected"
else ok "altered zip rejected"; fi

refused() { # refused DESC KEY|-unset ZIP
  local desc="$1" key="$2" zip="$3" out code
  rm -f "$zip.sig"
  if [ "$key" = -unset ]; then out="$(env -u WGM_SIGNING_KEY bash "$SH" "$zip" 2>&1)"; code=$?
  else out="$(WGM_SIGNING_KEY="$key" bash "$SH" "$zip" 2>&1)"; code=$?; fi
  if [ "$code" != 0 ] && [ ! -e "$zip.sig" ]; then ok "$desc"; else fail "$desc" "code=$code out=[$out]"; fi
}
head -c 100 /dev/urandom > "$ROOT/c.zip"
refused "no key refused" -unset "$ROOT/c.zip"
refused "bad base64 refused" '!!!' "$ROOT/c.zip"
refused "short key refused" "$(printf 'abc' | base64)" "$ROOT/c.zip"
refused "missing zip refused" "$PRIV" "$ROOT/nope.zip"
ln -s "$ROOT/c.zip" "$ROOT/link.zip"
refused "symlinked zip refused" "$PRIV" "$ROOT/link.zip"
OUT="$(bash "$SH" 2>&1)"; CODE=$?
if [ "$CODE" = 2 ]; then ok "usage exit 2"; else fail "usage exit 2" "code=$CODE"; fi

echo
if [ "$FAILS" = 0 ]; then echo "ALL OK"; else echo "$FAILS FAILED"; exit 1; fi

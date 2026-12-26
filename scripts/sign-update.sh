#!/bin/bash
# Signs a release zip for the in-app updater, with OpenSSL 3 (runs on Linux).
#
# Usage: WGM_SIGNING_KEY=<base64> [OPENSSL=openssl] scripts/sign-update.sh ZIP
#
# Same contract as scripts/sign-update.swift: WGM_SIGNING_KEY is the Ed25519
# private key, base64 of the raw 32 bytes. Writes ZIP.sig: the base64
# signature of the ZIP bytes followed by a newline. Prints the matching public
# key. The app checks the signature with CryptoKit, which accepts it.
# The private key is never printed and never on a command line; its PKCS#8
# form lives only in a private temporary folder, removed on exit.
#
# Exit codes: 0 ok, 1 failure, 2 usage.
set -euo pipefail

fail() { echo "sign-update: $1" >&2; exit "${2:-1}"; }

[ $# -eq 1 ] && [ -n "$1" ] || fail "usage: WGM_SIGNING_KEY=<base64> sign-update.sh ZIP" 2
zip="$1"
[ -f "$zip" ] && [ ! -L "$zip" ] || fail "cannot read $zip"
[ -n "${WGM_SIGNING_KEY:-}" ] || fail "WGM_SIGNING_KEY is not set"

OPENSSL="${OPENSSL:-openssl}"
"$OPENSSL" version 2>/dev/null | grep -q '^OpenSSL 3' || fail "OpenSSL 3 is required ($OPENSSL)"

umask 077
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

raw="$work/raw"
printf '%s' "$WGM_SIGNING_KEY" | tr -d ' \n\r\t' | base64 -d > "$raw" 2>/dev/null \
    || fail "WGM_SIGNING_KEY is not valid base64"
[ "$(wc -c < "$raw" | tr -d ' ')" = 32 ] || fail "WGM_SIGNING_KEY must decode to 32 bytes"

# PKCS#8 DER for an Ed25519 private key: fixed 16-byte header + the 32 bytes.
der="$work/key.der"
{ printf '\x30\x2e\x02\x01\x00\x30\x05\x06\x03\x2b\x65\x70\x04\x22\x04\x20'; cat "$raw"; } > "$der"

pub="$work/pub.der"
"$OPENSSL" pkey -inform DER -in "$der" -pubout -outform DER -out "$pub" 2>/dev/null \
    || fail "WGM_SIGNING_KEY is not a valid Ed25519 private key"

sig="$work/sig"
"$OPENSSL" pkeyutl -sign -inkey "$der" -keyform DER -rawin -in "$zip" -out "$sig" \
    || fail "signing failed"
[ "$(wc -c < "$sig" | tr -d ' ')" = 64 ] || fail "unexpected signature size"
"$OPENSSL" pkeyutl -verify -pubin -inkey "$pub" -keyform DER -rawin -in "$zip" -sigfile "$sig" >/dev/null \
    || fail "the new signature does not verify"

{ base64 < "$sig" | tr -d '\n'; echo; } > "$zip.sig.tmp"
mv -f "$zip.sig.tmp" "$zip.sig"
echo "signed $zip -> $zip.sig"
echo "public key: $(tail -c 32 "$pub" | base64 | tr -d '\n')"

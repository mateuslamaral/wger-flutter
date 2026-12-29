#!/usr/bin/env bash
# Make the Apple Distribution certificate's key and request, and its .p12, without Keychain Access: the private key
# never enters the login keychain (plan: unattended-signing-plan.md v2, "Certificate"; runbook §1).
#
# usage: tool/lamaral/signing-cert.sh request <workdir>
#            new 0700 <workdir>: key.pem (RSA 2048, 0600) and request.csr, to upload on the developer site
#            (Certificates → + → Apple Distribution). Nothing secret leaves <workdir>.
#        tool/lamaral/signing-cert.sh p12 <workdir> <distribution.cer>
#            the .cer Apple issued (DER) → PEM; checks it is an Apple Distribution certificate of HG522KG7YY whose
#            public key matches key.pem; writes distribution.p12 with the password in <workdir>/p12-password, only
#            ever through files (never on a command line). That file is normally the item's own field, read first
#            with `op read --out-file` (runbook §1.4); if it isn't there, a random one is written (0600). On macOS it
#            test-imports the .p12 into a scratch keychain (deleted after, search list restored), which must show one
#            valid codesigning identity. Test hook: FREYA_TEST_NO_KEYCHAIN=1 skips that import (unit tests).
#        tool/lamaral/signing-cert.sh clean <workdir>
#            deletes <workdir> once the item (and the folder, signing-fill.sh) hold distribution.p12 and p12-password.
# macOS uses its own /usr/bin/openssl (LibreSSL), whose .p12 the keychain imports; the test import decides anyway.
set -euo pipefail
die() { echo "signing-cert: $*" >&2; exit 1; }
TEAM=HG522KG7YY
if [ "$(uname -s)" = Darwin ]; then OPENSSL=/usr/bin/openssl; else OPENSSL=openssl; fi

[ $# -ge 2 ] || die "usage: signing-cert.sh request|p12|clean <workdir> [<distribution.cer>]"
CMD=$1 W=${2%/}
[[ "$W" = /* ]] || die "<workdir> must be an absolute path"
case "$W" in "$(git rev-parse --show-toplevel 2>/dev/null || echo /nonexistent)"/*) die "<workdir> must be outside the repository" ;; esac

case "$CMD" in
  request)
    [ $# -eq 2 ] || die "usage: signing-cert.sh request <workdir>"
    [ ! -e "$W" ] || die "$W exists: use a new folder"
    ( umask 077; mkdir -p "$W" )
    chmod 700 "$W"
    ( umask 077
      "$OPENSSL" req -new -newkey rsa:2048 -nodes -keyout "$W/key.pem" -out "$W/request.csr" \
        -subj "/CN=Freya Apple Distribution/O=$TEAM" 2>/dev/null ) || die "openssl req failed"
    chmod 600 "$W/key.pem"
    "$OPENSSL" req -in "$W/request.csr" -noout -verify 2>/dev/null || die "the request does not verify"
    echo "signing-cert: upload $W/request.csr on the developer site (Apple Distribution), then download the .cer"
    ;;
  p12)
    [ $# -eq 3 ] || die "usage: signing-cert.sh p12 <workdir> <distribution.cer>"
    CER=$3
    [ -f "$W/key.pem" ] || die "no key.pem in $W (run: signing-cert.sh request <workdir> first)"
    [ -s "$CER" ] || die "$CER is missing or empty"
    [ ! -e "$W/distribution.p12" ] || die "$W/distribution.p12 exists already"
    "$OPENSSL" x509 -inform DER -in "$CER" -out "$W/cert.pem" 2>/dev/null \
      || "$OPENSSL" x509 -in "$CER" -out "$W/cert.pem" 2>/dev/null || die "$CER is not a certificate"
    subj=$("$OPENSSL" x509 -in "$W/cert.pem" -noout -subject)
    [[ "$subj" == *'Apple Distribution'* && "$subj" == *"$TEAM"* ]] \
      || die "not an Apple Distribution certificate of $TEAM: $subj"
    a=$("$OPENSSL" x509 -in "$W/cert.pem" -noout -pubkey | "$OPENSSL" pkey -pubin -outform DER | shasum -a 256 2>/dev/null \
        || "$OPENSSL" x509 -in "$W/cert.pem" -noout -pubkey | "$OPENSSL" pkey -pubin -outform DER | sha256sum)
    b=$("$OPENSSL" pkey -in "$W/key.pem" -pubout -outform DER 2>/dev/null | shasum -a 256 2>/dev/null \
        || "$OPENSSL" pkey -in "$W/key.pem" -pubout -outform DER 2>/dev/null | sha256sum)
    [ "${a%% *}" = "${b%% *}" ] || die "the certificate does not belong to key.pem (wrong .cer, or another request)"
    if [ -e "$W/p12-password" ]; then
      [ -f "$W/p12-password" ] && [ ! -L "$W/p12-password" ] && [ -s "$W/p12-password" ] \
        || die "$W/p12-password is not a non-empty file"
    else
      ( umask 077; "$OPENSSL" rand -hex 24 | tr -d '\n' >"$W/p12-password" )
    fi
    chmod 600 "$W/p12-password"
    ( umask 077
      "$OPENSSL" pkcs12 -export -inkey "$W/key.pem" -in "$W/cert.pem" -name "Apple Distribution" \
        -out "$W/distribution.p12" -passout "file:$W/p12-password" ) || die "openssl pkcs12 failed"
    chmod 600 "$W/distribution.p12"
    "$OPENSSL" pkcs12 -in "$W/distribution.p12" -passin "file:$W/p12-password" -noout 2>/dev/null \
      || die "the .p12 does not open with its password"
    if [ "$(uname -s)" = Darwin ] && [ "${FREYA_TEST_NO_KEYCHAIN:-}" != 1 ]; then
      KC="$W/scratch.keychain-db"
      old=()
      while IFS= read -r l; do l=${l#*\"}; old+=("${l%\"*}"); done < <(security list-keychains -d user)
      restore() { security list-keychains -d user -s "${old[@]}"; security delete-keychain "$KC" 2>/dev/null || true; }
      trap restore EXIT
      kcpw=$("$OPENSSL" rand -hex 16)
      security create-keychain -p "$kcpw" "$KC"
      security unlock-keychain -p "$kcpw" "$KC"
      # Known exposure, as in signing.sh: `security import -P` takes the password in argv for this one command.
      security import "$W/distribution.p12" -k "$KC" -f pkcs12 -P "$(cat "$W/p12-password")" >/dev/null \
        || die "the keychain refused the .p12 (test import)"
      ids=$(security find-identity -v -p codesigning "$KC")
      grep -q '1 valid identities found' <<<"$ids" \
        || die "the test import shows no valid codesigning identity (Apple's WWDR intermediate missing?): $ids"
      echo "signing-cert: test import OK (one valid Apple Distribution identity)"
    fi
    echo "signing-cert: $W/distribution.p12 and $W/p12-password are ready for the 1Password item"
    ;;
  clean)
    [ $# -eq 2 ] || die "usage: signing-cert.sh clean <workdir>"
    [ -f "$W/key.pem" ] || [ -f "$W/distribution.p12" ] || die "$W does not look like a signing-cert workdir"
    rm -rf "$W"
    echo "signing-cert: $W deleted"
    ;;
  *) die "unknown command: $CMD" ;;
esac

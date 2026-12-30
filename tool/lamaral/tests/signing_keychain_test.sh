#!/usr/bin/env bash
# Opt-in check of tool/lamaral/signing.sh on this Mac (not part of test.sh all: it briefly adds a keychain to the
# user's search list). Uses a stub `op`, a throwaway self-signed certificate and plain-plist profiles; no real
# secret. Checks: files land 0600 in a 0700 folder, the .p12 is imported then deleted, an untrusted identity is
# refused, and on exit the temporary keychain, the folder and installed profiles are gone and the search list is
# exactly as before.
# usage: tool/lamaral/tests/signing_keychain_test.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
T=$(mktemp -d -t freya-signtest)
trap 'rm -rf "$T"' EXIT
fail() { echo "signing keychain test FAILED: $*" >&2; exit 1; }

# Fixture item: throwaway self-signed cert (not trusted, so the identity check must refuse it).
mkdir -p "$T/item" "$T/bin" "$T/profiles1" "$T/profiles2"
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$T/k.pem" -out "$T/c.pem" -days 20 \
  -subj "/CN=Apple Distribution: Freya Test (HG522KG7YY)/OU=HG522KG7YY" \
  -addext "extendedKeyUsage=codeSigning" 2>/dev/null
pw=$(openssl rand -hex 8)
openssl pkcs12 -export -legacy -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/item/distribution.p12" -passout "pass:$pw"
printf '%s' "$pw" >"$T/item/p12-password"
printf 'ABCDE12345' >"$T/item/asc-key-id"
printf '1234567890' >"$T/item/asc-app-id"
python3 -c 'import uuid; print(uuid.uuid4(), end="")' >"$T/item/asc-issuer-id"
printf -- '-----BEGIN %s-----\nMIGT\n-----END %s-----\n' "PRIVATE KEY" "PRIVATE KEY" >"$T/item/AuthKey.p8"

cat >"$T/bin/op" <<EOF
#!/usr/bin/env bash
# stub: op read [--force] [--file-mode m] [--out-file f] op://v/i/<field>
out='' mode=0644
while [ \$# -gt 1 ]; do case "\$1" in --force) shift ;; --file-mode) mode=\$2; shift 2 ;; --out-file) out=\$2; shift 2 ;; read) shift ;; *) break ;; esac; done
field=\${1##*/}
[ -f "$T/item/\$field" ] || { echo "no field \$field" >&2; exit 1; }
if [ -n "\$out" ]; then (umask 077; cp "$T/item/\$field" "\$out"); chmod "\$mode" "\$out"; echo "\$out"; else cat "$T/item/\$field"; fi
EOF
chmod +x "$T/bin/op"

before=$(security list-keychains -d user)
set +e
(
  export PATH="$T/bin:$PATH" FREYA_SIGNING_OP_ITEM=op://Vault/Item FREYA_PROFILE_DIRS="$T/profiles1:$T/profiles2"
  export FREYA_TEST_RAW_PROFILES=1
  . tool/lamaral/signing.sh
  trap 'echo "WORK=$SIGN_WORK KC=$SIGN_KC" >"'"$T"'/state"; signing_cleanup' EXIT
  signing_preflight
  # Stop inside setup right after the import to inspect, by wrapping find-identity.
  security() {
    if [ "$1" = find-identity ]; then
      stat -f '%Lp' "$SIGN_WORK" >"$T/dirmode"
      stat -f '%Lp' "$SIGN_WORK/AuthKey.p8" >"$T/p8mode"
      [ -e "$SIGN_WORK/distribution.p12" ] && echo present >"$T/p12" || echo gone >"$T/p12"
      command security list-keychains -d user >"$T/during"
      command security find-identity -p codesigning "$SIGN_KC" >"$T/identities"
    fi
    command security "$@"
  }
  signing_setup
) 2>"$T/err"
rc=$?
set -e
after=$(security list-keychains -d user)

[ "$rc" != 0 ] || fail "an untrusted self-signed identity was accepted"
grep -q 'exactly one valid signing identity' "$T/err" || fail "unexpected failure: $(cat "$T/err")"
[ "$(cat "$T/dirmode")" = 700 ] || fail "work folder mode $(cat "$T/dirmode")"
[ "$(cat "$T/p8mode")" = 600 ] || fail "AuthKey.p8 mode $(cat "$T/p8mode")"
[ "$(cat "$T/p12")" = gone ] || fail ".p12 still on disk after import"
grep -q 'freya-release.keychain-db' "$T/during" || fail "temp keychain was not on the search list during setup"
grep -q 'Freya Test' "$T/identities" || fail "the .p12 was not imported into the temp keychain"
# shellcheck disable=SC1090
. "$T/state"
[ ! -e "$WORK" ] || fail "work folder $WORK left behind"
[ ! -e "$KC" ] || fail "temp keychain $KC left behind"
[ "$before" = "$after" ] || fail "keychain search list changed:
before: $before
after:  $after"
[ -z "$(find "$T/profiles1" "$T/profiles2" -type f)" ] || fail "profiles left installed"

# The same setup from the local signing folder (FREYA_SIGNING_DIR, unattended releases): no `op` on PATH at all. The
# folder must come out exactly as it went in (signing.sh only copies from it), and cleanup must be the same.
F="$T/folder"
mkdir -m 700 "$F"
tmutil addexclusion "$F"
for f in asc-key-id asc-issuer-id asc-app-id p12-password AuthKey.p8 distribution.p12; do cp "$T/item/$f" "$F/$f"; done
for b in org.lamaral.wger org.lamaral.wger.rest org.lamaral.wger.watchkitapp org.lamaral.wger.watchkitapp.widgets; do
  printf 'not reached: the identity check fails first\n' >"$F/$b.mobileprovision"
done
chmod 600 "$F"/*
folder_before=$(cd "$F" && shasum -a 256 * && stat -f '%Lp %N' . *)
before=$(security list-keychains -d user)
set +e
(
  export PATH="/usr/bin:/bin:/usr/sbin:/sbin" FREYA_SIGNING_DIR="$F" FREYA_PROFILE_DIRS="$T/profiles1:$T/profiles2"
  export FREYA_TEST_RAW_PROFILES=1
  . tool/lamaral/signing.sh
  trap 'echo "WORK=$SIGN_WORK KC=$SIGN_KC" >"'"$T"'/state2"; signing_cleanup' EXIT
  signing_preflight
  signing_setup
) 2>"$T/err2"
rc=$?
set -e
after=$(security list-keychains -d user)
[ "$rc" != 0 ] || fail "folder mode: an untrusted self-signed identity was accepted"
grep -q 'exactly one valid signing identity' "$T/err2" || fail "folder mode: unexpected failure: $(cat "$T/err2")"
[ "$folder_before" = "$(cd "$F" && shasum -a 256 * && stat -f '%Lp %N' . *)" ] || fail "folder mode: the folder changed"
# shellcheck disable=SC1090
. "$T/state2"
[ ! -e "$WORK" ] && [ ! -e "$KC" ] || fail "folder mode: work folder or temp keychain left behind"
[ "$before" = "$after" ] || fail "folder mode: keychain search list changed"
echo "signing keychain test OK (both sources: refused untrusted identity, cleaned up, search list restored, folder unchanged)"

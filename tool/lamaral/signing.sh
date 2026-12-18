# shellcheck shell=bash
# Freya FREYA_SIGNING=key: sign and upload without the Xcode-signed-in account. Sourced by tool/lamaral/release.sh.
#
# Everything comes from ONE password-manager item, named by FREYA_SIGNING_OP_ITEM=op://<vault>/<item> (set in the
# shell; the name is not kept in this public repo). Fields: asc-key-id, asc-issuer-id, p12-password. Files:
# AuthKey.p8, distribution.p12 and <bundle-id>.mobileprovision for each bundle in SIGN_BUNDLES.
# The role of the key is Developer (uploads to TestFlight; it cannot add external testers or release).
#
# Secret handling: `op read --out-file` writes each file straight into a fresh 0700 temp folder (0600 files), so no
# secret passes through stdout or a pipe. The .p12 goes into a fresh temporary keychain, created for this run only
# and deleted at exit with the folder, whatever happens (signing_cleanup, called from release.sh's EXIT trap). The
# .p12 file is removed right after the import. The key ID and issuer ID are not secret; the .p8 is.
# Known exposure: `security import -P` takes the .p12 password in argv for the duration of that one command.

SIGN_TEAM=HG522KG7YY
SIGN_BUNDLES=(org.lamaral.wger org.lamaral.wger.rest org.lamaral.wger.watchkitapp org.lamaral.wger.watchkitapp.widgets)
SIGN_WORK=''
SIGN_KC=''
SIGN_KEY_ID=''
SIGN_ISSUER=''
SIGN_LIST_CHANGED=0
SIGN_KC_OLD=()
SIGN_INSTALLED=()
declare -A SIGN_UUID=() SIGN_NAME=()

signing_die() { echo "release (signing): $*" >&2; exit 1; }

signing_preflight() {
  [[ "${FREYA_SIGNING_OP_ITEM:-}" =~ ^op://[^/]+/[^/]+$ ]] \
    || signing_die "FREYA_SIGNING_OP_ITEM must be op://<vault>/<item> (see the release-signing runbook)"
  command -v op >/dev/null || signing_die "1Password CLI (op) is not installed"
  xcrun --find altool >/dev/null 2>&1 || signing_die "xcrun altool not found"
}

signing_profile_dirs() {
  if [ -n "${FREYA_PROFILE_DIRS:-}" ]; then
    tr ':' '\n' <<<"$FREYA_PROFILE_DIRS"
  else
    printf '%s\n' "$HOME/Library/MobileDevice/Provisioning Profiles" \
                  "$HOME/Library/Developer/Xcode/UserData/Provisioning Profiles"
  fi
}

signing_decode() { # <profile> <out.plist>; tests feed plain plists (FREYA_TEST_RAW_PROFILES=1)
  if [ "${FREYA_TEST_RAW_PROFILES:-}" = 1 ]; then cp "$1" "$2"; else security cms -D -i "$1" >"$2" 2>/dev/null; fi
}

signing_op_file() { # <field> <dest>
  op read --force --file-mode 0600 --out-file "$2" "$FREYA_SIGNING_OP_ITEM/$1" >/dev/null 2>&1 \
    || signing_die "could not read '$1' from the signing item (1Password unlocked? field present?)"
  [ -s "$2" ] || signing_die "'$1' is empty in the signing item"
}

signing_setup() {
  local kcpw p12pw b f out uuid name days l
  SIGN_WORK=$(mktemp -d -t freya-sign)
  chmod 700 "$SIGN_WORK"

  # App Store Connect key: ID + issuer (not secret, validated), .p8 to a file.
  SIGN_KEY_ID=$(op read "$FREYA_SIGNING_OP_ITEM/asc-key-id" 2>/dev/null) || signing_die "could not read asc-key-id"
  SIGN_ISSUER=$(op read "$FREYA_SIGNING_OP_ITEM/asc-issuer-id" 2>/dev/null) || signing_die "could not read asc-issuer-id"
  [[ "$SIGN_KEY_ID" =~ ^[A-Z0-9]{10}$ ]] || signing_die "asc-key-id is not a 10-character key ID"
  [[ "$SIGN_ISSUER" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
    || signing_die "asc-issuer-id is not an issuer ID (UUID)"
  signing_op_file AuthKey.p8 "$SIGN_WORK/AuthKey.p8"
  head -1 "$SIGN_WORK/AuthKey.p8" | grep -q 'PRIVATE KEY-----$' || signing_die "AuthKey.p8 is not a private key file"

  # Fresh temporary keychain for this run only (review fix 3).
  signing_op_file distribution.p12 "$SIGN_WORK/distribution.p12"
  p12pw=$(op read "$FREYA_SIGNING_OP_ITEM/p12-password" 2>/dev/null) || signing_die "could not read p12-password"
  SIGN_KC="$SIGN_WORK/freya-release.keychain-db"
  kcpw=$(openssl rand -hex 24)
  security create-keychain -p "$kcpw" "$SIGN_KC" || signing_die "create-keychain"
  security set-keychain-settings -lut 3600 "$SIGN_KC"
  security unlock-keychain -p "$kcpw" "$SIGN_KC" || signing_die "unlock-keychain"
  security import "$SIGN_WORK/distribution.p12" -k "$SIGN_KC" -f pkcs12 -P "$p12pw" -T /usr/bin/codesign >/dev/null \
    || signing_die "importing distribution.p12 failed (wrong p12-password?)"
  p12pw=''
  rm -f "$SIGN_WORK/distribution.p12"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kcpw" "$SIGN_KC" >/dev/null 2>&1 \
    || signing_die "set-key-partition-list"
  kcpw=''
  while IFS= read -r l; do l=${l#*\"}; SIGN_KC_OLD+=("${l%\"*}"); done < <(security list-keychains -d user)
  [ ${#SIGN_KC_OLD[@]} -gt 0 ] || signing_die "could not read the keychain search list"
  security list-keychains -d user -s "$SIGN_KC" "${SIGN_KC_OLD[@]}" || signing_die "list-keychains"
  SIGN_LIST_CHANGED=1

  # Exactly one Apple Distribution identity of the team; certificate expiry (review fix 9).
  out=$(security find-identity -v -p codesigning "$SIGN_KC")
  grep -q '1 valid identities found' <<<"$out" || signing_die "the .p12 must hold exactly one valid signing identity"
  grep -q "Apple Distribution: .*($SIGN_TEAM)" <<<"$out" || signing_die "the .p12 is not an Apple Distribution identity of $SIGN_TEAM"
  security find-certificate -c "Apple Distribution" -p "$SIGN_KC" >"$SIGN_WORK/dist.pem"
  openssl x509 -in "$SIGN_WORK/dist.pem" -outform der -out "$SIGN_WORK/dist.der"
  days=$(python3 tool/lamaral/signing.py cert-days "$SIGN_WORK/dist.pem") || signing_die "Apple Distribution certificate"
  echo "signing: Apple Distribution certificate valid for $days more days"

  # App Store profiles: checked (bundle, team, store type, this certificate, expiry), then installed for Xcode.
  for b in "${SIGN_BUNDLES[@]}"; do
    f="$SIGN_WORK/$b.mobileprovision"
    signing_op_file "$b.mobileprovision" "$f"
    signing_decode "$f" "$SIGN_WORK/$b.plist" || signing_die "cannot decode the profile for $b"
    out=$(python3 tool/lamaral/signing.py profile "$SIGN_WORK/$b.plist" "$b" "$SIGN_TEAM" \
            --cert-der "$SIGN_WORK/dist.der") || signing_die "profile for $b rejected (above)"
    IFS=$'\t' read -r uuid name days <<<"$out"
    SIGN_UUID[$b]=$uuid
    SIGN_NAME[$b]=$name
    while IFS= read -r l; do
      mkdir -p "$l"
      if [ ! -e "$l/$uuid.mobileprovision" ]; then
        cp "$f" "$l/$uuid.mobileprovision"
        SIGN_INSTALLED+=("$l/$uuid.mobileprovision")
      fi
    done < <(signing_profile_dirs)
  done

  local pairs=()
  for b in "${SIGN_BUNDLES[@]}"; do pairs+=("$b=${SIGN_UUID[$b]}"); done
  python3 tool/lamaral/signing.py export-plist "$SIGN_WORK/ExportOptions.plist" "$SIGN_TEAM" "${pairs[@]}" \
    || signing_die "export-plist"
  plutil -lint "$SIGN_WORK/ExportOptions.plist" >/dev/null || signing_die "ExportOptions.plist"
  echo "signing: key mode ready (temporary keychain, ${#SIGN_BUNDLES[@]} App Store profiles)"
}

# Manual signing for the watch archive (project.yml reads FREYA_PROFILE_* per target).
signing_watch_args() {
  printf '%s\n' CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=Apple Distribution" \
    "FREYA_PROFILE_WATCHAPP=${SIGN_NAME[org.lamaral.wger.watchkitapp]}" \
    "FREYA_PROFILE_WATCHWIDGETS=${SIGN_NAME[org.lamaral.wger.watchkitapp.widgets]}" \
    "OTHER_CODE_SIGN_FLAGS=--keychain $SIGN_KC"
}

signing_altool() { # <--upload-package|--validate-app> <ipa> <log>; returns altool's exit status
  local rc
  set +e
  xcrun altool "$1" "$2" --api-key "$SIGN_KEY_ID" --api-issuer "$SIGN_ISSUER" \
    --p8-file-path "$SIGN_WORK/AuthKey.p8" --output-format normal 2>&1 | tee "$3"
  rc=${PIPESTATUS[0]}
  set -e
  return "$rc"
}

signing_cleanup() {
  [ -n "$SIGN_WORK" ] || return 0
  if [ "$SIGN_LIST_CHANGED" = 1 ]; then
    security list-keychains -d user -s "${SIGN_KC_OLD[@]}" \
      || echo "WARNING: could not restore the keychain search list (Keychain Access → remove freya-release)" >&2
    SIGN_LIST_CHANGED=0
  fi
  if [ -n "$SIGN_KC" ] && [ -e "$SIGN_KC" ]; then
    security delete-keychain "$SIGN_KC" 2>/dev/null || echo "WARNING: could not delete $SIGN_KC" >&2
  fi
  local f
  for f in "${SIGN_INSTALLED[@]}"; do rm -f "$f"; done
  SIGN_INSTALLED=()
  rm -rf "$SIGN_WORK"
  SIGN_WORK=''
  SIGN_KC=''
}

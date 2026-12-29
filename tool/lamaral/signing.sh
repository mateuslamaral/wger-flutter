# shellcheck shell=bash
# Freya FREYA_SIGNING=key: sign and upload without the Xcode-signed-in account. Sourced by tool/lamaral/release.sh.
#
# Everything comes from ONE source, with the same field names (fields: asc-key-id, asc-issuer-id, asc-app-id = the
# app's numeric Apple ID in App Store Connect, not secret, p12-password; files: AuthKey.p8, distribution.p12 and
# <bundle-id>.mobileprovision for each bundle in SIGN_BUNDLES):
#   FREYA_SIGNING_OP_ITEM=op://<vault>/<item>  the password-manager item (1Password asks for Touch ID: someone at the
#                                              Mac, screen unlocked)
#   FREYA_SIGNING_DIR=<absolute folder>        the local copy of that item, one 0600 file per field in a 0700 folder
#                                              excluded from Time Machine, filled by tool/lamaral/signing-fill.sh;
#                                              needs nobody at the Mac (release.sh --unattended reads it from
#                                              release.conf). This script only COPIES from it, never writes or deletes
#                                              there.
# Exactly one of the two is set. Names and paths are set outside this public repo.
# The role of the key is Developer (uploads to TestFlight; it cannot add external testers or release).
#
# Secret handling: each file goes straight into a fresh 0700 temp folder (0600 files), by `op read --out-file` or by
# a copy from the folder, so no secret passes through stdout or a pipe. The .p12 goes into a fresh temporary keychain, created for this run only
# and deleted at exit with the folder, whatever happens (signing_cleanup, called from release.sh's EXIT trap). The
# .p12 file is removed right after the import. The key ID and issuer ID are not secret; the .p8 is.
# Known exposure: `security import -P` takes the .p12 password in argv for the duration of that one command.
# Kept bash 3.2 compatible (plain arrays, while-read loops).

SIGN_TEAM=HG522KG7YY
SIGN_BUNDLES=(org.lamaral.wger org.lamaral.wger.rest org.lamaral.wger.watchkitapp org.lamaral.wger.watchkitapp.widgets)
SIGN_WORK=''
SIGN_KC=''
SIGN_KEY_ID=''
SIGN_ISSUER=''
SIGN_APP_ID=''
SIGN_LIST_CHANGED=0
SIGN_KC_OLD=()
SIGN_INSTALLED=()
SIGN_SHA1=''                       # the Apple Distribution identity, by fingerprint (unambiguous)
SIGN_PROFILES=()                   # "<bundle-id>=<profile-uuid>", in SIGN_BUNDLES order
SIGN_SOURCE=''                     # op | dir (signing_source_check)
SIGN_MIN_DAYS=''                   # fewest days left of the certificate and the four profiles (signing_setup)
SIGN_RENEW_DAYS=60                 # release.sh --check-signing (monthly) fails below this: a month's run can't miss it

signing_die() { echo "release (signing): $*" >&2; exit 1; }

# Which source, and is it usable? Sets SIGN_SOURCE. The folder is checked by names, owners and modes only.
signing_source_check() {
  if [ -n "${FREYA_SIGNING_DIR:-}" ]; then
    [ -z "${FREYA_SIGNING_OP_ITEM:-}" ] || signing_die "set FREYA_SIGNING_DIR or FREYA_SIGNING_OP_ITEM, not both"
    python3 tool/lamaral/signing.py check-dir "$FREYA_SIGNING_DIR" "${SIGN_BUNDLES[@]}" \
      || signing_die "the signing folder is not usable (above; refill it with tool/lamaral/signing-fill.sh)"
    if [ "$(uname -s)" = Darwin ]; then
      local tm
      tm=$(tmutil isexcluded "$FREYA_SIGNING_DIR" 2>/dev/null || true)
      [[ "$tm" == *'[Excluded]'* ]] \
        || signing_die "the signing folder is not excluded from Time Machine (refill it with tool/lamaral/signing-fill.sh)"
    fi
    SIGN_SOURCE=dir
  else
    [[ "${FREYA_SIGNING_OP_ITEM:-}" =~ ^op://[^/]+/[^/]+$ ]] \
      || signing_die "set FREYA_SIGNING_DIR, or FREYA_SIGNING_OP_ITEM=op://<vault>/<item> (see the release-signing runbook)"
    command -v op >/dev/null || signing_die "1Password CLI (op) is not installed"
    SIGN_SOURCE=op
  fi
}

# True when signing needs nobody at the Mac (the folder). 1Password asks for Touch ID, so op mode needs the screen.
signing_unattended_ok() { [ -n "${FREYA_SIGNING_DIR:-}" ] && [ -z "${FREYA_SIGNING_OP_ITEM:-}" ]; }

# Does signing need the unlocked screen? account: Xcode's sign-in. key from 1Password: Touch ID. key from the folder: no.
signing_needs_screen() { # <account|key>
  [ "$1" = key ] && signing_unattended_ok && return 1
  return 0
}

# Is <days> enough for the monthly check? (SIGN_RENEW_DAYS)
signing_days_ok() { [ "$1" -ge "$SIGN_RENEW_DAYS" ]; }

signing_preflight() {
  signing_source_check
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

signing_uuid() { # <bundle-id> → profile UUID
  local e
  for e in "${SIGN_PROFILES[@]}"; do [ "${e%%=*}" != "$1" ] || { echo "${e#*=}"; return 0; }; done
  signing_die "no profile for $1"
}

# A run killed with SIGKILL or a power cut leaves its work folder (AuthKey.p8, profiles) in TMPDIR: delete every
# freya-sign.* folder of this user whose run (owner.pid) is gone. A folder of a run still going is left alone.
signing_purge_stale_work() {
  local d
  for d in "${TMPDIR:-/tmp}"/freya-sign.*; do
    [ -d "$d" ] && [ ! -L "$d" ] && [ -O "$d" ] || continue
    signing_work_abandoned "$d" || continue
    rm -rf "$d" && echo "signing: removed a work folder left by an interrupted run" >&2
  done
  return 0
}

# Is the run that made this work folder gone? (owner.pid not running; no owner and older than 10 minutes)
signing_work_abandoned() { # <work folder>
  local pid
  pid=$(cat "$1/owner.pid" 2>/dev/null || true)
  if [[ "$pid" =~ ^[0-9]+$ ]]; then ! kill -0 "$pid" 2>/dev/null; return; fi
  [ -z "$(find "$1" -maxdepth 0 -mmin -10 2>/dev/null)" ]
}

# A run killed with SIGKILL or a power cut leaves its temp keychain on the search list: drop and delete it. The
# keychain of a run still going (another release, or a monthly check during one) is left exactly where it is.
signing_purge_stale() {
  local l keep=() stale=0
  while IFS= read -r l; do
    l=${l#*\"}; l=${l%\"*}
    case "$l" in
      */freya-sign.*/freya-release.keychain-db)
        if signing_work_abandoned "${l%/freya-release.keychain-db}"; then
          stale=1; security delete-keychain "$l" 2>/dev/null || true
        else
          keep+=("$l")
        fi ;;
      *) keep+=("$l") ;;
    esac
  done < <(security list-keychains -d user)
  if [ "$stale" = 1 ]; then
    echo "signing: removed a temporary keychain left by an interrupted run" >&2
    [ ${#keep[@]} -gt 0 ] && security list-keychains -d user -s "${keep[@]}"
  fi
  return 0
}

# One field to a 0600 file in the work folder. The folder is only read: a copy, never a move.
signing_file() { # <field> <dest>
  if [ "$SIGN_SOURCE" = dir ]; then
    [ -f "$FREYA_SIGNING_DIR/$1" ] && [ ! -L "$FREYA_SIGNING_DIR/$1" ] \
      || signing_die "'$1' is missing from the signing folder"
    ( umask 077; cp "$FREYA_SIGNING_DIR/$1" "$2" ) || signing_die "could not copy '$1' from the signing folder"
    chmod 600 "$2"
  else
    op read --force --file-mode 0600 --out-file "$2" "$FREYA_SIGNING_OP_ITEM/$1" >/dev/null 2>&1 \
      || signing_die "could not read '$1' from the signing item (1Password unlocked? field present?)"
  fi
  [ -s "$2" ] || signing_die "'$1' is empty in the signing $SIGN_SOURCE"
}

# One short, non-secret-or-password field as a value (like `op read`: trailing newlines dropped).
signing_value() { # <field>
  if [ "$SIGN_SOURCE" = dir ]; then
    [ -f "$FREYA_SIGNING_DIR/$1" ] && [ ! -L "$FREYA_SIGNING_DIR/$1" ] && cat "$FREYA_SIGNING_DIR/$1"
  else
    op read "$FREYA_SIGNING_OP_ITEM/$1" 2>/dev/null
  fi
}

signing_setup() {
  local kcpw p12pw b f out uuid name days l
  [ -n "$SIGN_SOURCE" ] || signing_source_check
  signing_purge_stale
  signing_purge_stale_work
  SIGN_WORK=$(mktemp -d "${TMPDIR:-/tmp}/freya-sign.XXXXXXXX")
  chmod 700 "$SIGN_WORK"
  echo $$ >"$SIGN_WORK/owner.pid"

  # App Store Connect key: ID + issuer (not secret, validated), .p8 to a file.
  SIGN_KEY_ID=$(signing_value asc-key-id) || signing_die "could not read asc-key-id"
  SIGN_ISSUER=$(signing_value asc-issuer-id) || signing_die "could not read asc-issuer-id"
  [[ "$SIGN_KEY_ID" =~ ^[A-Z0-9]{10}$ ]] || signing_die "asc-key-id is not a 10-character key ID"
  [[ "$SIGN_ISSUER" =~ ^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$ ]] \
    || signing_die "asc-issuer-id is not an issuer ID (UUID)"
  # altool --upload-package reads bundle ID, version and build from the IPA; without --apple-id it looks the app up
  # through the API first (probe 2026-12-18, altool 27.10.4). Passing it removes that lookup.
  SIGN_APP_ID=$(signing_value asc-app-id) || signing_die "could not read asc-app-id"
  [[ "$SIGN_APP_ID" =~ ^[0-9]{6,12}$ ]] || signing_die "asc-app-id is not a numeric App Store Connect Apple ID"
  signing_file AuthKey.p8 "$SIGN_WORK/AuthKey.p8"
  head -1 "$SIGN_WORK/AuthKey.p8" | grep -q 'PRIVATE KEY-----$' || signing_die "AuthKey.p8 is not a private key file"

  # Fresh temporary keychain for this run only (review fix 3).
  signing_file distribution.p12 "$SIGN_WORK/distribution.p12"
  p12pw=$(signing_value p12-password) || signing_die "could not read p12-password"
  # Search list saved BEFORE create-keychain (which adds the new keychain to it).
  while IFS= read -r l; do l=${l#*\"}; SIGN_KC_OLD+=("${l%\"*}"); done < <(security list-keychains -d user)
  [ ${#SIGN_KC_OLD[@]} -gt 0 ] || signing_die "could not read the keychain search list"
  SIGN_KC="$SIGN_WORK/freya-release.keychain-db"
  kcpw=$(openssl rand -hex 24)
  SIGN_LIST_CHANGED=1              # from here on cleanup restores the saved list
  security create-keychain -p "$kcpw" "$SIGN_KC" || signing_die "create-keychain"
  security set-keychain-settings "$SIGN_KC"   # no auto-lock: a long build or sleep must not lock it mid-run
  security unlock-keychain -p "$kcpw" "$SIGN_KC" || signing_die "unlock-keychain"
  security import "$SIGN_WORK/distribution.p12" -k "$SIGN_KC" -f pkcs12 -P "$p12pw" -T /usr/bin/codesign >/dev/null \
    || signing_die "importing distribution.p12 failed (wrong p12-password?)"
  p12pw=''
  rm -f "$SIGN_WORK/distribution.p12"
  security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$kcpw" "$SIGN_KC" >/dev/null 2>&1 \
    || signing_die "set-key-partition-list"
  kcpw=''
  security list-keychains -d user -s "$SIGN_KC" "${SIGN_KC_OLD[@]}" || signing_die "list-keychains"

  # Exactly one Apple Distribution identity of the team; certificate expiry (review fix 9).
  out=$(security find-identity -v -p codesigning "$SIGN_KC")
  grep -q '1 valid identities found' <<<"$out" || signing_die "the .p12 must hold exactly one valid signing identity"
  grep -q "Apple Distribution: .*($SIGN_TEAM)" <<<"$out" || signing_die "the .p12 is not an Apple Distribution identity of $SIGN_TEAM"
  SIGN_SHA1=$(awk '/ 1\) /{print $2; exit}' <<<"$out")
  [[ "$SIGN_SHA1" =~ ^[0-9A-F]{40}$ ]] || signing_die "could not read the identity's SHA-1"
  security find-certificate -c "Apple Distribution" -p "$SIGN_KC" >"$SIGN_WORK/dist.pem"
  openssl x509 -in "$SIGN_WORK/dist.pem" -outform der -out "$SIGN_WORK/dist.der"
  days=$(python3 tool/lamaral/signing.py cert-days "$SIGN_WORK/dist.pem") || signing_die "Apple Distribution certificate"
  echo "signing: Apple Distribution certificate valid for $days more days"
  SIGN_MIN_DAYS=$days

  # App Store profiles: checked (bundle, team, store type, this certificate, expiry), then installed for Xcode.
  for b in "${SIGN_BUNDLES[@]}"; do
    f="$SIGN_WORK/$b.mobileprovision"
    signing_file "$b.mobileprovision" "$f"
    signing_decode "$f" "$SIGN_WORK/$b.plist" || signing_die "cannot decode the profile for $b"
    out=$(python3 tool/lamaral/signing.py profile "$SIGN_WORK/$b.plist" "$b" "$SIGN_TEAM" \
            --cert-der "$SIGN_WORK/dist.der") || signing_die "profile for $b rejected (above)"
    IFS=$'\t' read -r uuid name days <<<"$out"
    SIGN_PROFILES+=("$b=$uuid")
    [ "$days" -ge "$SIGN_MIN_DAYS" ] || SIGN_MIN_DAYS=$days
    while IFS= read -r l; do
      mkdir -p "$l"
      if [ ! -e "$l/$uuid.mobileprovision" ]; then
        cp "$f" "$l/$uuid.mobileprovision"
        SIGN_INSTALLED+=("$l/$uuid.mobileprovision")
      fi
    done < <(signing_profile_dirs)
  done

  python3 tool/lamaral/signing.py export-plist "$SIGN_WORK/ExportOptions.plist" "$SIGN_TEAM" "$SIGN_SHA1" \
    "${SIGN_PROFILES[@]}" \
    || signing_die "export-plist"
  plutil -lint "$SIGN_WORK/ExportOptions.plist" >/dev/null || signing_die "ExportOptions.plist"
  echo "signing: key mode ready ($SIGN_SOURCE; temporary keychain, ${#SIGN_BUNDLES[@]} App Store profiles)"
}

# Manual-signing build settings for xcodebuild archive. The projects read FREYA_PROFILE_* per target
# (watch: project.yml; phone: apply-identity.sh), so each target gets its own profile, by UUID.
signing_archive_args() { # phone|watch
  printf '%s\n' CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$SIGN_SHA1" "OTHER_CODE_SIGN_FLAGS=--keychain $SIGN_KC"
  if [ "$1" = phone ]; then
    printf '%s\n' "FREYA_PROFILE_RUNNER=$(signing_uuid org.lamaral.wger)" \
                  "FREYA_PROFILE_REST=$(signing_uuid org.lamaral.wger.rest)"
  else
    printf '%s\n' "FREYA_PROFILE_WATCHAPP=$(signing_uuid org.lamaral.wger.watchkitapp)" \
                  "FREYA_PROFILE_WATCHWIDGETS=$(signing_uuid org.lamaral.wger.watchkitapp.widgets)"
  fi
}

signing_altool() { # <--upload-package|--validate-app> <ipa> <log>; returns altool's exit status
  local rc
  set +e
  xcrun altool "$1" "$2" --apple-id "$SIGN_APP_ID" --api-key "$SIGN_KEY_ID" --api-issuer "$SIGN_ISSUER" \
    --p8-file-path "$SIGN_WORK/AuthKey.p8" --show-progress --output-format normal 2>&1 | tee "$3"
  rc=${PIPESTATUS[0]}
  set -e
  return "$rc"
}

# After an upload: wait until Apple has processed the build and an internal TestFlight group has it (asc_status.py).
signing_asc_wait() { # <build-number>
  local g=()
  [ -z "${FREYA_TESTFLIGHT_GROUP:-}" ] || g=(--group "$FREYA_TESTFLIGHT_GROUP")
  python3 tool/lamaral/asc_status.py wait --key-id "$SIGN_KEY_ID" --issuer "$SIGN_ISSUER" \
    --p8 "$SIGN_WORK/AuthKey.p8" --app "$SIGN_APP_ID" --build "$1" ${g[@]+"${g[@]}"}
}

# Why altool stopped before any transfer, from its log: the fix differs (runbook §2).
signing_refusal_hint() { # <log>
  if grep -qE '\b403\b|FORBIDDEN|not (allowed|permitted)|insufficient (role|permission)|does not have (the )?(required )?(role|permission)' "$1"; then
    echo "the key's role lacks a permission (403): per the runbook, step up to App Manager (never Admin) only after telling the technical manager"
  elif grep -qE '\b401\b|NOT_AUTHORIZED|auth issue|credentials are missing or invalid' "$1"; then
    echo "authentication failed (401): asc-key-id, asc-issuer-id and AuthKey.p8 don't match, or the key was revoked. Not a role problem"
  else
    echo "altool rejected the command or the file before contacting App Store Connect (arguments, path, package, Apple ID)"
  fi
}

# The temporary keychain, its place on the search list and the installed profiles go; the work folder (AuthKey.p8 for
# the App Store Connect follow-up) stays until signing_cleanup. Called before a long wait so other builds on this Mac
# never see the keychain.
signing_drop_keychain() {
  if [ "$SIGN_LIST_CHANGED" = 1 ]; then
    security list-keychains -d user -s "${SIGN_KC_OLD[@]}" \
      || echo "WARNING: could not restore the keychain search list (Keychain Access → remove freya-release)" >&2
    SIGN_LIST_CHANGED=0
  fi
  if [ -n "$SIGN_KC" ] && [ -e "$SIGN_KC" ]; then
    security delete-keychain "$SIGN_KC" 2>/dev/null || echo "WARNING: could not delete $SIGN_KC" >&2
  fi
  local f
  for f in ${SIGN_INSTALLED[@]+"${SIGN_INSTALLED[@]}"}; do rm -f "$f"; done
  SIGN_INSTALLED=()
  SIGN_KC=''
}

signing_cleanup() {
  [ -n "$SIGN_WORK" ] || return 0
  signing_drop_keychain
  rm -rf "$SIGN_WORK"
  SIGN_WORK=''
  SIGN_KC=''
}

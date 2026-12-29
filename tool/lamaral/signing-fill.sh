#!/usr/bin/env bash
# Fill (or refill) the local signing folder from the 1Password item, for releases with nobody at the Mac
# (FREYA_SIGNING_DIR; plan: unattended-signing-plan.md v2 §5, runbook: health runbooks/freya-release-signing.md).
# Run with Mateus at the Mac: 1Password asks for Touch ID. Once at setup, then after each renewal.
#
# usage: FREYA_SIGNING_OP_ITEM=op://<vault>/<item> tool/lamaral/signing-fill.sh [--check] [<folder>]
#   (no flag)  fill: new folder <folder>.new (0700) → excluded from Time Machine BEFORE any secret goes in → every
#              field read with `op read --out-file` (0600 files, nothing on stdout) → folder checked → proven with
#              the release's own signing setup → old folder moved to <folder>.old, new one into place → proven again
#              → <folder>.old deleted. Any failure deletes <folder>.new and puts the old folder back.
#   --check    compares every field of the folder with the item by SHA-256 (in a temporary 0700 folder, deleted
#              after); exit 1 if any differs or is missing. Changes nothing.
# <folder> defaults to ~/Library/Application Support/Freya/release-signing (outside iCloud Drive and Google Drive).
# Test hook: FREYA_FILL_PROVE=<command> replaces the proof (the release's signing setup needs macOS `security`).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
die() { echo "signing-fill: $*" >&2; exit 1; }

# shellcheck source=tool/lamaral/signing.sh
. tool/lamaral/signing.sh

CHECK=0
[ "${1:-}" != --check ] || { CHECK=1; shift; }
[ $# -le 1 ] || die "usage: signing-fill.sh [--check] [<folder>]"
TARGET=${1:-"$HOME/Library/Application Support/Freya/release-signing"}
[[ "$TARGET" = /* ]] || die "the folder must be an absolute path"
TARGET=${TARGET%/}
[[ "$TARGET/" != */../* && "$TARGET/" != */./* ]] || die "the folder path must not contain . or .."
[[ "${FREYA_SIGNING_OP_ITEM:-}" =~ ^op://[^/]+/[^/]+$ ]] || die "set FREYA_SIGNING_OP_ITEM=op://<vault>/<item>"
command -v op >/dev/null || die "1Password CLI (op) is not installed"
case "$TARGET" in "$(pwd)"|"$(pwd)"/*) die "the folder must be outside the repository" ;; esac
FIELDS=()
while IFS= read -r f; do FIELDS+=("$f"); done < <(python3 - "${SIGN_BUNDLES[@]}" <<'PY'
import sys
sys.path.insert(0, "tool/lamaral")
import signing
print("\n".join(signing.dir_fields(sys.argv[1:])))
PY
)
[ ${#FIELDS[@]} -eq 10 ] || die "expected 10 fields, got ${#FIELDS[@]}"

read_item() { # <folder>: every field into it, 0600, straight from 1Password to the file
  local f
  for f in "${FIELDS[@]}"; do
    op read --force --file-mode 0600 --out-file "$1/$f" "$FREYA_SIGNING_OP_ITEM/$f" >/dev/null 2>&1 \
      || die "could not read '$f' from the item (1Password unlocked? field present?)"
    [ -s "$1/$f" ] || die "'$f' is empty in the item"
  done
}

new_private_dir() { # <path>: created 0700, excluded from Time Machine before anything is written into it
  ( umask 077; mkdir "$1" ) || die "could not create $1"
  chmod 700 "$1"
  if [ "$(uname -s)" = Darwin ]; then
    tmutil addexclusion "$1" || die "could not exclude $1 from Time Machine"
    [[ "$(tmutil isexcluded "$1")" == *'[Excluded]'* ]] || die "$1 is not excluded from Time Machine"
  fi
}

if [ "$CHECK" = 1 ]; then
  python3 tool/lamaral/signing.py check-dir "$TARGET" "${SIGN_BUNDLES[@]}" || die "the folder is not usable (above)"
  T=$(mktemp -d "${TMPDIR:-/tmp}/freya-fill-check.XXXXXX")
  trap 'rm -rf "$T"' EXIT
  chmod 700 "$T"
  read_item "$T"
  diff_fields=()
  for f in "${FIELDS[@]}"; do
    a=$(shasum -a 256 <"$TARGET/$f" 2>/dev/null || sha256sum <"$TARGET/$f")
    b=$(shasum -a 256 <"$T/$f" 2>/dev/null || sha256sum <"$T/$f")
    [ "${a%% *}" = "${b%% *}" ] || diff_fields+=("$f")
  done
  [ ${#diff_fields[@]} -eq 0 ] || die "the folder differs from the item in: ${diff_fields[*]} (refill it)"
  echo "signing-fill: the folder matches the item (${#FIELDS[@]} fields)"
  exit 0
fi

prove() { # <folder>: the release's own signing setup reads it, imports, checks everything, cleans up
  if [ -n "${FREYA_FILL_PROVE:-}" ]; then
    FREYA_SIGNING_DIR=$1 bash -c "$FREYA_FILL_PROVE"
  else
    # shellcheck disable=SC2016
    env -u FREYA_SIGNING_OP_ITEM FREYA_SIGNING_DIR="$1" \
      bash -c '. tool/lamaral/signing.sh; trap signing_cleanup EXIT; signing_preflight; signing_setup'
  fi
}

NEW="$TARGET.new"
OLD="$TARGET.old"
[ ! -e "$OLD" ] && [ ! -L "$OLD" ] \
  || die "$OLD exists: an earlier fill was interrupted. Check which of the two folders is good, delete the other, run again"
mkdir -p "$(dirname "$TARGET")"
chmod 700 "$(dirname "$TARGET")"
[ ! -L "$TARGET" ] || die "$TARGET is a symlink"
[ ! -L "$NEW" ] || die "$NEW is a symlink"
rm -rf "$NEW"                       # left by an interrupted fill: it may hold secrets, never reused
SWAPPED=0
on_exit() {
  local rc=$?
  if [ "$rc" != 0 ]; then
    rm -rf "$NEW"
    if [ "$SWAPPED" = 1 ]; then
      rm -rf "$TARGET"
      if [ -e "$OLD" ]; then mv "$OLD" "$TARGET"; echo "signing-fill FAILED: the old folder is back in place" >&2
      else echo "signing-fill FAILED: no folder in place now (there was none before)" >&2; fi
    else
      echo "signing-fill FAILED: nothing changed" >&2
    fi
  fi
}
trap on_exit EXIT
trap 'exit 130' INT TERM

new_private_dir "$NEW"
read_item "$NEW"
python3 tool/lamaral/signing.py check-dir "$NEW" "${SIGN_BUNDLES[@]}" || die "the new folder is not usable (above)"
prove "$NEW" || die "the new folder failed the signing setup (above); nothing changed"
SWAPPED=1
[ ! -e "$TARGET" ] || mv "$TARGET" "$OLD"
mv "$NEW" "$TARGET"
if [ "$(uname -s)" = Darwin ]; then
  [[ "$(tmutil isexcluded "$TARGET")" == *'[Excluded]'* ]] || die "$TARGET lost its Time Machine exclusion"
fi
python3 tool/lamaral/signing.py check-dir "$TARGET" "${SIGN_BUNDLES[@]}" || die "the folder is not usable after the move"
prove "$TARGET" || die "the folder failed the signing setup after the move (above)"
rm -rf "$OLD"
SWAPPED=0
echo "signing-fill: $TARGET filled from the item and proven (${#FIELDS[@]} fields)"

#!/usr/bin/env bash
# Fill (or refill) the local signing folder from the 1Password item, for releases with nobody at the Mac
# (FREYA_SIGNING_DIR; plan: unattended-signing-plan.md v2 §5, runbook: health runbooks/freya-release-signing.md).
# Run with Mateus at the Mac: 1Password asks for Touch ID. Once at setup, then after each renewal.
#
# usage: FREYA_SIGNING_OP_ITEM=op://<vault>/<item> tool/lamaral/signing-fill.sh [--check] [<folder>]
#   (no flag)  fill: new folder <folder>.new (0700) → excluded from Time Machine BEFORE any secret goes in → every
#              field read with `op read --out-file` (0600 files, nothing on stdout) → folder checked → proven with
#              the release's own signing setup → old folder moved to <folder>.old, new one into place → proven again
#              → committed: <folder>.old renamed <folder>.trash (that rename is the commit), then deleted. Before the
#              commit, any failure or stop deletes <folder>.new (and the new folder if it was already in place) and
#              puts the old one back; a failed move of the old folder touches it not at all. What is undone is decided
#              from what is on disk. After the commit nothing is undone, and a stop while deleting leaves only
#              <folder>.trash, which the next run deletes.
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
# Path rules (absolute, no . or .., not iCloud Drive or Google Drive) before anything is created or read.
python3 tool/lamaral/signing.py check-path "$TARGET" || die "choose another folder (above)"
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
TRASH="$TARGET.trash"
[ ! -e "$OLD" ] && [ ! -L "$OLD" ] \
  || die "$OLD exists: an earlier fill stopped mid-swap. Check which of $TARGET and $OLD is good (signing-fill.sh --check <folder>), delete the other, run again"
mkdir -p "$(dirname "$TARGET")"
chmod 700 "$(dirname "$TARGET")"
for p in "$TARGET" "$NEW" "$TRASH"; do [ ! -L "$p" ] || die "$p is a symlink"; done
rm -rf "$TRASH"                     # an old folder whose deletion was stopped after a committed fill
rm -rf "$NEW"                       # left by an interrupted fill: it may hold secrets, never reused
# What a stopped or failed run undoes is decided from what is on disk, never from flags set after a rename (a signal
# can land between the two):
#   $TRASH exists           → committed (the old folder was renamed there): the new folder stays.
#   $OLD exists             → not committed: whatever is at $TARGET is the new folder; it goes, $OLD comes back.
#   neither, had an old one → the old folder never moved: untouched.
#   neither, had none       → $TARGET, if there, is the uncommitted new folder: it goes (unless NEW_DONE).
HAD_OLD=0
[ ! -e "$TARGET" ] || HAD_OLD=1
NEW_DONE=0                          # first fill only: the new folder passed its second proof
on_exit() {
  local rc=$?
  [ "$rc" != 0 ] || return 0
  rm -rf "$NEW"
  if [ -e "$TRASH" ] || [ "$NEW_DONE" = 1 ]; then
    echo "signing-fill: stopped after the new folder was in place and proven; it stays. The next run deletes $TRASH if it is still there" >&2
  elif [ -e "$OLD" ]; then
    [ ! -e "$TARGET" ] || rm -rf "$TARGET"
    if mv "$OLD" "$TARGET"; then echo "signing-fill FAILED: the old folder is back in place" >&2
    else echo "signing-fill FAILED: the old folder is at $OLD; move it back to $TARGET" >&2; fi
  elif [ "$HAD_OLD" = 1 ]; then
    echo "signing-fill FAILED: the folder in place was not touched" >&2
  else
    [ ! -e "$TARGET" ] || rm -rf "$TARGET"
    echo "signing-fill FAILED: no folder in place now (there was none before)" >&2
  fi
}
trap on_exit EXIT
trap 'exit 130' INT TERM
trap 'exit 129' HUP           # the terminal or session that runs this closed: undo as for any other stop

new_private_dir "$NEW"
read_item "$NEW"
python3 tool/lamaral/signing.py check-dir "$NEW" "${SIGN_BUNDLES[@]}" || die "the new folder is not usable (above)"
prove "$NEW" || die "the new folder failed the signing setup (above); nothing changed"
[ "$HAD_OLD" = 0 ] || mv "$TARGET" "$OLD" || die "could not move the old folder aside; it is untouched"
mv "$NEW" "$TARGET" || die "could not move the new folder into place"
if [ "$(uname -s)" = Darwin ]; then
  [[ "$(tmutil isexcluded "$TARGET")" == *'[Excluded]'* ]] || die "$TARGET lost its Time Machine exclusion"
fi
python3 tool/lamaral/signing.py check-dir "$TARGET" "${SIGN_BUNDLES[@]}" || die "the folder is not usable after the move"
prove "$TARGET" || die "the folder failed the signing setup after the move (above)"
# Commit: renaming the old folder to $TRASH is the commit (one rename: either $OLD or $TRASH exists). From here the
# new folder stays, whatever happens; a stop while deleting leaves only $TRASH, which the next run removes.
if [ "$HAD_OLD" = 1 ]; then
  mv "$OLD" "$TRASH" || die "could not commit (rename $OLD); the old folder comes back"
  rm -rf "$TRASH" || echo "signing-fill: WARNING: could not delete $TRASH; delete it by hand" >&2
else
  NEW_DONE=1
fi
echo "signing-fill: $TARGET filled from the item and proven (${#FIELDS[@]} fields)"

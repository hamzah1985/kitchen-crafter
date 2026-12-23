#!/usr/bin/env bash
#
# Build an installable Kitchen Crafter .rbz for SketchUp.
#
# An .rbz is a .zip whose ROOT holds exactly TWO entries: the loader
# (kitchen_crafter.rb) and the kitchen_crafter/ implementation
# folder. Extension Warehouse rejects anything else at the root — "Extra files
# found. RBZ package can only contain a single root .rb file and a directory by
# the same name" — so LICENSE ships INSIDE the folder, not beside it.
#
# Usage:
#   ./build_rbz.sh             — plain-source release build (dist/*.rbz)
#   ./build_rbz.sh --plain     — plain-source dev build     (dist/*-dev.rbz)
#   ./build_rbz.sh --publish   — release build that is going to the Warehouse:
#                                refuses to build a version already released,
#                                and records this one so it can never be reused.
#
# Every run bumps the build number. Only --publish consumes a version.
#
set -euo pipefail

# `pwd -W` (Git Bash) yields C:/... — a path both this shell and the native
# Windows ruby/node/python understand. Plain `pwd` gives /c/..., which the
# Windows interpreters cannot open, so the preflight died before it ran.
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && { pwd -W 2>/dev/null || pwd; })"
DIST="$ROOT/dist"
LOADER="kitchen_crafter.rb"
FOLDER="kitchen_crafter"
LICENSE_FILE="$FOLDER/LICENSE"
MODE="release"
PUBLISH="no"

case "${1:-}" in
  "") ;;
  --plain) MODE="plain" ;;
  --publish) PUBLISH="yes" ;;
  *) echo "usage: $0 [--plain|--publish]" >&2; exit 2 ;;
esac
if [[ $# -gt 1 ]]; then
  echo "usage: $0 [--plain|--publish]" >&2
  exit 2
fi

fail() {
  echo "error: $*" >&2
  exit 1
}

require_tool() {
  command -v "$1" >/dev/null 2>&1 || fail "required tool not found: $1"
}

[[ -f "$ROOT/$LOADER" ]] || fail "$ROOT/$LOADER not found"
[[ -f "$ROOT/$LICENSE_FILE" ]] || fail "$ROOT/$LICENSE_FILE not found"
[[ -d "$ROOT/$FOLDER" ]] || fail "$ROOT/$FOLDER not found"
[[ -d "$ROOT/test" ]] || fail "$ROOT/test not found"

require_tool ruby

# The local scripts/version.rb owns VERSION and BUILD, and keeps the dialog's version
# label, "B<n>" badge and ?v= cache-buster in step. Never re-parse the constants
# here — that is how they drift. Every build gets its own build number; with
# --publish the gate refuses a version that has already been released.
# The plugin is also checked out independently from the other extensions, so
# its release metadata tool lives beside this build script. Keeping the path
# local prevents a missing sibling/shared `scripts/` directory from making
# every build fail before preflight starts.
VERSIONS="$ROOT/scripts/version.rb"
[[ -f "$VERSIONS" ]] || fail "$VERSIONS not found"
KEY="kitchen_crafter"
if [[ "$PUBLISH" == "yes" ]]; then
  # Check the release ledger before mutating BUILD. A refused publish must not
  # dirty the source tree or consume a build number.
  ruby "$VERSIONS" gate "$KEY"
fi
ruby "$VERSIONS" bump-build "$KEY"
VERSION="$(ruby "$VERSIONS" get "$KEY" version)"
BUILD="$(ruby "$VERSIONS" get "$KEY" build)"
[[ "$VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "version.rb returned a non-semver version: $VERSION"

require_tool node
require_tool unzip

# On Windows `python3` is usually the Microsoft Store stub, which is on PATH but
# is not an interpreter — it prints an install advert and exits non-zero. Probe
# for one that actually runs instead of trusting the name.
PYTHON=""
for candidate in python3 python py; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -c 'import sys' >/dev/null 2>&1; then
    PYTHON="$candidate"
    break
  fi
done
[[ -n "$PYTHON" ]] || fail "required tool not found: a working python3 (tried python3, python, py)"

# `zip` is not part of a stock Windows / Git-for-Windows install, so the archive
# step falls back to .NET's ZipArchive via PowerShell. Both writers produce the
# same entry set — see pack_candidate() for why the staging tree is pruned first
# rather than passing -x patterns only one of them understands.
ZIP_BACKEND="zip"
if ! command -v zip >/dev/null 2>&1; then
  if command -v powershell >/dev/null 2>&1; then
    ZIP_BACKEND="dotnet"
  else
    fail "required tool not found: zip (and no powershell to fall back on)"
  fi
fi

if grep -Eq 'vendor/modus/modus\.min\.css|bg-panel-background' "$ROOT/$FOLDER/html/dialog.html"; then
  fail "dialog.html still references the retired Modus skin"
fi

echo "Running packaging preflight..."
ruby -c "$ROOT/$LOADER" >/dev/null
while IFS= read -r -d '' source_file; do
  ruby -c "$source_file" >/dev/null
done < <(find "$ROOT/$FOLDER" -type d \( -name 'test' -o -name 'backups' -o \
  -name 'KitchenCrafterData' -o -name '_pre_K_backup_*' \) -prune -o \
  -type f -name '*.rb' ! -name '*-HamzahPC*' ! -name '*.bak' \
  ! -name '*.bak_bugfix*' ! -name '_kc_viewer*_snapshot*' -print0)
# OneDrive conflict copies stay out of the package and out of the live-source
# syntax pass, but they are still source forks that must not silently rot. Check
# their parseability separately without allowing them into the archive.
while IFS= read -r -d '' source_file; do
  case "$source_file" in
    *.rb) ruby -c "$source_file" >/dev/null ;;
    *.js) node --check "$source_file" ;;
  esac
done < <(find "$ROOT/$FOLDER" -type f -name '*-HamzahPC*' -print0)
while IFS= read -r -d '' source_file; do
  node --check "$source_file"
done < <(find "$ROOT/$FOLDER/html" -type d \( -name 'backups' -o \
  -name 'KitchenCrafterData' \) -prune -o \
  -type f -name '*.js' ! -name '*-HamzahPC*' ! -name '*.bak' \
  ! -name '*.bak_bugfix*' ! -name '_kc_viewer*_snapshot*' -print0)
"$PYTHON" -c 'import pathlib, sys; p = pathlib.Path(sys.argv[1]); compile(p.read_bytes(), str(p), "exec")' \
  "$ROOT/verify_rbz.py"
(
  cd "$ROOT"
  ruby -Itest -e 'files = Dir["test/**/*_test.rb"] + Dir["kitchen_crafter/test/**/*_test.rb"]; files.sort.each { |file| require_relative file }'
)
# Browser-side maths that Ruby cannot reach: the 3D pane's picking, snapping and
# run-fit rules. They decide whether a dropped cabinet lands in the right slot,
# so they gate the package the same way the Ruby contract tests do.
while IFS= read -r -d '' js_test; do
  node "$js_test"
done < <(find "$ROOT/test" -type f -name '*_test.js' -print0)

mkdir -p "$DIST"
TMP="$(mktemp -d "$DIST/.build_tmp.XXXXXX")"
cleanup() {
  if [[ -n "${TMP:-}" && -d "$TMP" ]]; then
    case "$TMP" in "$DIST"/.build_tmp.*) ;; *) fail "unsafe staging path: $TMP" ;; esac
    rm -rf -- "$TMP"
  fi
}
trap cleanup EXIT INT TERM

# Warehouse reviewers must receive readable Ruby source. Both modes stage
# the original bytes; only the filename and release ledger behavior differ.
cp -R "$ROOT/$FOLDER" "$TMP/$FOLDER"   # LICENSE travels inside the folder
cp "$ROOT/$LOADER" "$TMP/$LOADER"

if [[ "$MODE" == "plain" ]]; then
  OUT="$DIST/kitchen_crafter-${VERSION}-build${BUILD}-dev.rbz"
  VERIFY_MODE="plain"
else
  OUT="$DIST/kitchen_crafter-${VERSION}-build${BUILD}.rbz"
  VERIFY_MODE="release"
fi

# OneDrive source permissions can be 0700. Both package modes use clean,
# portable metadata without changing source files.
find "$TMP" -type d -exec chmod 755 {} +
find "$TMP" -type f -exec chmod 644 {} +

CANDIDATE="$TMP/.package-candidate.rbz"

# The exclusions are applied to the STAGED TREE, not as archiver patterns: the
# two backends spell those patterns differently, and pruning once here means
# both write byte-identical entry lists. $TMP is a throwaway copy, so removing
# from it never touches the source.
find "$TMP" -name '.DS_Store' -delete
find "$TMP" -name '__MACOSX' -prune -exec rm -rf -- {} +
find "$TMP" -name 'user_presets.json' -delete
find "$TMP" -name 'KitchenCrafterData' -prune -exec rm -rf -- {} +
# OneDrive conflict copies, editor backups, and local safety snapshots are not
# implementation sources. Prune them from the staged copy for both plain and
# release packages; the source files themselves remain untouched.
find "$TMP" -type d -name 'backups' -prune -exec rm -rf -- {} +
find "$TMP" -type d -name '_pre_K_backup_*' -prune -exec rm -rf -- {} +
find "$TMP" -type f -name '*-HamzahPC*' -delete
find "$TMP" -type f -name '*.bak' -delete
find "$TMP" -type f -name '*.bak_bugfix*' -delete
find "$TMP" -type f -name '_kc_viewer*_snapshot*' -delete
# The support folder carries a regression test that is run above but must not
# ship: it defines its own top-level test class and modifies $LOAD_PATH, both of
# which the Extension Warehouse review flags, and it is dead weight in a signed
# package. It is also the only shipped file RuboCop's SketchupRequirements cops
# report offences against.
find "$TMP/$FOLDER" -type d -name 'test' -prune -exec rm -rf -- {} +

if [[ "$ZIP_BACKEND" == "zip" ]]; then
  (cd "$TMP" && zip -r -X "$CANDIDATE" "$LOADER" "$FOLDER" >/dev/null)
else
  echo "zip(1) not present; packaging with .NET ZipArchive..."
  # The staging path is handed over in the environment, not interpolated into
  # the script text: this repo lives under "Bogdan's Plugins", and that
  # apostrophe terminates a PowerShell single-quoted string mid-path.
  KCS_STAGE_DIR="$(cygpath -w "$TMP")" \
  powershell -NoProfile -NonInteractive -File "$(cygpath -w "$ROOT/scripts/pack_rbz.ps1")" \
    || fail "PowerShell packaging failed"
fi

echo "Verifying package against the current source tree..."
if ! "$PYTHON" "$ROOT/verify_rbz.py" --mode "$VERIFY_MODE" "$CANDIDATE"; then
  fail "package verification failed; no release artifact was replaced"
fi

# Publish only a fully verified candidate. Because the staging directory lives
# under dist/, this rename stays on one filesystem and replaces atomically.
mv -f "$CANDIDATE" "$OUT"
cleanup
TMP=""
trap - EXIT INT TERM

if [[ "$MODE" == "plain" ]]; then
  echo "Built (plain/dev): $OUT"
else
  echo "Built (plain-source release): $OUT"
fi

echo
unzip -l "$OUT" | sed -n '1,20p'
echo
echo "Install: SketchUp > Window > Extension Manager > Install Extension > pick the .rbz above"

if [[ "$PUBLISH" == "yes" ]]; then
  ruby "$VERSIONS" publish "$KEY"
  echo "Upload $OUT and type EXACTLY $VERSION into the Warehouse form."
fi

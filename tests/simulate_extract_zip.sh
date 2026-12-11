#!/usr/bin/env bash
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TMP_ROOT"' EXIT
mkdir -p "$TMP_ROOT/bin" "$TMP_ROOT/output"

PYTHON_BIN="$(command -v python3)"
ln -s "$PYTHON_BIN" "$TMP_ROOT/bin/python3"

python3 - "$TMP_ROOT/safe.zip" "$TMP_ROOT/unsafe.zip" <<'PY'
import sys
import zipfile

with zipfile.ZipFile(sys.argv[1], "w") as archive:
    archive.writestr("marketplace-dist/manifest.json", '{"name":"marketplace"}')
    archive.writestr("marketplace-dist/index.js", "export default {};")

with zipfile.ZipFile(sys.argv[2], "w") as archive:
    archive.writestr("../escaped.txt", "must not be written")
PY

# Only python3 is visible in this PATH, so the fallback must be used.
# shellcheck source=scripts/extract_zip.sh
source "$ROOT_DIR/scripts/extract_zip.sh"
PATH="$TMP_ROOT/bin" extract_zip "$TMP_ROOT/safe.zip" "$TMP_ROOT/output"
[[ -s "$TMP_ROOT/output/marketplace-dist/manifest.json" ]]
[[ -s "$TMP_ROOT/output/marketplace-dist/index.js" ]]

if PATH="$TMP_ROOT/bin" extract_zip "$TMP_ROOT/unsafe.zip" "$TMP_ROOT/output" 2>"$TMP_ROOT/unsafe.log"; then
    printf '%s\n' '[FAIL] Unsafe ZIP traversal path was accepted.' >&2
    exit 1
fi
[[ ! -e "$TMP_ROOT/escaped.txt" ]]
grep -Fq 'Unsafe ZIP member path' "$TMP_ROOT/unsafe.log"

printf '%s\n' '[PASS] Python ZIP fallback extracts Marketplace files without unzip.'
printf '%s\n' '[PASS] ZIP traversal entries are rejected.'
#!/usr/bin/env bash
set -Eeuo pipefail
ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TMP_ROOT"' EXIT

bash "$ROOT_DIR/launch.sh" --help | grep -Fq 'single-file edition'
source "$ROOT_DIR/launch.sh"

# Test the Python ZIP fallback with unzip hidden from PATH.
mkdir -p "$TMP_ROOT/bin" "$TMP_ROOT/unpacked"
PYTHON_BIN="$(command -v python3)"
ln -s "$PYTHON_BIN" "$TMP_ROOT/bin/python3"
python3 - "$TMP_ROOT/safe.zip" "$TMP_ROOT/unsafe.zip" <<'PY'
import sys
import zipfile
with zipfile.ZipFile(sys.argv[1], "w") as z:
    z.writestr("marketplace-dist/manifest.json", "{}")
with zipfile.ZipFile(sys.argv[2], "w") as z:
    z.writestr("../escape.txt", "no")
PY
PATH="$TMP_ROOT/bin" extract_zip "$TMP_ROOT/safe.zip" "$TMP_ROOT/unpacked"
[[ -s "$TMP_ROOT/unpacked/marketplace-dist/manifest.json" ]]
if PATH="$TMP_ROOT/bin" extract_zip "$TMP_ROOT/unsafe.zip" "$TMP_ROOT/unpacked" 2>"$TMP_ROOT/zip.log"; then
    printf '%s\n' '[FAIL] ZIP traversal was accepted.' >&2
    exit 1
fi
grep -Fq 'Unsafe ZIP member path' "$TMP_ROOT/zip.log"

# Test the fast-failure GPU retry and confirm it happens only once.
cat > "$TMP_ROOT/flatpak" <<'FLATPAK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$MOCK_LOG"
count=0
[[ ! -f "$MOCK_COUNT" ]] || count="$(cat "$MOCK_COUNT")"
count=$((count + 1))
printf '%s\n' "$count" > "$MOCK_COUNT"
if [[ "$count" == "1" ]]; then exit 42; fi
exit 0
FLATPAK
chmod +x "$TMP_ROOT/flatpak"
export MOCK_LOG="$TMP_ROOT/flatpak.log" MOCK_COUNT="$TMP_ROOT/count"
PATH="$TMP_ROOT:$PATH" run_spotify
[[ "$(cat "$TMP_ROOT/count")" == "2" ]]
grep -Fq 'run --user com.spotify.Client --disable-gpu' "$MOCK_LOG"

printf '%s\n' '[PASS] One-file help, safe ZIP fallback, and fast-failure GPU retry.'

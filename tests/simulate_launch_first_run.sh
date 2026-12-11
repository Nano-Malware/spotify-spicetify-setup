#!/usr/bin/env bash
# Exercise first-run initialization and fast-failure GPU recovery without Flatpak.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TMP_ROOT"' EXIT

setup_case() {
    local case_dir="$1"
    mkdir -p "$case_dir/scripts" "$case_dir/bin" "$case_dir/setup/bin"
    cp "$ROOT_DIR/launch.sh" "$case_dir/launch.sh"

    cat > "$case_dir/scripts/common.sh" <<'COMMON'
#!/usr/bin/env bash
set -Eeuo pipefail
PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
APP_ID="com.spotify.Client"
TARGET_SPOTIFY_VERSION="1.2.52.442.g01893f92"
SETUP_DIR="$TEST_SETUP"
SPICETIFY_BIN="$SETUP_DIR/bin/spicetify"
info() { printf '[INFO] %s\n' "$*"; }
ok() { printf '[ OK ] %s\n' "$*"; }
warn() { printf '[WARN] %s\n' "$*" >&2; }
die() { printf '[FAIL] %s\n' "$*" >&2; exit 1; }
require_command() { command -v "$1" >/dev/null 2>&1 || die "Missing command: $1"; }
init_paths() { mkdir -p "$SETUP_DIR/bin"; }
spotify_is_installed() { return 0; }
spotify_installed_version() { printf '%s\n' "$TARGET_SPOTIFY_VERSION"; }
ensure_user_spotify_installed() { return 0; }
cleanup_spotify_cache_if_low_space() { return 0; }
COMMON
    cat > "$case_dir/scripts/detect.sh" <<'DETECT'
#!/usr/bin/env bash
exit 0
DETECT
    cat > "$case_dir/scripts/recover_spotify_profile.sh" <<'RECOVER'
#!/usr/bin/env bash
exit 0
RECOVER
    cat > "$case_dir/scripts/install_legacy_spotify.sh" <<'INSTALL'
#!/usr/bin/env bash
exit 0
INSTALL
    cat > "$case_dir/scripts/install_spicetify.sh" <<'SPICETIFY_INSTALL'
#!/usr/bin/env bash
exit 0
SPICETIFY_INSTALL
    cat > "$case_dir/scripts/configure_spicetify.sh" <<'CONFIGURE'
#!/usr/bin/env bash
set -Eeuo pipefail
count=0
[[ ! -f "$TEST_STATE/configure-count" ]] || count="$(cat "$TEST_STATE/configure-count")"
count=$((count + 1))
printf '%s\n' "$count" > "$TEST_STATE/configure-count"
if [[ "$count" == "1" ]]; then
    exit 10
fi
exit 0
CONFIGURE
    cat > "$case_dir/bin/flatpak" <<'FLATPAK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$TEST_STATE/flatpak.log"
if [[ "$1" == "run" ]]; then
    count=0
    [[ ! -f "$TEST_STATE/flatpak-run-count" ]] || count="$(cat "$TEST_STATE/flatpak-run-count")"
    count=$((count + 1))
    printf '%s\n' "$count" > "$TEST_STATE/flatpak-run-count"
    if [[ "$count" == "$TEST_FAIL_RUN_AT" ]]; then
        exit "$TEST_FAIL_RUN_STATUS"
    fi
    if [[ "$count" == "$TEST_FAIL_GPU_RUN_AT" ]]; then
        exit "$TEST_FAIL_GPU_RUN_STATUS"
    fi
fi
exit 0
FLATPAK
    chmod +x "$case_dir/bin/flatpak"
}

# A quick first-run failure gets one --disable-gpu retry, then setup continues.
GPU_DIR="$TMP_ROOT/gpu"
GPU_SETUP="$GPU_DIR/setup"
mkdir -p "$GPU_SETUP/bin" "$TMP_ROOT/gpu-state"
touch "$GPU_SETUP/bin/spicetify"
setup_case "$GPU_DIR"
TEST_SETUP="$GPU_SETUP" TEST_STATE="$TMP_ROOT/gpu-state" \
TEST_FAIL_RUN_AT=1 TEST_FAIL_RUN_STATUS=42 \
TEST_FAIL_GPU_RUN_AT=0 TEST_FAIL_GPU_RUN_STATUS=43 \
PATH="$GPU_DIR/bin:$PATH" bash "$GPU_DIR/launch.sh" >"$TMP_ROOT/gpu.log" 2>&1 || {
    cat "$TMP_ROOT/gpu.log"
    printf '%s\n' '[FAIL] GPU fallback did not recover the fast first-run failure.' >&2
    exit 1
}
[[ "$(cat "$TMP_ROOT/gpu-state/flatpak-run-count")" == "3" ]]
[[ "$(cat "$TMP_ROOT/gpu-state/configure-count")" == "2" ]]
grep -Fq 'run --user com.spotify.Client --disable-gpu' "$TMP_ROOT/gpu-state/flatpak.log"
grep -Fq 'Retrying once with --disable-gpu' "$TMP_ROOT/gpu.log"

# A normal successful first-run close must not be relaunched with software rendering.
NORMAL_DIR="$TMP_ROOT/normal"
NORMAL_SETUP="$NORMAL_DIR/setup"
mkdir -p "$NORMAL_SETUP/bin" "$TMP_ROOT/normal-state"
touch "$NORMAL_SETUP/bin/spicetify"
setup_case "$NORMAL_DIR"
TEST_SETUP="$NORMAL_SETUP" TEST_STATE="$TMP_ROOT/normal-state" \
TEST_FAIL_RUN_AT=0 TEST_FAIL_RUN_STATUS=42 \
TEST_FAIL_GPU_RUN_AT=0 TEST_FAIL_GPU_RUN_STATUS=43 \
PATH="$NORMAL_DIR/bin:$PATH" bash "$NORMAL_DIR/launch.sh" >"$TMP_ROOT/normal.log" 2>&1 || {
    cat "$TMP_ROOT/normal.log"
    printf '%s\n' '[FAIL] Normal first-run initialization failed.' >&2
    exit 1
}
[[ "$(cat "$TMP_ROOT/normal-state/flatpak-run-count")" == "2" ]]
if grep -Fq -- '--disable-gpu' "$TMP_ROOT/normal-state/flatpak.log"; then
    printf '%s\n' '[FAIL] A successful Spotify close triggered an unnecessary retry.' >&2
    exit 1
fi

# If the fast retry also fails, preserve its status and show an actionable error.
FAIL_DIR="$TMP_ROOT/fail"
FAIL_SETUP="$FAIL_DIR/setup"
mkdir -p "$FAIL_SETUP/bin" "$TMP_ROOT/fail-state"
touch "$FAIL_SETUP/bin/spicetify"
setup_case "$FAIL_DIR"
if TEST_SETUP="$FAIL_SETUP" TEST_STATE="$TMP_ROOT/fail-state" \
    TEST_FAIL_RUN_AT=1 TEST_FAIL_RUN_STATUS=42 \
    TEST_FAIL_GPU_RUN_AT=2 TEST_FAIL_GPU_RUN_STATUS=43 \
    PATH="$FAIL_DIR/bin:$PATH" bash "$FAIL_DIR/launch.sh" >"$TMP_ROOT/fail.log" 2>&1; then
    cat "$TMP_ROOT/fail.log"
    printf '%s\n' '[FAIL] launch.sh succeeded although both Spotify starts failed.' >&2
    exit 1
fi
grep -Fq 'Spotify exited with status 43 during first-run profile initialization' "$TMP_ROOT/fail.log"
[[ "$(cat "$TMP_ROOT/fail-state/flatpak-run-count")" == "2" ]]

printf '%s\n' '[PASS] Fast first-run failure retries once with --disable-gpu and recovers.'
printf '%s\n' '[PASS] A successful close is not retried, and a failed fallback reports its exit status.'
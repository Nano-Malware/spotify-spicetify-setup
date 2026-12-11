#!/usr/bin/env bash
# Simulate a PC with no compatible system Mesa pair; exact 24.08 Flathub refs must be used.
set -Eeuo pipefail

ROOT_DIR="$(cd -- "$(dirname -- "$0")/.." && pwd -P)"
TMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TMP_ROOT"' EXIT

PROJECT_DIR="$TMP_ROOT/project"
SETUP_DIR="$TMP_ROOT/setup"
SIM_STATE="$TMP_ROOT/state"
mkdir -p "$PROJECT_DIR/scripts" "$SETUP_DIR/spotify-flatpak-repo/objects" "$SIM_STATE" "$TMP_ROOT/bin"
cp "$ROOT_DIR/scripts/common.sh" "$ROOT_DIR/scripts/install_legacy_spotify.sh" "$PROJECT_DIR/scripts/"
printf '%s\n' "$SETUP_DIR" > "$PROJECT_DIR/.setup-dir"
printf '%s\n' 'repo-config' > "$SETUP_DIR/spotify-flatpak-repo/config"
printf '%s\n' 'repo-summary' > "$SETUP_DIR/spotify-flatpak-repo/summary"

cat > "$TMP_ROOT/bin/flatpak" <<'FLATPAK'
#!/usr/bin/env bash
set -Eeuo pipefail
printf '%s\n' "$*" >> "$SIM_STATE/flatpak.log"
command_name="$1"
shift

has_arg() {
    local wanted="$1"
    shift
    local value
    for value in "$@"; do
        [[ "$value" == "$wanted" ]] && return 0
    done
    return 1
}

case "$command_name" in
    remotes)
        printf 'flathub\n'
        [[ ! -f "$SIM_STATE/spotify-remote" ]] || printf 'spotify-legacy\n'
        ;;
    remote-add|remote-modify)
        [[ "$*" != *"spotify-legacy"* ]] || : > "$SIM_STATE/spotify-remote"
        ;;
    remote-info)
        if has_arg --show-commit "$@"; then
            if [[ "$*" == *"24.08extra"* ]]; then
                printf 'flathub-extra-commit\n'
            else
                printf 'flathub-gl-commit\n'
            fi
        elif has_arg --show-ref "$@"; then
            printf 'app/com.spotify.Client/x86_64/stable\n'
        else
            printf '[Extra Data]\nname=spotify.deb\n'
        fi
        ;;
    info)
        scope="user"
        mode=""
        target=""
        for value in "$@"; do
            case "$value" in
                --user) scope="user" ;;
                --system) scope="system" ;;
                --show-runtime) mode="runtime" ;;
                --show-ref) mode="ref" ;;
                --show-origin) mode="origin" ;;
                --show-commit) mode="commit" ;;
                *) target="$value" ;;
            esac
        done
        case "$target" in
            runtime/org.freedesktop.Platform.GL.default/x86_64/24.08|runtime/org.freedesktop.Platform.GL.default/x86_64/24.08extra)
                [[ "$scope" == "user" ]] || exit 1
                if [[ "$target" == *24.08extra ]]; then
                    state_file="$SIM_STATE/user-extra"
                    commit="flathub-extra-commit"
                else
                    state_file="$SIM_STATE/user-gl"
                    commit="flathub-gl-commit"
                fi
                [[ -f "$state_file" ]] || exit 1
                if [[ "$mode" == "commit" ]]; then
                    printf '%s\n' "$commit"
                else
                    printf 'Name: Mesa\nVersion: 25.2.6\n'
                fi
                ;;
            com.spotify.Client)
                [[ "$scope" == "user" && -f "$SIM_STATE/app-installed" ]] || exit 1
                case "$mode" in
                    runtime) printf 'org.freedesktop.Platform/x86_64/24.08\n' ;;
                    ref) printf 'app/com.spotify.Client/x86_64/stable\n' ;;
                    origin) printf 'spotify-legacy\n' ;;
                    *) printf 'Name: Spotify\nVersion: 1.2.52.442.g01893f92\n' ;;
                esac
                ;;
            *) exit 1 ;;
        esac
        ;;
    install)
        if has_arg runtime/org.freedesktop.Platform.GL.default/x86_64/24.08 "$@" &&
           has_arg runtime/org.freedesktop.Platform.GL.default/x86_64/24.08extra "$@"; then
            touch "$SIM_STATE/user-gl" "$SIM_STATE/user-extra"
        elif has_arg com.spotify.Client//stable "$@"; then
            touch "$SIM_STATE/app-installed"
        else
            printf 'unexpected install request: %s\n' "$*" >&2
            exit 2
        fi
        ;;
    uninstall|mask|ps)
        exit 0
        ;;
    *)
        printf 'unsupported simulated Flatpak operation: %s %s\n' "$command_name" "$*" >&2
        exit 2
        ;;
esac
FLATPAK
chmod +x "$TMP_ROOT/bin/flatpak"

export PATH="$TMP_ROOT/bin:$PATH"
export SIM_STATE
if ! bash "$PROJECT_DIR/scripts/install_legacy_spotify.sh" > "$TMP_ROOT/out.log" 2>&1; then
    cat "$TMP_ROOT/out.log"
    printf '%s\n' '[FAIL] Installer did not recover with the exact Flathub Mesa refs.' >&2
    exit 1
fi

[[ -f "$SIM_STATE/user-gl" && -f "$SIM_STATE/user-extra" && -f "$SIM_STATE/app-installed" ]]
printf '%s\n' 'flathub-gl-commit' 'flathub-extra-commit' | cmp - "$SETUP_DIR/.mesa-24.08-pinned"
grep -Fq 'info --system runtime/org.freedesktop.Platform.GL.default/x86_64/24.08' "$SIM_STATE/flatpak.log"
grep -Fq 'install --user --noninteractive --assumeyes flathub runtime/org.freedesktop.Platform.GL.default/x86_64/24.08 runtime/org.freedesktop.Platform.GL.default/x86_64/24.08extra' "$SIM_STATE/flatpak.log"

if grep -E '^(install|uninstall|mask|remote-add|remote-modify).*--system' "$SIM_STATE/flatpak.log"; then
    printf '%s\n' '[FAIL] Installer attempted to modify the system Flatpak installation.' >&2
    exit 1
fi
if grep -Fq 'build-export' "$SIM_STATE/flatpak.log"; then
    printf '%s\n' '[FAIL] Installer attempted to export missing system Mesa files.' >&2
    exit 1
fi

printf '%s\n' '[PASS] Missing system Mesa pair falls back to both exact 24.08 Flathub refs.'
printf '%s\n' '[PASS] Mesa versions and commits are pinned; the system installation is untouched.'
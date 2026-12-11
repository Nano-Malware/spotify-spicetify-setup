#!/usr/bin/env bash
# Self-contained Spotify + Spicetify installer. The runtime has one file.
set -Eeuo pipefail
export LC_ALL=C

PROJECT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
APP_ID="com.spotify.Client"
TARGET_SPOTIFY_VERSION="1.2.52.442.g01893f92"
TARGET_SPOTIFY_RUNTIME="org.freedesktop.Platform/x86_64/24.08"
TARGET_SPOTIFY_REF="app/com.spotify.Client/x86_64/stable"
SPICETIFY_VERSION="2.46.7"
SPICETIFY_ARCHIVE_SHA256="be73b8c82c445f0d5425ef6044d5d46330fb7a3413d81031225c71bba55bb3e2"
SPOTIFY_REPO_ARCHIVE_SHA256="0276c8108e57a34507adef1b0ccde042aae116ca491de02a93e7f54a641de17f"
MARKETPLACE_VERSION="1.0.12"
MARKETPLACE_ARCHIVE_SHA256="43c8ccff189636cf2a8e8b5ca77e87487d22599ff8dc53b692170f92cbbb4e16"
FLATHUB_URL="https://dl.flathub.org/repo/flathub.flatpakrepo"
TEMP_DIRS=()

register_temp_dir() { TEMP_DIRS+=("$1"); }
cleanup_temp_dirs() {
    local path
    for path in "${TEMP_DIRS[@]}"; do
        [[ -n "$path" ]] && rm -rf -- "$path"
    done
}

# shellcheck disable=SC2034,SC2154
set -Eeuo pipefail
trap 'rc=$?; printf "[ERROR] %s:%s: command failed (exit %s): %s\\n" "${BASH_SOURCE[0]}" "$LINENO" "$rc" "$BASH_COMMAND" >&2' ERR

# Flatpak info/version output is localized; parsing it must be deterministic.

APP_ID="com.spotify.Client"
TARGET_SPOTIFY_VERSION="1.2.52.442.g01893f92"
TARGET_SPOTIFY_RUNTIME="org.freedesktop.Platform/x86_64/24.08"
TARGET_SPOTIFY_REF="app/com.spotify.Client/x86_64/stable"
SPICETIFY_VERSION="2.46.7"
SPICETIFY_ARCHIVE_SHA256="be73b8c82c445f0d5425ef6044d5d46330fb7a3413d81031225c71bba55bb3e2"
SPOTIFY_REPO_ARCHIVE_SHA256="0276c8108e57a34507adef1b0ccde042aae116ca491de02a93e7f54a641de17f"
MARKETPLACE_VERSION="1.0.12"
MARKETPLACE_ARCHIVE_SHA256="43c8ccff189636cf2a8e8b5ca77e87487d22599ff8dc53b692170f92cbbb4e16"
FLATHUB_URL="https://dl.flathub.org/repo/flathub.flatpakrepo"

info() { printf '\033[1;34m[INFO]\033[0m %s\n' "$*"; }
ok()   { printf '\033[1;32m[ OK ]\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m[WARN]\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31m[FAIL]\033[0m %s\n' "$*" >&2; exit 1; }

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1. Install it using your system's approved user-space method or ask your administrator."
}

run_with_progress() {
    local label="$1"
    shift
    local log_file
    local status_file
    local pid
    local status
    local started
    local elapsed
    local frame=0
    local width=30
    local block=5
    local travel
    local phase
    local position
    local after
    local bar

    log_file="$(mktemp "$SETUP_DIR/.progress.XXXXXX")"
    status_file="$log_file.status"

    (
        set +e
        "$@" >"$log_file" 2>&1
        status=$?
        printf '%s\n' "$status" >"$status_file"
    ) &
    pid=$!

    started=$SECONDS
    travel=$((width - block))

    if [[ -t 2 ]]; then
        while [[ ! -s "$status_file" ]]; do
            phase=$((frame % (travel * 2)))
            if (( phase > travel )); then
                position=$((travel * 2 - phase))
            else
                position="$phase"
            fi
            after=$((position + block))
            printf -v bar '%*s' "$width" ''
            bar="${bar// /-}"
            bar="${bar:0:position}#####${bar:after}"
            elapsed=$((SECONDS - started))
            printf '\r\033[K  \033[1;35m[%s]\033[0m %-38.38s %02d:%02d' \
                "$bar" "$label" "$((elapsed / 60))" "$((elapsed % 60))" >&2
            sleep 0.12
            frame=$((frame + 1))
        done
    fi

    wait "$pid" || true
    status="$(cat "$status_file")"
    elapsed=$((SECONDS - started))

    if [[ -t 2 ]]; then
        if [[ "$status" == "0" ]]; then
            printf '\r\033[K  \033[1;32m[done]\033[0m %-38.38s %02d:%02d\n' \
                "$label" "$((elapsed / 60))" "$((elapsed % 60))" >&2
        else
            printf '\r\033[K  \033[1;31m[fail]\033[0m %-38.38s %02d:%02d\n' \
                "$label" "$((elapsed / 60))" "$((elapsed % 60))" >&2
        fi
    else
        printf '[%s] %s (%02d:%02d)\n' \
            "$([[ "$status" == "0" ]] && printf OK || printf FAIL)" \
            "$label" "$((elapsed / 60))" "$((elapsed % 60))" >&2
    fi

    if [[ "$status" == "0" ]]; then
        cat "$log_file"
    else
        cat "$log_file" >&2
    fi

    rm -f -- "$log_file" "$status_file"
    return "$status"
}

spotify_is_installed() {
    command -v flatpak >/dev/null 2>&1 || return 1
    flatpak info --user "$APP_ID" >/dev/null 2>&1
}

spotify_installed_version() {
    flatpak info --user "$APP_ID" 2>/dev/null |
        awk '/^[[:space:]]*Version:/ {
            sub(/^[[:space:]]*Version:[[:space:]]*/, "")
            print
            exit
        }'
}

setup_dir_default() {
    local goinfre_user_dir

    goinfre_user_dir="/goinfre/${USER:-$(id -un)}"
    if [[ -d "$goinfre_user_dir" && -w "$goinfre_user_dir" ]] ||
       [[ -d /goinfre && -w /goinfre ]]; then
        printf '%s/spotify-spicetify\n' "$goinfre_user_dir"
    else
        printf '%s/.local/share/spotify-spicetify\n' "$HOME"
    fi
}

setup_dir_candidate() {
    local saved_path=""

    if [[ -n "${SPOTIFY_SETUP_DIR:-}" ]]; then
        printf '%s\n' "$SPOTIFY_SETUP_DIR"
    elif [[ -f "$PROJECT_DIR/.setup-dir" ]]; then
        IFS= read -r saved_path < "$PROJECT_DIR/.setup-dir" || true
        if [[ -n "$saved_path" ]]; then
            printf '%s\n' "$saved_path"
        else
            setup_dir_default
        fi
    else
        setup_dir_default
    fi
}

setup_has_pinned_install() {
    local setup_dir="$1"

    [[ -d "$setup_dir/flatpak/app/$APP_ID" ]]
}

init_paths() {
    SETUP_DIR="$(setup_dir_candidate)"

    [[ -n "$SETUP_DIR" ]] || die "The saved setup directory is empty. Run ./launch.sh to initialize it."
    mkdir -p "$SETUP_DIR"
    [[ -w "$SETUP_DIR" ]] || die "Setup directory is not writable: $SETUP_DIR"

    export SPOTIFY_SETUP_DIR="$SETUP_DIR"
    export FLATPAK_USER_DIR="$SETUP_DIR/flatpak"
    export XDG_CONFIG_HOME="$SETUP_DIR/xdg-config"
    export XDG_CACHE_HOME="$SETUP_DIR/xdg-cache"
    export XDG_DATA_HOME="$SETUP_DIR/xdg-data"
    export XDG_STATE_HOME="$SETUP_DIR/xdg-state"
    export SPICETIFY_CONFIG="$XDG_CONFIG_HOME/spicetify"
    unset SPICETIFY_STATE
    export PATH="$SETUP_DIR/bin:$PATH"

    BIN_DIR="$SETUP_DIR/bin"
    SPICETIFY_BIN="$BIN_DIR/spicetify"
    SPICETIFY_CONFIG_DIR="$XDG_CONFIG_HOME/spicetify"
    SPICETIFY_CONFIG_FILE="$SPICETIFY_CONFIG_DIR/config-xpui.ini"
    PREFS_PATH="$HOME/.var/app/$APP_ID/config/spotify/prefs"

    mkdir -p "$BIN_DIR" "$SPICETIFY_CONFIG_DIR" "$XDG_CACHE_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME"
}

spotify_install_location() {
    flatpak info --user --show-location "$APP_ID" 2>/dev/null
}

spotify_install_path() {
    local location
    location="$(spotify_install_location)" || return 1
    printf '%s/files/extra/share/spotify\n' "${location%/}"
}

ensure_user_spotify_installed() {
    flatpak info --user "$APP_ID" >/dev/null 2>&1 || die "Spotify is not installed in the configured user-level Flatpak installation. Run ./launch.sh."
}

# Remove only Spotify's disposable streaming cache when its profile filesystem
# is critically low on space. Never touch profile settings or login data.
cleanup_spotify_cache_if_low_space() {
    local profile_dir="$HOME/.var/app/$APP_ID"
    local cache_dir="$profile_dir/cache/spotify"
    local minimum_free_kb=$((512 * 1024))
    local available_kb
    local running_apps
    local free_after_kb
    local free_after_mb

    [[ -d "$profile_dir" ]] || return 0
    if [[ -L "$profile_dir" ]]; then
        warn "Spotify profile path is a symlink; skipping automatic cache cleanup."
        return 0
    fi

    available_kb="$(df -Pk "$profile_dir" 2>/dev/null | awk 'NR == 2 { print $4; exit }' || true)"
    if [[ ! "$available_kb" =~ ^[0-9]+$ ]]; then
        warn "Could not determine free space for Spotify's profile; skipping automatic cache cleanup."
        return 0
    fi
    if (( available_kb >= minimum_free_kb )); then
        return 0
    fi

    warn "The filesystem containing Spotify's profile has only $((available_kb / 1024)) MiB free (below 512 MiB)."
    if [[ ! -d "$cache_dir" ]]; then
        warn "Spotify's disposable cache is not present; no profile files were removed."
        return 0
    fi
    if [[ -L "$profile_dir/cache" || -L "$cache_dir" ]]; then
        warn "Spotify cache path is a symlink; skipping automatic cleanup."
        return 0
    fi

    if ! running_apps="$(flatpak ps --columns=application 2>/dev/null)"; then
        warn "Could not confirm whether Spotify is running; leaving its cache untouched."
        return 0
    fi
    if awk -v app="$APP_ID" 'NR > 1 && $1 == app { found = 1 } END { exit !found }' <<< "$running_apps"; then
        warn "Spotify is already running; leaving its cache untouched. Close Spotify and rerun ./launch.sh to retry cleanup."
        return 0
    fi

    info "Clearing only Spotify's disposable streaming cache to recover home-directory space."
    if ! rm -rf -- "$cache_dir"; then
        warn "Could not remove Spotify's cache; no other profile data was touched."
        return 0
    fi

    free_after_kb="$(df -Pk "$profile_dir" 2>/dev/null | awk 'NR == 2 { print $4; exit }' || true)"
    if [[ "$free_after_kb" =~ ^[0-9]+$ ]]; then
        free_after_mb=$((free_after_kb / 1024))
        ok "Spotify cache cleared. The profile filesystem now has about ${free_after_mb} MiB free."
        if (( free_after_kb < minimum_free_kb )); then
            warn "Free space is still below 512 MiB. No other files were deleted; consider removing unrelated files or contacting your administrator."
        fi
    else
        ok "Spotify's disposable cache was cleared."
    fi
}


# Marketplace extraction is also embedded; the Python fallback rejects unsafe ZIP paths.
# Extract a ZIP using unzip, or Python's standard library when unzip is unavailable.
extract_zip() {
    local archive="$1"
    local destination="$2"

    if command -v unzip >/dev/null 2>&1; then
        unzip -q -o "$archive" -d "$destination"
    elif command -v python3 >/dev/null 2>&1; then
        python3 -I - "$archive" "$destination" <<'PY'
import os
import shutil
import stat
import sys
import zipfile
from pathlib import PurePosixPath

archive_name, destination = sys.argv[1:3]
root = os.path.realpath(destination)
os.makedirs(root, exist_ok=True)

with zipfile.ZipFile(archive_name) as archive:
    for member in archive.infolist():
        name = member.filename
        relative = PurePosixPath(name)
        if (
            not name
            or "\x00" in name
            or "\\" in name
            or relative.is_absolute()
            or not relative.parts
            or ".." in relative.parts
        ):
            raise SystemExit("Unsafe ZIP member path: " + repr(name))

        target = os.path.abspath(os.path.join(root, *relative.parts))
        if os.path.commonpath((root, target)) != root:
            raise SystemExit("ZIP member escapes the destination: " + repr(name))

        mode = member.external_attr >> 16
        file_type = stat.S_IFMT(mode)
        if file_type not in (0, stat.S_IFREG, stat.S_IFDIR):
            raise SystemExit("Unsupported ZIP entry type: " + repr(name))

        if member.is_dir() or file_type == stat.S_IFDIR:
            os.makedirs(target, exist_ok=True)
            continue

        os.makedirs(os.path.dirname(target), exist_ok=True)
        with archive.open(member) as source, open(target, "wb") as output:
            shutil.copyfileobj(source, output)
PY
    else
        printf '%s\n' "[FAIL] Marketplace extraction requires either unzip or python3." >&2
        return 1
    fi
}

mesa_version_is_compatible() {
    local version="$1"
    local major
    local minor
    [[ "$version" =~ ^([0-9]+)\.([0-9]+)(\.|$) ]] || return 1
    major="${BASH_REMATCH[1]}"
    minor="${BASH_REMATCH[2]}"
    (( major < 26 || (major == 26 && minor < 1) ))
}

read_mesa_version() {
    local scope="$1"
    local ref="$2"
    flatpak info "$scope" "$ref" 2>/dev/null |
        awk -F': ' '/^[[:space:]]*Version:/ {print $2; exit}'
}

detect_storage() {
    local OS ARCH minimum_kb home_candidate candidate candidate_kb home_kb
    local available_gb candidate_gb home_mb
    # Detect the host and choose a safe project-owned storage location.
    set -Eeuo pipefail
    
    
    require_command uname
    require_command df
    require_command awk
    
    OS="$(uname -s)"
    ARCH="$(uname -m)"
    [[ "$OS" == "Linux" ]] || die "This first version supports Linux only (detected: $OS)."
    [[ "$ARCH" == "x86_64" ]] || die "This Spotify package is built for x86_64, not $ARCH."
    [[ -r /etc/os-release ]] || die "Cannot identify the Linux distribution."
    # shellcheck source=/etc/os-release
    source /etc/os-release
    [[ "${ID:-}" == "ubuntu" || "${ID_LIKE:-}" == *ubuntu* || "${ID_LIKE:-}" == *debian* ]] ||
        warn "This is not a detected Ubuntu/Debian system; Flatpak support may differ."
    
    info "Distribution: ${PRETTY_NAME:-unknown}"
    info "Architecture: $ARCH"
    info "Account: ${USER:-$(id -un)}"
    info "No administrator privileges will be requested by this project."
    
    minimum_kb=$((5 * 1024 * 1024))
    home_candidate="$HOME/.local/share/spotify-spicetify"
    candidate="$(setup_dir_candidate)"
    
    available_kb() {
        df -Pk "$1" | awk 'NR == 2 { print $4; exit }'
    }
    
    prepare_candidate() {
        mkdir -p "$1" 2>/dev/null || return 1
        [[ -w "$1" ]] || return 1
        local free
        free="$(available_kb "$1")" || return 1
        [[ "$free" =~ ^[0-9]+$ ]] || return 1
        printf '%s\n' "$free"
    }
    
    if ! candidate_kb="$(prepare_candidate "$candidate")"; then
        if [[ -n "${SPOTIFY_SETUP_DIR:-}" ]]; then
            die "The explicitly selected setup directory is not writable: $candidate."
        elif setup_has_pinned_install "$candidate"; then
            die "The existing Spotify installation is not writable at $candidate. It was not moved or duplicated; restore write access or set SPOTIFY_SETUP_DIR to that same installation path."
        elif [[ "$candidate" != "$home_candidate" ]] &&
             candidate_kb="$(prepare_candidate "$home_candidate")"; then
            candidate="$home_candidate"
            warn "The preferred setup directory is not writable. Falling back to $candidate."
        else
            die "Cannot create or write to the selected setup directory: $candidate. Choose another writable path with SPOTIFY_SETUP_DIR=/path/to/folder ./launch.sh."
        fi
    fi
    
    if (( candidate_kb < minimum_kb )); then
        if setup_has_pinned_install "$candidate"; then
            candidate_gb=$((candidate_kb / 1024 / 1024))
            warn "The existing pinned installation has only about ${candidate_gb} GiB free at $candidate. Keeping it in place to avoid silently creating a second installation; free at least 5 GiB before updating or repairing it."
        else
            home_kb="$(prepare_candidate "$home_candidate" || true)"
            if [[ "$candidate" != "$home_candidate" &&
                  "$home_kb" =~ ^[0-9]+$ ]] && (( home_kb >= minimum_kb )); then
                candidate="$home_candidate"
                candidate_kb="$home_kb"
                warn "The preferred storage location has less than 5 GiB free. Falling back to $candidate."
            else
                available_gb=$((candidate_kb / 1024 / 1024))
                die "Only about ${available_gb} GiB is free at $candidate; a new installation needs at least 5 GiB. Free space or choose a writable mounted drive with SPOTIFY_SETUP_DIR=/path/to/folder ./launch.sh. Nothing was installed."
            fi
        fi
    fi
    
    printf '%s\n' "$candidate" > "$PROJECT_DIR/.setup-dir"
    export SPOTIFY_SETUP_DIR="$candidate"
    export FLATPAK_USER_DIR="$candidate/flatpak"
    mkdir -p "$FLATPAK_USER_DIR"
    
    available_gb=$((candidate_kb / 1024 / 1024))
    ok "Setup location: $candidate"
    ok "Free space available: approximately ${available_gb} GiB"
    
    home_kb="$(available_kb "$HOME" 2>/dev/null || true)"
    if [[ "$home_kb" =~ ^[0-9]+$ ]] && (( home_kb < 1024 * 1024 )); then
        home_mb=$((home_kb / 1024))
        warn "Your home filesystem has only about ${home_mb} MiB free. Spotify's profile/cache stays under ~/.var/app/$APP_ID and may consume home space. The installer will not move or symlink your login data."
    fi
    if [[ "$candidate" == /goinfre/* ]]; then
        warn "/goinfre may be temporary or cleaned by campus policy. Keep this Git repository outside Goinfre."
    fi
}

install_legacy_spotify() {
    local TARGET_VERSION="$TARGET_SPOTIFY_VERSION"
    local TARGET_RUNTIME="$TARGET_SPOTIFY_RUNTIME"
    local TARGET_REF="$TARGET_SPOTIFY_REF"
    local RELEASE_TAG="spotify-1.2.52.442"
    local REPO_ARCHIVE_NAME="spotify-1.2.52.442-repo.tar.gz"
    local REMOTE_NAME="spotify-legacy"
    local LOCAL_REPO_DIR="$SETUP_DIR/spotify-flatpak-repo"
    local RELEASE_URL="https://github.com/Nano-Malware/spotify-spicetify-setup/releases/download/$RELEASE_TAG"
    local current_version current_runtime current_ref current_origin installed_origin
    local MESA_REF="runtime/org.freedesktop.Platform.GL.default/x86_64/24.08"
    local MESA_EXTRA_REF="runtime/org.freedesktop.Platform.GL.default/x86_64/24.08extra"
    local MESA_PIN_FILE="$SETUP_DIR/.mesa-24.08-pinned"
    local TMP_DIR project_mesa_version project_mesa_extra_version
    local project_mesa_commit project_mesa_extra_commit remote_gl_commit remote_extra_commit
    local system_mesa_version system_mesa_extra_version system_mesa_location system_mesa_extra_location
    local MESA_EXPORT_REPO mesa_bundle mesa_extra_bundle mesa_export_output mesa_export_commit
    local mesa_extra_export_output mesa_extra_export_commit
    local repo_is_valid REPO_URL REMOTE_REF REMOTE_METADATA STAGED_REPO
    local installed_version installed_runtime installed_ref mesa_version mesa_extra_version
    # Install the historical Spotify 1.2.52 build and its matching 24.08 stack.
    set -Eeuo pipefail
    
    init_paths
    
    require_command flatpak
    require_command curl
    require_command sha256sum
    require_command awk
    require_command grep
    require_command tar
    
    TARGET_VERSION="$TARGET_SPOTIFY_VERSION"
    TARGET_RUNTIME="$TARGET_SPOTIFY_RUNTIME"
    TARGET_REF="$TARGET_SPOTIFY_REF"
    RELEASE_TAG="spotify-1.2.52.442"
    REPO_ARCHIVE_NAME="spotify-1.2.52.442-repo.tar.gz"
    REMOTE_NAME="spotify-legacy"
    LOCAL_REPO_DIR="$SETUP_DIR/spotify-flatpak-repo"
    RELEASE_URL="https://github.com/Nano-Malware/spotify-spicetify-setup/releases/download/$RELEASE_TAG"
    
    current_version="$(spotify_installed_version || true)"
    current_runtime="$(flatpak info --user --show-runtime "$APP_ID" 2>/dev/null || true)"
    current_ref="$(flatpak info --user --show-ref "$APP_ID" 2>/dev/null || true)"
    
    if [[ "$current_version" == "$TARGET_VERSION" && "$current_runtime" == "$TARGET_RUNTIME" && "$current_ref" == "$TARGET_REF" ]]; then
        info "The requested Spotify build is already installed: $TARGET_VERSION"
    else
        if flatpak ps --columns=application 2>/dev/null | grep -Fxq "$APP_ID"; then
            die "Spotify is running. Close both system Spotify and the project-owned user installation before replacing the user installation."
        fi
        warn "Freedesktop 24.08 reached end of life in September 2026 and no longer receives normal security updates. This is an intentional compatibility pin."
    fi
    
    if ! flatpak remotes --user --columns=name | grep -Fxq flathub; then
        info "Adding Flathub to the project-owned user installation."
        flatpak remote-add --user --if-not-exists flathub "$FLATHUB_URL"
    fi
    
    # Use full refs so Flatpak resolves only these runtime branches.
    MESA_REF="runtime/org.freedesktop.Platform.GL.default/x86_64/24.08"
    MESA_EXTRA_REF="runtime/org.freedesktop.Platform.GL.default/x86_64/24.08extra"
    MESA_PIN_FILE="$SETUP_DIR/.mesa-24.08-pinned"
    TMP_DIR="$(mktemp -d "$SETUP_DIR/.spotify-legacy.XXXXXX")"
    register_temp_dir "$TMP_DIR"
    
    mesa_version_is_compatible() {
        local version="$1"
        local major
        local minor
    
        [[ "$version" =~ ^([0-9]+)\.([0-9]+)(\.|$) ]] || return 1
        major="${BASH_REMATCH[1]}"
        minor="${BASH_REMATCH[2]}"
        (( major < 26 || (major == 26 && minor < 1) ))
    }
    
    read_mesa_version() {
        local scope="$1"
        local ref="$2"
    
        flatpak info "$scope" "$ref" 2>/dev/null |
            awk -F': ' '/^[[:space:]]*Version:/ {print $2; exit}'
    }
    
    project_mesa_version="$(read_mesa_version --user "$MESA_REF" || true)"
    project_mesa_extra_version="$(read_mesa_version --user "$MESA_EXTRA_REF" || true)"
    project_mesa_commit="$(flatpak info --user --show-commit "$MESA_REF" 2>/dev/null || true)"
    project_mesa_extra_commit="$(flatpak info --user --show-commit "$MESA_EXTRA_REF" 2>/dev/null || true)"
    remote_gl_commit=""
    remote_extra_commit=""
    
    if [[ -n "$project_mesa_commit" && -n "$project_mesa_extra_commit" &&
          "$project_mesa_version" == "$project_mesa_extra_version" ]] &&
       mesa_version_is_compatible "$project_mesa_version"; then
        info "Found compatible project-owned Mesa $project_mesa_version."
    else
        system_mesa_version="$(read_mesa_version --system "$MESA_REF" || true)"
        system_mesa_extra_version="$(read_mesa_version --system "$MESA_EXTRA_REF" || true)"
    
        if [[ -n "$system_mesa_version" &&
              "$system_mesa_version" == "$system_mesa_extra_version" ]] &&
           mesa_version_is_compatible "$system_mesa_version"; then
            system_mesa_location="$(flatpak --system info --show-location "$MESA_REF" 2>/dev/null || true)"
            system_mesa_extra_location="$(flatpak --system info --show-location "$MESA_EXTRA_REF" 2>/dev/null || true)"
            [[ -n "$system_mesa_location" && -d "$system_mesa_location/files" && -f "$system_mesa_location/metadata" ]] ||
                die "Could not read the compatible system Mesa GL deployment."
            [[ -n "$system_mesa_extra_location" && -d "$system_mesa_extra_location/files" && -f "$system_mesa_extra_location/metadata" ]] ||
                die "Could not read the compatible system Mesa GL-extra deployment."
    
            MESA_EXPORT_REPO="$TMP_DIR/mesa-export-repo"
            mesa_bundle="$TMP_DIR/mesa-24.08.flatpak"
            mesa_extra_bundle="$TMP_DIR/mesa-24.08extra.flatpak"
            info "Copying compatible system Mesa $system_mesa_version into the project-owned installation."
    
            mesa_export_output="$(run_with_progress "Exporting Mesa GL deployment" flatpak build-export --runtime --files=files --arch=x86_64 \
                --collection-id=org.flathub.Stable "$MESA_EXPORT_REPO" "$system_mesa_location" 24.08)"
            mesa_export_commit="$(printf '%s\n' "$mesa_export_output" |
                awk -F': ' '/^[[:space:]]*Commit:/ {print $2; exit}')"
            [[ -n "$mesa_export_commit" ]] || die "Could not verify the exported Mesa GL commit."
    
            mesa_extra_export_output="$(run_with_progress "Exporting Mesa GL-extra deployment" flatpak build-export --runtime --files=files --arch=x86_64 \
                --collection-id=org.flathub.Stable "$MESA_EXPORT_REPO" "$system_mesa_extra_location" 24.08extra)"
            mesa_extra_export_commit="$(printf '%s\n' "$mesa_extra_export_output" |
                awk -F': ' '/^[[:space:]]*Commit:/ {print $2; exit}')"
            [[ -n "$mesa_extra_export_commit" ]] || die "Could not verify the exported Mesa GL-extra commit."
    
            run_with_progress "Generating local Mesa repository" flatpak build-update-repo "$MESA_EXPORT_REPO"
            run_with_progress "Bundling Mesa GL extension" flatpak build-bundle --runtime "$MESA_EXPORT_REPO" "$mesa_bundle" \
                org.freedesktop.Platform.GL.default 24.08
            run_with_progress "Bundling Mesa GL-extra extension" flatpak build-bundle --runtime "$MESA_EXPORT_REPO" "$mesa_extra_bundle" \
                org.freedesktop.Platform.GL.default 24.08extra
    
            flatpak mask --user --remove "$MESA_REF" >/dev/null 2>&1 || true
            flatpak mask --user --remove "$MESA_EXTRA_REF" >/dev/null 2>&1 || true
            if flatpak info --user "$MESA_REF" >/dev/null 2>&1; then
                flatpak uninstall --user --noninteractive --assumeyes "$MESA_REF"
            fi
            if flatpak info --user "$MESA_EXTRA_REF" >/dev/null 2>&1; then
                flatpak uninstall --user --noninteractive --assumeyes "$MESA_EXTRA_REF"
            fi
            run_with_progress "Installing Mesa GL extension" flatpak install --user --noninteractive --assumeyes --bundle "$mesa_bundle"
            run_with_progress "Installing Mesa GL-extra extension" flatpak install --user --noninteractive --assumeyes --bundle "$mesa_extra_bundle"
        else
            info "No compatible system Mesa pair found. Checking Flathub with the exact runtime refs."
            remote_gl_commit="$(flatpak remote-info --user --show-commit flathub "$MESA_REF" 2>/dev/null || true)"
            remote_extra_commit="$(flatpak remote-info --user --show-commit flathub "$MESA_EXTRA_REF" 2>/dev/null || true)"
            [[ -n "$remote_gl_commit" && -n "$remote_extra_commit" ]] ||
                die "Flathub does not expose both exact Mesa refs. Refusing an ambiguous install."
    
            flatpak mask --user --remove "$MESA_REF" >/dev/null 2>&1 || true
            flatpak mask --user --remove "$MESA_EXTRA_REF" >/dev/null 2>&1 || true
            if flatpak info --user "$MESA_REF" >/dev/null 2>&1; then
                flatpak uninstall --user --noninteractive --assumeyes "$MESA_REF"
            fi
            if flatpak info --user "$MESA_EXTRA_REF" >/dev/null 2>&1; then
                flatpak uninstall --user --noninteractive --assumeyes "$MESA_EXTRA_REF"
            fi
            run_with_progress "Installing Flathub Mesa GL extensions" flatpak install --user --noninteractive --assumeyes \
                flathub "$MESA_REF" "$MESA_EXTRA_REF"
        fi
    
        project_mesa_version="$(read_mesa_version --user "$MESA_REF" || true)"
        project_mesa_extra_version="$(read_mesa_version --user "$MESA_EXTRA_REF" || true)"
        project_mesa_commit="$(flatpak info --user --show-commit "$MESA_REF" 2>/dev/null || true)"
        project_mesa_extra_commit="$(flatpak info --user --show-commit "$MESA_EXTRA_REF" 2>/dev/null || true)"
        [[ -n "$project_mesa_commit" && -n "$project_mesa_extra_commit" ]] ||
            die "Mesa installation did not produce both expected runtime deployments."
        if [[ -n "$remote_gl_commit" &&
              ( "$project_mesa_commit" != "$remote_gl_commit" ||
                "$project_mesa_extra_commit" != "$remote_extra_commit" ) ]]; then
            flatpak uninstall --user --noninteractive --assumeyes "$MESA_REF" "$MESA_EXTRA_REF" >/dev/null 2>&1 || true
            die "The Flathub Mesa refs changed during installation. Rerun the launcher to resolve them again."
        fi
    fi
    
    if [[ "$project_mesa_version" != "$project_mesa_extra_version" ]]; then
        if [[ -n "$remote_gl_commit" ]]; then
            flatpak uninstall --user --noninteractive --assumeyes "$MESA_REF" "$MESA_EXTRA_REF" >/dev/null 2>&1 || true
        fi
        die "Mesa GL and GL-extra versions do not match: ${project_mesa_version:-missing}/${project_mesa_extra_version:-missing}."
    fi
    if ! mesa_version_is_compatible "$project_mesa_version"; then
        if [[ "$project_mesa_commit" == "$remote_gl_commit" ]]; then
            flatpak uninstall --user --noninteractive --assumeyes "$MESA_REF" "$MESA_EXTRA_REF" >/dev/null 2>&1 || true
        fi
        die "Mesa ${project_mesa_version} is too new for the older AMD DRM 3.42 compatibility target. Refusing to use it."
    fi
    
    printf '%s\n%s\n' "$project_mesa_commit" "$project_mesa_extra_commit" > "$MESA_PIN_FILE.tmp"
    mv -- "$MESA_PIN_FILE.tmp" "$MESA_PIN_FILE"
    mesa_version="$project_mesa_version"
    mesa_extra_version="$project_mesa_extra_version"
    info "Verified project-owned Mesa $mesa_version / $mesa_extra_version and recorded both commits."
    repo_is_valid=0
    if [[ -f "$LOCAL_REPO_DIR/config" && -s "$LOCAL_REPO_DIR/summary" && -d "$LOCAL_REPO_DIR/objects" ]]; then
        repo_is_valid=1
    fi
    
    if [[ "$repo_is_valid" != "1" ]]; then
        info "The project-owned Spotify repository is missing or incomplete. Downloading the verified archive."
        if ! run_with_progress "Downloading Spotify Flatpak repository" curl --fail --location --retry 3 --retry-delay 2 --silent --show-error "$RELEASE_URL/$REPO_ARCHIVE_NAME" -o "$TMP_DIR/$REPO_ARCHIVE_NAME"; then
            die "The Spotify $TARGET_VERSION repository archive is not available yet. Check the GitHub Actions build workflow: https://github.com/Nano-Malware/spotify-spicetify-setup/actions"
        fi
        if ! printf '%s  %s\n' "$SPOTIFY_REPO_ARCHIVE_SHA256" "$TMP_DIR/$REPO_ARCHIVE_NAME" |
            sha256sum --check --status -; then
            die "The Spotify Flatpak repository archive failed its pinned SHA-256 check. Refusing to extract it."
        fi
        ok "Spotify Flatpak repository archive SHA-256 verified."
    
        if ! tar -tzf "$TMP_DIR/$REPO_ARCHIVE_NAME" | awk '
            $0 !~ /^spotify-flatpak-repo(\/|$)/ || $0 ~ /^\// || $0 ~ /(^|\/)\.\.(\/|$)/ { bad = 1 }
            END { exit bad }
        '; then
            die "The repository archive contains an unexpected or unsafe path."
        fi
    
        mkdir -p "$TMP_DIR/extracted"
        tar --no-same-owner --no-same-permissions -xzf "$TMP_DIR/$REPO_ARCHIVE_NAME" -C "$TMP_DIR/extracted"
        STAGED_REPO="$TMP_DIR/extracted/spotify-flatpak-repo"
        [[ -f "$STAGED_REPO/config" && -s "$STAGED_REPO/summary" && -d "$STAGED_REPO/objects" ]] ||
            die "The downloaded archive does not contain a complete Flatpak repository."
    
        rm -rf -- "$LOCAL_REPO_DIR"
        mv -- "$STAGED_REPO" "$LOCAL_REPO_DIR"
    fi
    
    REPO_URL="file://$LOCAL_REPO_DIR"
    if flatpak remotes --user --columns=name | grep -Fxq "$REMOTE_NAME"; then
        flatpak remote-modify --user --no-gpg-verify --url="$REPO_URL" "$REMOTE_NAME"
    else
        info "Registering the project-owned Spotify repository in the project-owned Flatpak installation."
        flatpak remote-add --user --no-gpg-verify "$REMOTE_NAME" "$REPO_URL"
    fi
    
    if ! REMOTE_REF="$(flatpak remote-info --user --show-ref "$REMOTE_NAME" "$APP_ID//stable")"; then
        die "The local Spotify repository does not expose the expected stable application ref."
    fi
    [[ "$REMOTE_REF" == "$TARGET_REF" ]] ||
        die "Unexpected application ref in the local Spotify repository: $REMOTE_REF"
    
    if ! REMOTE_METADATA="$(flatpak remote-info --user --show-metadata "$REMOTE_NAME" "$APP_ID//stable")"; then
        die "Could not read Spotify's Flatpak metadata from the local repository."
    fi
    printf '%s\n' "$REMOTE_METADATA" | grep -Fq '[Extra Data]' ||
        die "Spotify's extra-data metadata is missing from the local Flatpak repository."
    
    current_origin="$(flatpak info --user --show-origin "$APP_ID" 2>/dev/null || true)"
    if [[ "$current_version" != "$TARGET_VERSION" ||
          "$current_runtime" != "$TARGET_RUNTIME" ||
          "$current_ref" != "$TARGET_REF" ||
          "$current_origin" != "$REMOTE_NAME" ]]; then
        if flatpak ps --columns=application 2>/dev/null | grep -Fxq "$APP_ID"; then
            die "Spotify is running. Close it before replacing the project-owned user installation."
        fi
    
        flatpak mask --user --remove "$APP_ID" >/dev/null 2>&1 || true
        if flatpak info --user "$APP_ID" >/dev/null 2>&1; then
            info "Replacing the existing project-owned Spotify app. Your profile and login data are kept."
            flatpak uninstall --user --noninteractive --assumeyes "$APP_ID"
        fi
    
        info "Installing Spotify $TARGET_VERSION from the verified local Flatpak repository..."
        run_with_progress "Installing Spotify $TARGET_VERSION" flatpak install --user --noninteractive --assumeyes "$REMOTE_NAME" "$APP_ID//stable"
    
        installed_origin="$(flatpak info --user --show-origin "$APP_ID")"
        [[ "$installed_origin" == "$REMOTE_NAME" ]] ||
            die "Spotify was installed from unexpected origin '$installed_origin', not '$REMOTE_NAME'."
    else
        info "The requested Spotify build is already installed from the verified project repository."
    fi
    
    installed_version="$(spotify_installed_version || true)"
    installed_runtime="$(flatpak info --user --show-runtime "$APP_ID" 2>/dev/null || true)"
    installed_ref="$(flatpak info --user --show-ref "$APP_ID" 2>/dev/null || true)"
    printf '\nInstalled Spotify version: %s\n' "${installed_version:-unknown}"
    printf 'Installed runtime: %s\n' "${installed_runtime:-unknown}"
    printf 'Installed ref: %s\n' "${installed_ref:-unknown}"
    printf 'Project-owned Mesa: %s\n' "$mesa_version"
    
    [[ "$installed_version" == "$TARGET_VERSION" ]] ||
        die "Spotify version verification failed; expected $TARGET_VERSION."
    [[ "$installed_runtime" == "$TARGET_RUNTIME" ]] ||
        die "Spotify runtime verification failed; expected $TARGET_RUNTIME."
    [[ "$installed_ref" == "$TARGET_REF" ]] ||
        die "Spotify ref verification failed; expected $TARGET_REF."
    
    # Keep this historical version pinned in the project-owned user installation.
    flatpak mask --user "$APP_ID"
    flatpak mask --user "$MESA_REF"
    if flatpak info --user "$MESA_EXTRA_REF" >/dev/null 2>&1; then
        flatpak mask --user "$MESA_EXTRA_REF"
    fi
    ok "Spotify $TARGET_VERSION and its compatible 24.08 Mesa stack are installed and pinned in the project-owned user installation."
}

install_spicetify_cli() {
    local ARCHIVE_NAME ARCHIVE_URL TMP_DIR ARCHIVE_PATH EXTRACT_DIR installed_cli_version directory
    # Install a checksum-verified Spicetify CLI release into the project setup.
    set -Eeuo pipefail
    
    init_paths
    
    require_command curl
    require_command sha256sum
    require_command tar
    require_command chmod
    require_command tail
    require_command tr
    require_command awk
    
    ARCHIVE_NAME="spicetify-${SPICETIFY_VERSION}-linux-amd64.tar.gz"
    ARCHIVE_URL="https://github.com/spicetify/cli/releases/download/v${SPICETIFY_VERSION}/${ARCHIVE_NAME}"
    TMP_DIR="$(mktemp -d "$SETUP_DIR/.spicetify-install.XXXXXX")"
    register_temp_dir "$TMP_DIR"
    ARCHIVE_PATH="$TMP_DIR/$ARCHIVE_NAME"
    EXTRACT_DIR="$TMP_DIR/extracted"
    
    if [[ -x "$SPICETIFY_BIN" ]]; then
        installed_cli_version="$("$SPICETIFY_BIN" --version 2>/dev/null | tail -n 1 | tr -d '\r')"
        if [[ "$installed_cli_version" == "v$SPICETIFY_VERSION" ||
              "$installed_cli_version" == "$SPICETIFY_VERSION" ]]; then
            ok "Pinned Spicetify CLI $SPICETIFY_VERSION is already installed."
            return 0
        fi
        warn "Replacing Spicetify CLI ${installed_cli_version:-unknown} with the repository-pinned version $SPICETIFY_VERSION."
    fi
    
    info "Downloading the official Spicetify CLI $SPICETIFY_VERSION release."
    run_with_progress "Downloading Spicetify CLI $SPICETIFY_VERSION" \
        curl --fail --location --retry 3 --retry-delay 2 --silent --show-error \
        "$ARCHIVE_URL" -o "$ARCHIVE_PATH"
    [[ -s "$ARCHIVE_PATH" ]] || die "The Spicetify release archive is empty."
    
    if ! printf '%s  %s\n' "$SPICETIFY_ARCHIVE_SHA256" "$ARCHIVE_PATH" |
        sha256sum --check --status -; then
        die "Spicetify CLI archive checksum verification failed. Refusing to extract it."
    fi
    ok "Spicetify CLI archive SHA-256 verified."
    
    if ! tar -tzf "$ARCHIVE_PATH" | awk '
        $0 ~ /^\// || $0 ~ /(^|\/)\.\.(\/|$)/ { bad = 1 }
        END { exit bad }
    '; then
        die "The Spicetify release archive contains an unsafe path."
    fi
    
    mkdir -p "$EXTRACT_DIR"
    tar --no-same-owner --no-same-permissions -xzf "$ARCHIVE_PATH" -C "$EXTRACT_DIR"
    [[ -x "$EXTRACT_DIR/spicetify" ]] ||
        die "The verified Spicetify archive does not contain its expected Linux executable."
    for directory in CustomApps Extensions Themes jsHelper; do
        [[ -d "$EXTRACT_DIR/$directory" ]] ||
            die "The verified Spicetify archive is missing its expected $directory directory."
    done
    
    # Replace only files owned by the CLI distribution. User Marketplace apps
    # and themes live in the separate project XDG config directory and are kept.
    rm -rf -- "$BIN_DIR/spicetify" "$BIN_DIR/CustomApps" "$BIN_DIR/Extensions" \
        "$BIN_DIR/Themes" "$BIN_DIR/jsHelper" "$BIN_DIR/globals.d.ts" "$BIN_DIR/css-map.json"
    cp -a "$EXTRACT_DIR/." "$BIN_DIR/"
    chmod 0755 "$SPICETIFY_BIN"
    
    installed_cli_version="$("$SPICETIFY_BIN" --version 2>/dev/null | tail -n 1 | tr -d '\r')"
    [[ "$installed_cli_version" == "v$SPICETIFY_VERSION" ||
       "$installed_cli_version" == "$SPICETIFY_VERSION" ]] ||
        die "Downloaded Spicetify version verification failed. Expected $SPICETIFY_VERSION, got ${installed_cli_version:-unknown}."
    
    ok "Official Spicetify CLI $SPICETIFY_VERSION installed to $BIN_DIR"
    "$SPICETIFY_BIN" --version
}

configure_spicetify() {
    local installed_version SPOTIFY_PATH marketplace_tmp
    local MARKETPLACE_APP_DIR MARKETPLACE_THEME_DIR MARKETPLACE_ZIP_URL MARKETPLACE_COLOR_URL
    local current_apps apps_compact current_theme prefs_version cli_version config_hash APPLIED_MARKER
    local apps_dir marketplace_entry spotify_is_patched
    # Configure and apply Spicetify to the project-owned Spotify installation.
    set -Eeuo pipefail
    
    init_paths
    
    [[ -x "$SPICETIFY_BIN" ]] || die "Spicetify CLI is missing at $SPICETIFY_BIN. Run ./launch.sh first."
    ensure_user_spotify_installed
    require_command curl
    require_command sha256sum
    require_command awk
    require_command grep
    
    spicetify_cmd() {
        env -u SPICETIFY_STATE \
            XDG_CONFIG_HOME="$XDG_CONFIG_HOME" \
            XDG_CACHE_HOME="$XDG_CACHE_HOME" \
            XDG_STATE_HOME="$XDG_STATE_HOME" \
            SPICETIFY_CONFIG="$SPICETIFY_CONFIG_DIR" \
            "$SPICETIFY_BIN" "$@"
    }
    
    installed_version="$(spotify_installed_version || true)"
    [[ "$installed_version" == "$TARGET_SPOTIFY_VERSION" ]] ||
        die "Spicetify setup expected Spotify $TARGET_SPOTIFY_VERSION, found ${installed_version:-unknown}."
    
    SPOTIFY_PATH="$(spotify_install_path)" ||
        die "Could not determine the project-owned Spotify installation path."
    [[ -d "$SPOTIFY_PATH/Apps" ]] ||
        die "Spotify's Apps directory is missing: $SPOTIFY_PATH/Apps"
    [[ -w "$SPOTIFY_PATH" && -w "$SPOTIFY_PATH/Apps" ]] ||
        die "Spotify's project-owned application files are not writable by this user."
    mkdir -p "$(dirname -- "$PREFS_PATH")"
    
    spicetify_cmd config spotify_path "$SPOTIFY_PATH" >/dev/null
    spicetify_cmd config prefs_path "$PREFS_PATH" >/dev/null
    spicetify_cmd config check_spicetify_update 0 >/dev/null
    
    ini_value() {
        local section="$1"
        local key="$2"
    
        awk -v wanted_section="$section" -v wanted_key="$key" '
            /^\[/ {
                active = ($0 == "[" wanted_section "]")
                next
            }
            active {
                line = $0
                sub(/^[[:space:]]*/, "", line)
                if (line == "" || line ~ /^[;#]/)
                    next
                split(line, pair, "=")
                name = pair[1]
                gsub(/[[:space:]]/, "", name)
                if (name == wanted_key) {
                    value = substr(line, index(line, "=") + 1)
                    sub(/^[[:space:]]*/, "", value)
                    sub(/[[:space:]]*$/, "", value)
                    print value
                    exit
                }
            }
        ' "$SPICETIFY_CONFIG_FILE"
    }
    
    MARKETPLACE_APP_DIR="$SPICETIFY_CONFIG_DIR/CustomApps/marketplace"
    MARKETPLACE_THEME_DIR="$SPICETIFY_CONFIG_DIR/Themes/marketplace"
    MARKETPLACE_ZIP_URL="https://github.com/spicetify/marketplace/releases/download/v${MARKETPLACE_VERSION}/marketplace.zip"
    MARKETPLACE_COLOR_URL="https://raw.githubusercontent.com/spicetify/marketplace/v${MARKETPLACE_VERSION}/resources/color.ini"
    
    if [[ ! -s "$MARKETPLACE_APP_DIR/manifest.json" || ! -s "$MARKETPLACE_APP_DIR/index.js" ]]; then
        [[ ! -e "$MARKETPLACE_APP_DIR" ]] ||
            die "Marketplace exists but is incomplete at $MARKETPLACE_APP_DIR. Refusing to overwrite it."
        marketplace_tmp="$(mktemp -d "$SETUP_DIR/.marketplace.XXXXXX")"
        register_temp_dir "$marketplace_tmp"
        mkdir -p "$marketplace_tmp/unpacked" "$SPICETIFY_CONFIG_DIR/CustomApps"
        info "Marketplace is missing; downloading its official release."
        run_with_progress "Downloading Spicetify Marketplace" \
            curl --fail --location --retry 3 --retry-delay 2 --silent --show-error \
            "$MARKETPLACE_ZIP_URL" -o "$marketplace_tmp/marketplace.zip"
        if ! printf '%s  %s\n' "$MARKETPLACE_ARCHIVE_SHA256" "$marketplace_tmp/marketplace.zip" |
            sha256sum --check --status -; then
            die "Marketplace $MARKETPLACE_VERSION archive checksum verification failed. Refusing to extract it."
        fi
        ok "Marketplace $MARKETPLACE_VERSION archive SHA-256 verified."
        run_with_progress "Extracting Spicetify Marketplace" \
            extract_zip "$marketplace_tmp/marketplace.zip" "$marketplace_tmp/unpacked"
        [[ -s "$marketplace_tmp/unpacked/marketplace-dist/manifest.json" &&
           -s "$marketplace_tmp/unpacked/marketplace-dist/index.js" ]] ||
            die "The Marketplace archive did not contain the expected application files."
        mv -- "$marketplace_tmp/unpacked/marketplace-dist" "$MARKETPLACE_APP_DIR"
        rm -rf -- "$marketplace_tmp"
        ok "Spicetify Marketplace installed."
    else
        info "Spicetify Marketplace is already installed."
    fi
    
    mkdir -p "$MARKETPLACE_THEME_DIR"
    if [[ ! -s "$MARKETPLACE_THEME_DIR/color.ini" ]]; then
        info "Installing the Marketplace placeholder theme."
        run_with_progress "Downloading Marketplace theme settings" \
            curl --fail --location --retry 3 --retry-delay 2 --silent --show-error \
            "$MARKETPLACE_COLOR_URL" -o "$MARKETPLACE_THEME_DIR/color.ini"
    fi
    
    current_apps="$(ini_value AdditionalOptions custom_apps)"
    apps_compact="${current_apps//[[:space:]]/}"
    case "|$apps_compact|" in
        *"|marketplace|"*) ;;
        *)
            if [[ -n "$current_apps" ]]; then
                current_apps="$current_apps|marketplace"
            else
                current_apps="marketplace"
            fi
            spicetify_cmd config custom_apps "$current_apps" >/dev/null
            ;;
    esac
    
    current_theme="$(ini_value Setting current_theme)"
    if [[ -z "$current_theme" ]]; then
        spicetify_cmd config current_theme marketplace >/dev/null
    fi
    spicetify_cmd config inject_css 1 >/dev/null
    spicetify_cmd config replace_colors 1 >/dev/null
    
    if [[ ! -s "$PREFS_PATH" ]]; then
        warn "Spotify has not created its preferences yet. The launcher must open Spotify once, then it will finish Spicetify setup after you close Spotify."
        return 10
    fi
    [[ -r "$PREFS_PATH" && -w "$PREFS_PATH" ]] ||
        die "Spotify preferences are not readable and writable: $PREFS_PATH"
    
    prefs_version="$(awk -F= '$1 == "app.last-launched-version" {
        value = $2
        gsub(/^[[:space:]]*"/, "", value)
        gsub(/"[[:space:]]*$/, "", value)
        print value
        exit
    }' "$PREFS_PATH")"
    if [[ "$prefs_version" != "$installed_version" ]]; then
        warn "Spotify preferences record ${prefs_version:-no version}, but the pinned app is $installed_version. The launcher must open the pinned Spotify once, then finish Spicetify setup after you close it."
        return 10
    fi
    
    cli_version="$(spicetify_cmd --version | tail -n 1 | tr -d '\r')"
    config_hash="$(sha256sum "$SPICETIFY_CONFIG_FILE" | awk '{print $1}')"
    APPLIED_MARKER="$SETUP_DIR/.spicetify-applied"
    
    apps_dir="$SPOTIFY_PATH/Apps"
    marketplace_entry="$apps_dir/xpui/spicetify-routes-marketplace.js"
    spotify_is_patched=0
    if [[ -s "$marketplace_entry" ]]; then
        spotify_is_patched=1
    fi
    
    if [[ "$spotify_is_patched" == "1" &&
          -f "$APPLIED_MARKER" &&
          "$(sed -n '1p' "$APPLIED_MARKER")" == "$installed_version" &&
          "$(sed -n '2p' "$APPLIED_MARKER")" == "$cli_version" &&
          "$(sed -n '3p' "$APPLIED_MARKER")" == "$config_hash" &&
          "$(sed -n '4p' "$APPLIED_MARKER")" == "$MARKETPLACE_VERSION" ]]; then
        ok "Spicetify and Marketplace are already applied to Spotify $installed_version; skipping patching."
        return 0
    fi
    
    if flatpak ps --columns=application 2>/dev/null | grep -Fxq "$APP_ID"; then
        die "Spotify is currently running. Close every Spotify window completely, then run ./launch.sh again to apply Spicetify safely."
    fi
    
    reinstall_pinned_spotify() {
        if flatpak ps --columns=application 2>/dev/null | grep -Fxq "$APP_ID"; then
            die "Spotify is running. Close it before repairing its project-owned app files."
        fi
    
        install_legacy_spotify ||
            die "Could not prepare the verified local Spotify source for recovery."
    
        flatpak remotes --user --columns=name | grep -Fxq spotify-legacy ||
            die "The installer completed without registering the verified spotify-legacy Flatpak remote."
    
        warn "Spicetify found modified Spotify files without a usable native state. Reinstalling only the pinned project-owned app; your Spotify profile and login data are kept."
        flatpak mask --user --remove "$APP_ID" >/dev/null 2>&1 || true
        run_with_progress "Removing damaged pinned Spotify app" \
            flatpak uninstall --user --noninteractive --assumeyes "$APP_ID" ||
            die "Could not remove the damaged project-owned Spotify app."
        run_with_progress "Reinstalling pinned Spotify app" \
            flatpak install --user --noninteractive --assumeyes spotify-legacy "$APP_ID//stable" ||
            die "Could not reinstall the pinned Spotify app from the project's verified local repository."
    
        [[ "$(spotify_installed_version)" == "$TARGET_SPOTIFY_VERSION" ]] ||
            die "The repaired Spotify installation does not match the pinned version."
    
        flatpak mask --user "$APP_ID"
        SPOTIFY_PATH="$(spotify_install_path)" ||
            die "Could not locate the reinstalled project-owned Spotify app."
        apps_dir="$SPOTIFY_PATH/Apps"
        marketplace_entry="$apps_dir/xpui/spicetify-routes-marketplace.js"
        spicetify_cmd config spotify_path "$SPOTIFY_PATH" >/dev/null
    }
    
    run_spicetify_with_repair() {
        local action="$1"
        local output
        local status
    
        if [[ "$action" == "apply" ]]; then
            if output="$(spicetify_cmd apply --no-restart 2>&1)"; then
                printf '%s\n' "$output"
                return 0
            else
                status=$?
            fi
        else
            if output="$(spicetify_cmd backup apply --no-restart 2>&1)"; then
                printf '%s\n' "$output"
                return 0
            else
                status=$?
            fi
        fi
    
        printf '%s\n' "$output" >&2
        if [[ "$output" != *"You haven't backed up and Spotify cannot be backed up at this state"* ]]; then
            return "$status"
        fi
    
        reinstall_pinned_spotify
        run_with_progress "Applying Spicetify to clean Spotify" \
            spicetify_cmd backup apply --no-restart ||
            die "Spicetify still could not apply after reinstalling the clean pinned Spotify app."
    }
    
    if [[ "$spotify_is_patched" == "1" ]]; then
        info "Updating the existing Spicetify patch."
        run_spicetify_with_repair apply ||
            die "Spicetify apply failed. See the CLI output above."
    else
        info "First Spicetify setup: using Spicetify's native first-time command."
        run_spicetify_with_repair backup-apply ||
            die "Spicetify's first-time setup failed. See the CLI output above."
    fi
    
    [[ -s "$marketplace_entry" ]] ||
        die "Spicetify finished without creating the Marketplace route. The patch was not marked as complete."
    
    config_hash="$(sha256sum "$SPICETIFY_CONFIG_FILE" | awk '{print $1}')"
    printf '%s\n%s\n%s\n%s\n' "$installed_version" "$cli_version" "$config_hash" "$MARKETPLACE_VERSION" > "$APPLIED_MARKER.tmp"
    mv -- "$APPLIED_MARKER.tmp" "$APPLIED_MARKER"
    ok "Spicetify and Marketplace are applied to Spotify $installed_version."
}

recover_spotify_profile() {
    local running_rows runtime_dir profile_cache lock_name lock_path target answer
    local info_file app_path stopped attempt instance_id other_installation_running=0
    local -a spotify_instances project_instances stale_links
    # Stop the project-owned Spotify instance and recover stale Chromium locks
    # left in the shared Spotify profile when moving between 42 workstations.
    set -Eeuo pipefail
    
    init_paths
    
    require_command awk
    require_command readlink
    require_command sleep
    
    read_running_instances() {
        flatpak ps --columns=instance,application 2>/dev/null ||
            die "Could not inspect running Flatpak instances. Refusing to modify Spotify's shared profile."
    }
    
    running_rows="$(read_running_instances)"
    mapfile -t spotify_instances < <(
        awk -v app="$APP_ID" 'NR > 1 && $2 == app { print $1 }' <<< "$running_rows"
    )
    
    project_instances=()
    other_installation_running=0
    runtime_dir="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
    
    for instance_id in "${spotify_instances[@]}"; do
        info_file="$runtime_dir/.flatpak/$instance_id/info"
        [[ -r "$info_file" ]] ||
            die "Spotify instance $instance_id is running, but its Flatpak metadata cannot be read. Close Spotify manually and rerun the launcher."
    
        app_path="$(awk -F= '
            /^\[Instance\]$/ { in_instance = 1; next }
            /^\[/ && in_instance { exit }
            in_instance && $1 == "app-path" {
                sub(/^[^=]*=/, "")
                print
                exit
            }
        ' "$info_file")"
    
        case "$app_path" in
            "$FLATPAK_USER_DIR/app/$APP_ID/"*)
                project_instances+=("$instance_id")
                ;;
            *)
                warn "Spotify is also running from another Flatpak installation (instance $instance_id, app path: ${app_path:-unknown}). Leaving that instance untouched."
                other_installation_running=1
                ;;
        esac
    done
    
    for instance_id in "${project_instances[@]}"; do
        warn "Spotify is already running from this project's Flatpak installation. Stopping local instance $instance_id before setup."
        flatpak kill --user "$APP_ID" "$instance_id" ||
            die "Could not stop project-owned Spotify instance $instance_id."
    
        stopped=0
        for ((attempt = 0; attempt < 15; attempt++)); do
            running_rows="$(read_running_instances)"
            if ! awk -v id="$instance_id" 'NR > 1 && $1 == id { found = 1 } END { exit !found }' <<< "$running_rows"; then
                stopped=1
                break
            fi
            sleep 1
        done
    
        [[ "$stopped" == "1" ]] ||
            die "Spotify instance $instance_id did not stop. Close it manually before rerunning ./launch.sh."
        ok "Stopped the existing project-owned Spotify instance."
    done
    
    if [[ "$other_installation_running" == "1" ]]; then
        die "Another Spotify installation is still running on this workstation. Close it manually before rerunning ./launch.sh; it was not killed."
    fi
    
    profile_cache="$HOME/.var/app/$APP_ID/cache/spotify"
    [[ -d "$profile_cache" ]] || return 0
    
    lock_names=(SingletonLock SingletonCookie SingletonSocket)
    stale_links=()
    
    for lock_name in "${lock_names[@]}"; do
        lock_path="$profile_cache/$lock_name"
    
        if [[ -L "$lock_path" ]]; then
            target="$(readlink -- "$lock_path" 2>/dev/null || printf unknown)"
            warn "Found Chromium singleton symlink: $lock_name -> $target"
            stale_links+=("$lock_name")
        elif [[ -e "$lock_path" ]]; then
            warn "Found a non-symlink Chromium singleton path: $lock_path. Leaving it untouched."
        fi
    done
    
    (("${#stale_links[@]}" > 0)) || return 0
    
    warn "Spotify's profile may be shared with another 42 workstation. Its lock symlinks can belong to a still-running Spotify session elsewhere."
    if ! read -r -p "Have you completely closed Spotify on every other 42 workstation? [y/N] " answer; then
        answer=""
    fi
    
    case "$answer" in
        y|Y|yes|YES|Yes)
            ;;
        *)
            die "No lock files were changed. Close Spotify on the other workstation(s), then rerun ./launch.sh."
            ;;
    esac
    
    running_rows="$(read_running_instances)"
    if awk -v app="$APP_ID" 'NR > 1 && $2 == app { found = 1 } END { exit !found }' <<< "$running_rows"; then
        die "Spotify started again on this workstation. No Chromium singleton symlinks were removed."
    fi
    
    for lock_name in "${stale_links[@]}"; do
        lock_path="$profile_cache/$lock_name"
        if [[ -L "$lock_path" ]]; then
            rm -f -- "$lock_path"
            info "Removed stale Chromium singleton symlink: $lock_name"
        elif [[ -e "$lock_path" ]]; then
            warn "$lock_name changed into a non-symlink while recovery was running; leaving it untouched."
        fi
    done
    
    ok "Chromium singleton symlink recovery completed. Spotify will recreate these links on launch."
}

diagnose_environment() {
    # Collect a safe, read-only report for Spotify/Flatpak/graphics troubleshooting.
    set -Eeuo pipefail
    
    
    local SETUP_DIR
        SETUP_DIR="$(setup_dir_candidate)"
    export FLATPAK_USER_DIR="$SETUP_DIR/flatpak"
    
    section() { printf '\n=== %s ===\n' "$1"; }
    show_value() { printf '%-32s %s\n' "$1" "$2"; }
    info_value() {
        local scope="$1" ref="$2" option="$3" value
        if value="$(flatpak info "$scope" "$option" "$ref" 2>/dev/null)"; then
            printf '%s' "$value"
        else
            printf 'not installed / unavailable'
        fi
    }
    version_value() {
        local scope="$1" ref="$2"
        flatpak info "$scope" "$ref" 2>/dev/null |
            awk -F': ' '/^[[:space:]]*Version:/ {print $2; exit}'
    }
    
    section "Host"
    show_value "Distribution" "$(. /etc/os-release; printf '%s' "${PRETTY_NAME:-unknown}")"
    show_value "Kernel" "$(uname -r)"
    show_value "Architecture" "$(uname -m)"
    show_value "Flatpak" "$(flatpak --version 2>/dev/null || printf unavailable)"
    show_value "AMD GPU detected" "$(
        found=no
        for vendor_file in /sys/class/drm/card[0-9]*/device/vendor; do
            [[ -r "$vendor_file" ]] || continue
            if [[ "$(/bin/cat "$vendor_file" 2>/dev/null || true)" == "0x1002" ]]; then
                found=yes
                break
            fi
        done
        printf '%s' "$found"
    )"
    show_value "Flatpak GL driver choices" "$(flatpak --gl-drivers 2>/dev/null | tr '\n' ' ' || printf unavailable)"
    
    section "Storage"
    show_value "Project directory" "$PROJECT_DIR"
    show_value "Selected setup directory" "$SETUP_DIR"
    df -h "$HOME" "$SETUP_DIR" 2>/dev/null || true
    show_value "Spotify profile" "$([[ -d "$HOME/.var/app/$APP_ID" ]] && printf present || printf not-created)"
    
    section "System Spotify (left untouched)"
    show_value "Version" "$(version_value --system "$APP_ID" || true)"
    show_value "Commit" "$(info_value --system "$APP_ID" --show-commit)"
    show_value "Runtime" "$(info_value --system "$APP_ID" --show-runtime)"
    show_value "System Mesa 24.08" "$(version_value --system org.freedesktop.Platform.GL.default//24.08 || true)"
    show_value "System Mesa 25.08" "$(version_value --system org.freedesktop.Platform.GL.default//25.08 || true)"
    
    section "Project-owned user Spotify"
    show_value "Flatpak user directory" "$FLATPAK_USER_DIR"
    show_value "Installed" "$(flatpak info --user "$APP_ID" >/dev/null 2>&1 && printf yes || printf no)"
    show_value "Spotify version" "$(version_value --user "$APP_ID" || true)"
    show_value "Spotify ref" "$(info_value --user "$APP_ID" --show-ref)"
    show_value "Spotify origin" "$(info_value --user "$APP_ID" --show-origin)"
    show_value "Expected Spotify version" "$TARGET_SPOTIFY_VERSION"
    show_value "Runtime" "$(info_value --user "$APP_ID" --show-runtime)"
    show_value "Mesa 24.08" "$(version_value --user org.freedesktop.Platform.GL.default//24.08 || true)"
    show_value "Mesa 24.08 extra" "$(version_value --user org.freedesktop.Platform.GL.default//24.08extra || true)"
    show_value "Mesa 25.08 (not target)" "$(version_value --user org.freedesktop.Platform.GL.default//25.08 || true)"
    show_value "Masked refs" "$(flatpak mask --user 2>/dev/null | tr '\n' ' ' || true)"
    
    section "Spicetify CLI"
    if [[ -x "$SETUP_DIR/bin/spicetify" ]]; then
        show_value "Version" "$("$SETUP_DIR/bin/spicetify" --version 2>/dev/null || printf failed)"
    else
        show_value "Installed" "no"
    fi
    
    printf '\nThis report intentionally excludes Spotify preferences, credentials, cookies, tokens, and session data.\n'
}

verify_environment() {
    local SPOTIFY_PATH
    init_paths
    [[ -x "$SPICETIFY_BIN" ]] || die "Spicetify CLI is missing at $SPICETIFY_BIN. Run ./launch.sh first."
    ensure_user_spotify_installed
    
    SPOTIFY_PATH="$(spotify_install_path)" || die "Could not determine Spotify's installation path."
    [[ -d "$SPOTIFY_PATH" ]] || die "Spotify application files are missing."
    [[ -w "$SPOTIFY_PATH" ]] || die "Spotify application files are not writable."
    [[ -s "$PREFS_PATH" ]] || warn "Spotify prefs file is missing or empty: $PREFS_PATH"
    
    printf '\n'
    ok "Environment check passed."
    printf '  Spotify Flatpak: %s\n' "$(flatpak info --user --show-ref "$APP_ID")"
    printf '  Spotify origin:  %s\n' "$(flatpak info --user --show-origin "$APP_ID")"
    printf '  Spicetify:       %s\n' "$("$SPICETIFY_BIN" --version)"
    printf '  Install root:    %s\n' "$SETUP_DIR"
    printf '  Flatpak data:    %s\n' "$FLATPAK_USER_DIR"
    printf '  Spicetify data:  %s\n' "$SPICETIFY_CONFIG_DIR"
    printf '  Spotify files:   %s\n' "$SPOTIFY_PATH"
    printf '  Spotify prefs:   %s\n' "$PREFS_PATH"
    printf '\n'
}

run_spotify() {
    local started=$SECONDS elapsed status=0 arg already_disabled=0
    for arg in "$@"; do
        [[ "$arg" == "--disable-gpu" ]] && already_disabled=1
    done
    if flatpak run --user "$APP_ID" "$@"; then
        return 0
    else
        status=$?
    fi
    elapsed=$((SECONDS - started))
    if (( elapsed < 15 )) && [[ "$already_disabled" != "1" ]]; then
        warn "Spotify failed after $elapsed s (status $status). Retrying once with --disable-gpu."
        if flatpak run --user "$APP_ID" --disable-gpu "$@"; then
            return 0
        else
            status=$?
        fi
    fi
    return "$status"
}

show_help() {
    cat <<'EOF'
Spotify + Spicetify setup (single-file edition)

Usage:
  ./launch.sh [Spotify arguments]
  ./launch.sh --diagnose
  ./launch.sh --verify
  ./launch.sh --help

Options:
  --diagnose    Print a read-only compatibility and storage report.
  --verify      Check the selected project-owned Spotify/Spicetify installation.
  -h, --help    Show this help and exit.

The normal command installs or verifies the pinned Spotify and Mesa versions,
installs or verifies Spicetify, configures Marketplace, then launches Spotify.
All installer functions are contained in this file; no additional runtime scripts are used.
Any other arguments are passed to Spotify.
EOF
}

main() {
    case "${1:-}" in
        -h|--help) show_help; return 0 ;;
        --diagnose) diagnose_environment; return $? ;;
        --verify) verify_environment; return $? ;;
    esac
    detect_storage
    init_paths
    require_command flatpak
    require_command flock
    require_command curl
    require_command sha256sum
    require_command awk
    require_command grep
    exec 9>"$SETUP_DIR/.launch.lock"
    flock -n 9 || die "Another Spotify setup/launch process is already running."
    recover_spotify_profile
    cleanup_spotify_cache_if_low_space
    if spotify_is_installed; then
        info "Current project Spotify: $(spotify_installed_version || printf unknown)"
    else
        info "Spotify is not installed in the project-owned user Flatpak directory."
    fi
    install_legacy_spotify
    ensure_user_spotify_installed
    install_spicetify_cli
    if configure_spicetify; then
        :
    else
        local configure_status=$?
        [[ "$configure_status" == "10" ]] || die "Spicetify configuration failed with exit status $configure_status. Review the error above."
        info "Opening pinned Spotify once to initialize its profile. Sign in if needed, then close Spotify; setup will continue automatically."
        if run_spotify "$@"; then
            :
        else
            local launch_status=$?
            die "Spotify exited with status $launch_status during first-run profile initialization, including the software-rendering retry. Run 'flatpak run --user $APP_ID' manually to see the Flatpak/Spotify error, fix it, then rerun ./launch.sh."
        fi
        if configure_spicetify; then
            :
        else
            configure_status=$?
            [[ "$configure_status" != "10" ]] || die "Spotify closed without recording the pinned build in its preferences. Open it manually with 'flatpak run --user $APP_ID', wait for the main window, close it normally, then rerun ./launch.sh."
            die "Spicetify configuration failed after Spotify's first launch (exit status $configure_status). Review the error above."
        fi
    fi
    ok "Launching Spotify $TARGET_SPOTIFY_VERSION from the project-owned user installation."
    run_spotify "$@"
}

if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
    trap 'rc=$?; printf "[ERROR] %s:%s: command failed (exit %s): %s\n" "${BASH_SOURCE[0]}" "$LINENO" "$rc" "$BASH_COMMAND" >&2' ERR
    trap cleanup_temp_dirs EXIT
    main "$@"
fi

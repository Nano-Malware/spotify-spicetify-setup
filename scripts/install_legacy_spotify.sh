#!/usr/bin/env bash
# Install the historical Spotify 1.2.52 build and its matching 24.08 stack.
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
# shellcheck source=scripts/common.sh
source "$SCRIPT_DIR/common.sh"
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
MESA_REF="runtime/org.freedesktop.Platform.GL.default/x86_64/24.08"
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

# Use fully qualified refs so Flatpak resolves only these exact runtime branches.
MESA_REF="runtime/org.freedesktop.Platform.GL.default/x86_64/24.08"
MESA_EXTRA_REF="runtime/org.freedesktop.Platform.GL.default/x86_64/24.08extra"
MESA_PIN_FILE="$SETUP_DIR/.mesa-24.08-pinned"
TMP_DIR="$(mktemp -d "$SETUP_DIR/.spotify-legacy.XXXXXX")"
trap 'rm -rf -- "$TMP_DIR"' EXIT

mesa_version_is_compatible() {
    local version="$1"
    local major
    local minor

    [[ "$version" =~ ^[0-9]+\.[0-9]+(\.|$) ]] || return 1
    read -r major minor <<< "$(printf '%s\n' "$version" | awk -F. '{print $1, $2}')"
    (( major < 26 || (major == 26 && minor < 1) ))
}

project_mesa_version="$(flatpak info --user "$MESA_REF" 2>/dev/null |
    awk -F': ' '/^[[:space:]]*Version:/ {print $2; exit}' || true)"
project_mesa_extra_version="$(flatpak info --user "$MESA_EXTRA_REF" 2>/dev/null |
    awk -F': ' '/^[[:space:]]*Version:/ {print $2; exit}' || true)"
project_mesa_commit="$(flatpak info --user --show-commit "$MESA_REF" 2>/dev/null || true)"
project_mesa_extra_commit="$(flatpak info --user --show-commit "$MESA_EXTRA_REF" 2>/dev/null || true)"

if [[ -n "$project_mesa_commit" && -n "$project_mesa_extra_commit" &&
      "$project_mesa_version" == "$project_mesa_extra_version" ]] &&
   mesa_version_is_compatible "$project_mesa_version"; then
    info "Found compatible project-owned Mesa $project_mesa_version already installed."
else
    info "Checking Flathub for the exact Mesa 24.08 runtime refs."
    remote_mesa_list="$(flatpak remote-ls --user --runtime --columns=ref,version flathub)" ||
        die "Could not list Mesa runtimes from the project-owned Flathub remote."
    remote_mesa_version="$(printf '%s\n' "$remote_mesa_list" |
        awk -v ref="$MESA_REF" '$1 == ref {print $2; exit}')"
    remote_mesa_extra_version="$(printf '%s\n' "$remote_mesa_list" |
        awk -v ref="$MESA_EXTRA_REF" '$1 == ref {print $2; exit}')"

    [[ -n "$remote_mesa_version" ]] ||
        die "Flathub does not provide the exact Mesa GL ref: $MESA_REF"
    [[ -n "$remote_mesa_extra_version" ]] ||
        die "Flathub does not provide the exact Mesa GL-extra ref: $MESA_EXTRA_REF"
    [[ "$remote_mesa_version" == "$remote_mesa_extra_version" ]] ||
        die "Flathub Mesa GL/GL-extra versions do not match: $remote_mesa_version/$remote_mesa_extra_version."
    mesa_version_is_compatible "$remote_mesa_version" ||
        die "Flathub offers Mesa $remote_mesa_version, which is too new for the older AMD DRM 3.42 compatibility target. Refusing to install it."

    remote_mesa_commit="$(flatpak remote-info --user --show-commit flathub "$MESA_REF" 2>/dev/null || true)"
    remote_mesa_extra_commit="$(flatpak remote-info --user --show-commit flathub "$MESA_EXTRA_REF" 2>/dev/null || true)"
    [[ -n "$remote_mesa_commit" && -n "$remote_mesa_extra_commit" ]] ||
        die "Could not resolve both exact Mesa refs from Flathub. No package selection will be requested."

    flatpak mask --user --remove "$MESA_REF" >/dev/null 2>&1 || true
    flatpak mask --user --remove "$MESA_EXTRA_REF" >/dev/null 2>&1 || true
    if flatpak info --user "$MESA_REF" >/dev/null 2>&1; then
        info "Replacing the incomplete or incompatible project-owned Mesa GL extension."
        flatpak uninstall --user --noninteractive --assumeyes "$MESA_REF"
    fi
    if flatpak info --user "$MESA_EXTRA_REF" >/dev/null 2>&1; then
        info "Replacing the incomplete or incompatible project-owned Mesa GL-extra extension."
        flatpak uninstall --user --noninteractive --assumeyes "$MESA_EXTRA_REF"
    fi

    info "Installing Mesa $remote_mesa_version directly into the project-owned Flatpak installation."
    run_with_progress "Installing Mesa 24.08 GL extensions" flatpak install --user --noninteractive --assumeyes \
        flathub "$MESA_REF" "$MESA_EXTRA_REF"

    project_mesa_version="$(flatpak info --user "$MESA_REF" 2>/dev/null |
        awk -F': ' '/^[[:space:]]*Version:/ {print $2; exit}')"
    project_mesa_extra_version="$(flatpak info --user "$MESA_EXTRA_REF" 2>/dev/null |
        awk -F': ' '/^[[:space:]]*Version:/ {print $2; exit}')"
    project_mesa_commit="$(flatpak info --user --show-commit "$MESA_REF" 2>/dev/null || true)"
    project_mesa_extra_commit="$(flatpak info --user --show-commit "$MESA_EXTRA_REF" 2>/dev/null || true)"

    [[ "$project_mesa_version" == "$remote_mesa_version" &&
       "$project_mesa_extra_version" == "$remote_mesa_extra_version" ]] ||
        die "Installed Mesa version verification failed. Expected $remote_mesa_version/$remote_mesa_extra_version; found $project_mesa_version/$project_mesa_extra_version."
    [[ "$project_mesa_commit" == "$remote_mesa_commit" &&
       "$project_mesa_extra_commit" == "$remote_mesa_extra_commit" ]] ||
        die "Installed Mesa commits do not match the exact Flathub refs that were checked."
fi

mesa_version="$project_mesa_version"
mesa_extra_version="$project_mesa_extra_version"
mesa_commit="$project_mesa_commit"
mesa_extra_commit="$project_mesa_extra_commit"
[[ "$mesa_version" == "$mesa_extra_version" ]] ||
    die "Mesa GL and GL-extra versions do not match: $mesa_version/$mesa_extra_version."
mesa_version_is_compatible "$mesa_version" ||
    die "Installed Mesa $mesa_version is outside the supported compatibility range for this older AMD GPU."
printf '%s\n%s\n' "$mesa_commit" "$mesa_extra_commit" > "$MESA_PIN_FILE.tmp"
mv -- "$MESA_PIN_FILE.tmp" "$MESA_PIN_FILE"
info "Verified project-owned Mesa $mesa_version / $mesa_extra_version and recorded both exact commits."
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

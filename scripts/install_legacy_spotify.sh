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
trap 'rm -rf -- "$TMP_DIR"' EXIT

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
mesa_commit="$project_mesa_commit"
mesa_extra_commit="$project_mesa_extra_commit"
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

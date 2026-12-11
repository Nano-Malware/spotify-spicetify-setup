# Troubleshooting

## Single-file commands

All installer, repair, profile recovery, Spicetify, Marketplace, diagnostic, and verification logic is embedded in `launch.sh`. There is no separate runtime scripts directory.

```bash
./launch.sh              # install/repair, configure, then launch
./launch.sh --diagnose   # read-only system and storage report
./launch.sh --verify     # check the project-owned installation
```

## Pinned compatibility combination

The launcher installs this combination in the project-owned Flatpak user installation:

- Spotify: `1.2.52.442.g01893f92`
- Freedesktop runtime: `org.freedesktop.Platform/x86_64/24.08`
- Mesa GL and GL-extra: matching compatible Mesa 25.x deployments from the 24.08 branch
- Spicetify CLI: `2.46.7`
- Marketplace: `1.0.12`

The installer prefers an already installed compatible system Mesa pair, exporting it into the project-owned installation. Otherwise, it checks both exact fully qualified Flathub refs, installs them, and verifies that the deployed versions and commits match. Mesa 26.1 or newer is rejected for the older AMD DRM 3.42 target. System Flatpak apps and system Mesa are never modified.

> **Security/support warning:** Freedesktop 24.08 reached end of life in September 2026 and no longer receives normal security updates. This project pins it for compatibility with older graphics hardware.

## Storage and account data

- The setup directory is rechecked on every launch. Fresh installs fall back to home storage when the preferred location is not writable or has under 5 GiB free. Existing installations are kept in place instead of silently duplicated.
- Spotify preferences, login/session data, and profile remain under `~/.var/app/com.spotify.Client`.
- Before launching, the launcher checks the filesystem containing Spotify's profile. Below 512 MiB free, it removes only `~/.var/app/com.spotify.Client/cache/spotify` when Spotify is not running and the cache path is not a symlink. Preferences and other profile files are preserved.
- Goinfre may be cleaned by campus policy. Keep the Git repository outside Goinfre.

## Spicetify and Marketplace recovery

The one-file launcher:

- Installs or verifies the versioned Spicetify CLI archive after checking its pinned SHA-256 digest.
- Sets the CLI's config/state directories under the selected setup directory.
- Targets only the project-owned Spotify files and the existing home-directory preferences.
- Disables the optional CLI update check.
- Installs Marketplace only if its app files are missing and does not overwrite existing custom apps or themes.
- Uses Spicetify's native first-run `backup apply --no-restart` command, then uses `apply --no-restart` for later changes.
- Refuses to patch while Spotify is running.
- Reinstalls only the pinned project-owned Spotify app if Spicetify reports that the app is damaged and cannot be backed up; the separate user profile remains untouched.

If the pinned Spotify version has not yet been written to preferences, the launcher opens it once. Sign in if needed, close Spotify normally, and the same launcher run continues with Spicetify setup. A fast failed Spotify start gets one `--disable-gpu` retry; normal successful closes are not relaunched.

## Flatpak checks

The selected installation uses `FLATPAK_USER_DIR` from the saved setup path. You can inspect it manually with:

```bash
IFS= read -r SETUP_DIR < .setup-dir
export FLATPAK_USER_DIR="$SETUP_DIR/flatpak"
flatpak info --user com.spotify.Client
flatpak info --user --show-origin com.spotify.Client
flatpak info --user --show-runtime com.spotify.Client
flatpak --gl-drivers
```

Do not disable TLS verification or use `curl -k` if downloads fail. Investigate campus certificate/trust configuration instead. Do not replace system Mesa or glibc to work around an AMD DRM warning.

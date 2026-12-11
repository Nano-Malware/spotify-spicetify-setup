# Spotify user-space launcher

Install and launch the pinned Spotify + Spicetify setup with one command:

```bash
./launch.sh
```

**All runtime installation and recovery logic lives in one file: `launch.sh`.** The README, troubleshooting guide, GitHub Actions workflows, and smoke test remain separate support files. No sudo or administrator access is requested on the user's machine.

## What the launcher does

1. Detects Linux x86_64 and revalidates the setup location on every launch. New installs use `/goinfre/$USER/spotify-spicetify` when writable and with at least 5 GiB free; otherwise they use `$HOME/.local/share/spotify-spicetify`. Existing pinned installs are kept in place rather than silently split across locations.
2. Installs Spotify **1.2.52.442** from the project's checksum-verified historical Flatpak repository archive.
3. Installs Freedesktop **24.08** into the project-owned user installation. For graphics, it first reuses a matching compatible system Mesa 25.x GL/GL-extra pair by exporting it into temporary local bundles. If no compatible pair is available, it resolves both exact Flathub refs and installs them noninteractively. Mesa 26.1 or newer is rejected for the older AMD DRM 3.42 compatibility target. The system Flatpak installation is never modified.
4. Verifies the Spotify version, runtime, ref, Mesa versions, and commits, then masks the pinned app and Mesa extensions against automatic replacement.
5. Installs or verifies the official Spicetify CLI **2.46.7** from its versioned Linux archive and verifies the pinned SHA-256 digest.
6. Configures Spicetify to use the project-owned Spotify files and the existing Spotify preferences under `~/.var/app/com.spotify.Client`.
7. Installs Marketplace **1.0.12** only when its app files are missing. The Marketplace archive is checksum-verified; ZIP extraction uses `unzip` or Python's standard library fallback, which rejects unsafe paths.
8. Initializes Spotify's profile on first launch, applies Spicetify/Marketplace, and records a marker to avoid repeating unchanged patches. If Spicetify detects a broken native patch state, the launcher reinstalls only the pinned project-owned app while keeping the Spotify profile. A fast failed launch is retried once with `--disable-gpu`; a normal successful close is not retried.

The installer does not copy, migrate, or delete Spotify profile data or Spicetify backup files. The separate profile remains in the user's home directory.

## Usage

```bash
./launch.sh                 # install/repair, configure, and launch
./launch.sh --diagnose      # read-only compatibility and storage report
./launch.sh --verify        # verify the selected project-owned installation
./launch.sh --help
```

Keep this Git repository somewhere persistent, not in Goinfre:

```bash
git clone https://github.com/Nano-Malware/spotify-spicetify-setup.git
cd spotify-spicetify-setup
./launch.sh
```

## Historical build and security notice

This project deliberately pins Spotify 1.2.52.442 and Freedesktop Platform 24.08 to reproduce a graphics/runtime combination that worked on older AMD hardware. **Freedesktop 24.08 reached end of life in September 2026 and no longer receives normal security updates.** Use this frozen combination only when compatibility is more important than current client/runtime fixes.

The historical Flatpak repository archive is built by GitHub Actions from the pinned Flathub packaging recipe. Spotify uses Flatpak extra-data, so the release contains an OSTree repository archive rather than a single-file `.flatpak` bundle. The proprietary Spotify payload is downloaded from its original Snapcraft source and verified against the checksum in the historical Flathub manifest. The packaging is community-maintained and is not verified by, affiliated with, or supported by Spotify.

## Requirements

Linux x86_64, Flatpak 1.14 or newer, `curl`, `sha256sum`, `tar`, `awk`, `grep`, `flock`, and at least 5 GiB free for a new installation. `unzip` or Python 3 is required only when Marketplace is missing and must be extracted. Network access to GitHub, Flathub, and Snapcraft is needed for first-time setup.

## Storage and account data

- Spotify app, runtime, Mesa extensions, local Flatpak repository, and Spicetify CLI: `/goinfre/$USER/spotify-spicetify` when writable with enough space, otherwise `$HOME/.local/share/spotify-spicetify`.
- Spotify profile and preferences remain under `~/.var/app/com.spotify.Client`. They may contain login/session data and are not copied or moved.
- Goinfre may be cleaned by campus policy. Keep the Git repository outside Goinfre. If an existing install has under 5 GiB free, the launcher warns and keeps it in place.

## Build the historical Flatpak archive

The `Build historical Spotify 1.2.52.442 Flatpak` GitHub Actions workflow builds and publishes the versioned repository archive. Normal users do not need GitHub CLI or a GitHub account. The installer downloads the published archive automatically and stops safely if it is unavailable.

Maintainers can trigger the build with:

```bash
gh workflow run build-spotify-1.2.52.yml --ref main
gh run list --workflow build-spotify-1.2.52.yml --limit 5
```

## Integrity checks

The Spotify repository archive, Spicetify CLI archive, and Marketplace ZIP are checked against SHA-256 digests pinned near the top of `launch.sh`. These detect mismatched download bytes; they are integrity checks, not publisher signatures or a guarantee against upstream account/artifact compromise.

## Security

Never commit Spotify preferences, credentials, cookies, tokens, the Flatpak app directory, or machine-specific state. The Spotify profile stays in the user's home directory.

See [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) for recovery guidance.

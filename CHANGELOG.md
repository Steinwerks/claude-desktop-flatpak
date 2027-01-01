# Changelog

All notable changes to the Claude Desktop Flatpak project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Changed
- Claude Desktop 6.28899.6 → 20.12914.0; bundled Electron 45.3.3 → 45.8.2

### Fixed
- `flatpak update` failed with "Update is older than current version". `build.sh` installed via
  `flatpak-builder --install`, which tied the app to a `claude-origin` remote pointing at
  flatpak-builder's private cache, and later bundle reinstalls kept that remote. Each
  `flatpak update` then pulled the old cache build. The new `install.sh` installs from `repo/`
  through a `claude-desktop-local` user remote, and moves existing installs over to it.
  `build.sh` and `auto-update.sh` now use it
- Custom MCP servers in `claude_desktop_config.json` failed to launch because their commands
  (`npx`, `uvx`, `docker`, …) don't exist in the Flatpak runtime. Those names now run on the
  host through the user's login shell (`claude-host-command`, `flatpak-spawn --host`), with the
  server's `env` passed along

### Added
- Self-updating. `claude-updater` checks Anthropic's apt repository at launch and every 6 hours,
  verifies new releases against Anthropic's signing key and unpacks them into the app's data
  directory. The new `claude-launcher` runs the newer of the built-in and downloaded versions,
  and falls back to the built-in one if a download crashes at startup
- `--talk-name=org.freedesktop.Flatpak` for the MCP host-command passthrough

### Docs
- README pointed MCP config at `~/.config/claude/`; the app reads
  `~/.var/app/com.anthropic.Claude/config/Claude/claude_desktop_config.json`

## [2.1.1] - 2026-11-26

### Changed
- Claude Desktop 5.11492.5 → 6.28899.6; bundled Electron 45.2.1 → 45.3.3

## [2.1.0] - 2026-11-14

### Changed
- Claude Desktop 2.31226.1 → 5.11492.5; bundled Electron 44.4.3 → 45.2.1
- The staged-tree sanity check no longer requires `resources/en-US.json`: since 5.x the locale
  JSONs are packed inside `app.asar` rather than shipped loose

## [2.0.1] - 2026-10-11

### Changed
- Claude Desktop 2.31226.0 → 2.31226.1

### Fixed
- `--check-version` dropped the last entry in the apt index, which is the newest release,
  and so reported an outdated pin as up to date

## [2.0.0] - 2026-10-11

### Changed
- **Rebased on Anthropic's official Claude Desktop for Linux `.deb`** instead of repackaging the
  Windows release. The app tree from `/usr/lib/claude-desktop` is installed as shipped.
- Claude Desktop 1.3109.0 → 2.31226.0; bundled Electron 32.2.0 → 44.4.3 (Anthropic's own build)
- Runtime and base: `org.freedesktop.Platform` / `org.electronjs.Electron2.BaseApp` 24.08 → 25.08
- `--check-version` now reads Anthropic's apt index and reports both the version and its SHA-256
- Desktop entry now comes from the official package, bringing the `claude://` URL handler,
  `.mcpb`/`.skill` MIME types and launcher actions
- Icons now come from the package's hicolor set (16–256px) instead of being extracted from
  `claude.exe` with `icoutils`
- `build.sh` stages into `./build-staging/` inside the repo rather than a sibling directory
- Build prerequisites are now just `ar` + `tar`; `7z`, `node`/`npx` and `unzip` are no longer needed

### Added
- `--talk-name=org.freedesktop.secrets` for credential storage via libsecret
- Build-time checks that the app binary, `app.asar`, locale files and the Linux `node-pty`
  prebuild are all present, and that SUID `chrome-sandbox` is not
- `simple-build.sh` refuses to run on flatpak 1.18.2, which can't `build-init --base` on
  SELinux-enforcing systems ([flatpak#6818](https://github.com/flatpak/flatpak/issues/6818));
  it points at `build.sh`, which is unaffected

### Removed
- `app.asar` extraction and repacking, and with it the `@ant/claude-native` JS stub
  (`scripts/claude-native-stub.js`)
- The `titleBarStyle` / drag-region patches — the official Linux build draws proper window
  decorations, so there is nothing to fix
- The separate Electron download and the `electron` → `claude-desktop` binary rename
- The hand-written `com.anthropic.Claude.desktop`

### Fixed
- The launch failure that pinned this package to 1.3109.0: Claude Desktop 1.24012.9 needed
  Electron 42 while the Flatpak bundled 32.2.0. The official build carries its own Electron, so
  the mismatch can't recur.

### Known limitations
- Cowork / local agent mode needs `qemu-system-x86`, `ovmf` and `virtiofsd`, which aren't in the
  Flatpak runtime
- The bundled GNOME search provider can't own its D-Bus name from inside the sandbox

## [1.1.0] - 2024-11-02

### Added
- Proper Wayland window decorations for native minimize/maximize/close buttons
- Window dragging functionality
- Support for both X11 and Wayland display servers
- Bundled Electron v32.2.0 for full self-containment

### Changed
- Updated launcher script to use Wayland-native window decorations
- Switched to Electron Ozone platform with Wayland support
- Improved window manager integration

### Fixed
- Missing window controls (minimize/maximize/close buttons)
- Unable to drag/move window
- Window decoration rendering issues on Wayland
- SUID sandbox configuration errors

## [1.0.0] - 2024-11-02

### Added
- Initial Flatpak package for Claude Desktop v0.14.10
- Simple build script that doesn't require flatpak-builder
- Bundled Electron to avoid runtime dependencies
- Full home directory access for Desktop Commander
- Network access for Claude API communication
- GPU acceleration support
- Audio support
- Desktop notifications integration
- File picker integration
- Proper sandboxing with zypak-wrapper

### Features
- Universal Linux distribution support
- Works on immutable systems (Silverblue, Bazzite, etc.)
- Desktop Commander fully functional
- MCP server support
- Configuration stored in ~/.config/claude/

### Technical Details
- Runtime: org.freedesktop.Platform 24.08
- Base: org.electronjs.Electron2.BaseApp 24.08
- Electron Version: 32.2.0
- Claude Desktop Version: 0.14.10

### Security
- Flatpak sandboxing
- zypak-wrapper for Electron sandbox handling
- Controlled filesystem access
- D-Bus mediation for system integration

## [Unreleased]

### Planned
- Automated CI/CD for releases
- Pre-built flatpak bundles in GitHub releases
- Flathub submission
- Version update automation
- Better error handling and user feedback
- Offline mode improvements

---

## Version Numbering

- **Major version** (X.0.0): Breaking changes or major feature additions
- **Minor version** (0.X.0): New features, improvements, or significant fixes
- **Patch version** (0.0.X): Bug fixes and minor improvements

## Notes

- This packaging tracks Claude Desktop's official releases
- Electron version may be updated independently for security fixes
- Runtime versions follow Flatpak's support lifecycle

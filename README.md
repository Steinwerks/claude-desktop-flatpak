# Claude Desktop Flatpak

This directory contains the Flatpak manifest and build configuration for Claude Desktop, allowing you to run Claude on any Linux distribution (not just Debian-based ones).

It repackages **Anthropic's official Claude Desktop for Linux build** — the `.deb` from
`https://downloads.claude.ai/claude-desktop/apt/stable` — into a Flatpak. The app tree is
installed as shipped: Anthropic's own Electron binary, an untouched `app.asar`, and the
Linux-native `node-pty`. Nothing is patched.

> **On Ubuntu 22.04+/Debian 12+, use Anthropic's apt repository instead** — it's the officially
> supported path and it updates itself. See
> [Install Claude Desktop](https://support.claude.com/en/articles/10065433-install-claude-desktop).
> This Flatpak is for everything else: Fedora, Arch, openSUSE, and immutable distros like Bazzite
> and Silverblue.

## What is Flatpak?

Flatpak is a universal packaging format that works across all Linux distributions. Unlike .deb packages that only work on Debian/Ubuntu, Flatpaks work on Fedora, Arch, openSUSE, and any other Linux distro.

## Prerequisites

1. **Flatpak** must be installed on your system
2. **flatpak-builder** — only for `./build.sh`; `./simple-build.sh` does without it
3. **Flathub** repository should be enabled
4. **`ar`** (binutils) and **`tar`**, to unpack the `.deb`

### Installing prerequisites on Fedora:
```bash
sudo dnf install flatpak flatpak-builder binutils tar
flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
```

### Installing prerequisites on other distros:
- **Ubuntu/Debian**: `sudo apt install flatpak flatpak-builder binutils tar`
- **Arch**: `sudo pacman -S flatpak flatpak-builder binutils tar`
- **openSUSE**: `sudo zypper install flatpak flatpak-builder binutils tar`

On immutable systems (Bazzite, Silverblue), see [BAZZITE.md](BAZZITE.md) — none of this
needs layering or a reboot.

## Building the Flatpak

You have two options for building:

Both produce the same `claude-desktop.flatpak`. Pick whichever suits your system.

### Option 1: Using flatpak-builder

Install flatpak-builder — the Flathub app works everywhere, needs no root, and is the
easiest route on immutable systems:

```bash
flatpak install -y flathub org.flatpak.Builder

# Or natively, on a mutable distro
sudo dnf install flatpak-builder
```

Then build:
```bash
cd ~/src/claude-desktop-flatpak
./build.sh
```

`build.sh` uses a native `flatpak-builder` when present and falls back to
`flatpak run org.flatpak.Builder` otherwise.

### Option 2: Simple build (No flatpak-builder needed)

Uses basic flatpak commands (`build-init`, `build-finish`, `build-export`) instead:

```bash
cd ~/src/claude-desktop-flatpak
./simple-build.sh
```

> **Not usable on flatpak 1.18.2.** That release can't run `build-init --base` on an
> SELinux-enforcing system ([flatpak#6818](https://github.com/flatpak/flatpak/issues/6818), fixed
> in 1.18.3); the script detects it and tells you to use `./build.sh`, which is unaffected.

Both methods will:
1. Check and install the required Flatpak runtimes
2. Download the pinned official Claude Desktop `.deb` and verify its SHA-256
3. Unpack it and install `/usr/lib/claude-desktop` plus its icons and desktop entry
4. Create a flatpak bundle file (`claude-desktop.flatpak`)

### Bumping the Claude Desktop version

The version is pinned in both scripts (`CLAUDE_VERSION` and `DEB_SHA256`). To see what's current:

```bash
./simple-build.sh --check-version
```

It reads Anthropic's apt index and prints the exact constants to paste in. You can also test a
release without editing anything:

```bash
CLAUDE_VERSION=2.26454.2 DEB_SHA256=<sha> ./simple-build.sh
```

## Installing the Flatpak

`build.sh` installs the app itself. After `simple-build.sh`, run:

```bash
./install.sh
```

This installs from the build's local repository (`repo/`) through a user remote named
`claude-desktop-local`, so a plain `flatpak update` keeps working: it finds nothing to do until
you rebuild, then picks up the new build. Keep the checkout in place, since the remote points
at it.

Avoid `flatpak install claude-desktop.flatpak` on the build machine. A bundle has no update
source of its own, so the app keeps whatever remote it was installed from before. If that was
flatpak-builder's cache, `flatpak update` fails with *"Update is older than current version"*.
Running `./install.sh` fixes such an install: it moves the app to `claude-desktop-local` and
removes the stale `claude-origin` remote. App data in `~/.var/app` is kept.

## Running Claude Desktop

After installation, you can run it from your application menu or from terminal:

```bash
flatpak run com.anthropic.Claude
```

## Permissions

The Flatpak includes these permissions:
- **Network access**: Required for communicating with Claude API
- **Home directory access**: For reading/writing your files
- **GPU acceleration**: For better performance
- **Audio**: For any audio features
- **X11/Wayland**: For windowing system
- **Desktop integration**: For notifications, tray icon and file pickers
- **Secrets service**: For credential storage (the app links against libsecret)

## Known limitations of the Flatpak

These are sandbox consequences, not bugs in the packaging:

- **Cowork / local agent mode does not work.** It needs `qemu-system-x86`, `ovmf` and `virtiofsd`,
  which aren't in the Flatpak runtime.
- **The bundled GNOME search provider does not register**, since it would have to own a D-Bus name
  outside the sandbox. Harmless.
- **The app can't generate extra launcher entries.** It looks for its own entry at the hardcoded
  `/usr/share/applications/com.anthropic.Claude.desktop`, which inside the sandbox belongs to the
  runtime, and logs `osEntryPoints: packaged desktop entry not found`. The main launcher, its
  actions and the `claude://` handler are unaffected — Flatpak exports those itself.
- **`flatpak info` can show an old version.** The app [updates itself](#updating) without changing
  the installed Flatpak.

## Updating

The app updates itself. At launch, and every 6 hours while it runs, `claude-updater` checks
Anthropic's apt repository. A newer release is downloaded into
`~/.var/app/com.anthropic.Claude/data/claude-updater/`, and a notification says so. **Quit Claude
from the tray and reopen it** to use the new version. No rebuild, checkout or host timer is needed,
so this also works for installs from a `.flatpak` bundle.

Before anything is unpacked, the download must chain back to Anthropic's apt signing key, which is
built into the Flatpak (`anthropic-apt-key.asc`, fingerprint
`31DD DE24 DDFA B679 F42D 7BD2 BAA9 29FF 1A7E CACE`): the signature on `Release`, then the hash of
the package index, then the hash of the `.deb`. It only ever moves to a newer version.

If a downloaded version exits with an error within 30 seconds of starting, the launcher switches
back to the built-in one and does not try that version again. To retry it, delete
`claude-updater/bad/<version>` from the data directory above.

What self-updating does not cover:

- **Only the app itself moves.** The runtime, permissions, icons and desktop entry change only when
  you rebuild. If a release needs different packaging, you get a notification and stay on the
  current version.
- **Disk space.** A downloaded version takes about 700 MB. Superseded ones are deleted.
- **Downloaded code is not read-only.** Unlike `/app`, the data directory can be changed by
  anything that can write to your home directory.

To turn it off and always run the version built into the Flatpak:

```bash
flatpak override --user --env=CLAUDE_SELF_UPDATE=0 com.anthropic.Claude
```

To see what the updater did: `journalctl --user -g claude-updater`.

### Rebuilding

To move the built-in version, bump the pins (see
[Bumping the Claude Desktop version](#bumping-the-claude-desktop-version)) and rebuild. `build.sh`
installs the new build; after `simple-build.sh`, run `./install.sh` or `flatpak update`.

`auto-update.sh` does this for you: it checks the apt index, and if there is a newer release it
rebuilds with `simple-build.sh`, installs it with `install.sh`, bumps the pins in both scripts
(left uncommitted) and sends a desktop notification. Self-updating makes it optional. To run it
daily as a systemd user timer:

```bash
./auto-update.sh --install     # enable the timer
./auto-update.sh --uninstall   # remove it
journalctl --user -u claude-desktop-update.service   # see what it did
```

The timer runs the script from wherever this checkout is, so keep the checkout in place.

## Uninstalling

To remove the Flatpak:

```bash
flatpak uninstall com.anthropic.Claude
```

## Desktop Commander Integration

Claude Desktop with Desktop Commander will work inside the Flatpak, but with these considerations:

1. **File access**: The Flatpak has access to your home directory by default
2. **System commands**: Will work but run in the Flatpak sandbox context
3. **MCP servers**: See [Custom MCP servers](#custom-mcp-servers) below

## Custom MCP servers

The app keeps its config inside the Flatpak's data directory, not `~/.config`:

```
~/.var/app/com.anthropic.Claude/config/Claude/claude_desktop_config.json
```

Recent Claude Desktop versions list config-file servers in **Settings → Extensions** next to
installed `.mcpb` extensions. That is where the app puts them; it is not a Flatpak quirk.

The commands servers usually name (`node`, `npm`, `npx`, `pnpm`, `pnpx`, `yarn`, `bun`, `bunx`,
`deno`, `uv`, `uvx`, `docker`, `podman`) are not in the Flatpak runtime, so the Flatpak hands
them to the host via `flatpak-spawn --host`. They run through your login shell, so they find
the same tools a terminal would (Homebrew, nvm, `~/.local/bin`, …), and the config's `env`
block is passed along. This needs `--talk-name=org.freedesktop.Flatpak`, which lets the app run
any command on the host. To turn the passthrough off:

```bash
flatpak override --user --no-talk-name=org.freedesktop.Flatpak com.anthropic.Claude
```

Use bare command names (`"command": "npx"`), not absolute host paths like
`/home/linuxbrew/.linuxbrew/bin/npx`: the app checks absolute paths inside the sandbox, so it
refuses one that only exists on the host. Other host commands can be wrapped the same way, as
in `"command": "flatpak-spawn", "args": ["--host", "my-server"]`.

## Troubleshooting

### Build fails with missing runtimes
Make sure you have Flathub enabled:
```bash
flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo
```

### Application won't start
Check logs:
```bash
flatpak run --command=sh com.anthropic.Claude
journalctl --user -xe | grep claude
```

### Need more permissions
Edit `com.anthropic.Claude.yml` and add finish-args as needed.

## File Structure

- `com.anthropic.Claude.yml` - Main Flatpak manifest (used by `build.sh`)
- `com.anthropic.Claude.metainfo.xml` - AppStream metadata
- `build.sh` - Build via flatpak-builder
- `simple-build.sh` - Build via plain `flatpak build-*` commands
- `install.sh` - Install or update the app from `repo/` so `flatpak update` keeps working
- `claude-launcher` - Runs the newer of the built-in and downloaded versions (`claude-desktop` in the sandbox)
- `claude-updater` - Downloads, verifies and unpacks new releases from inside the sandbox
- `anthropic-apt-key.asc` - Anthropic's apt signing key, the updater's root of trust
- `claude-host-command` - Runs custom MCP servers' commands on the host
- `auto-update.sh` - Optional: rebuild and reinstall when a new release is out
- `BAZZITE.md` - Notes for immutable distros
- `README.md` - This file

The desktop entry comes from the official `.deb` (with only its `Icon=` line rewritten to the
app ID), so the `claude://` URL handler, `.mcpb`/`.skill` MIME types and launcher actions all
carry over.

## Distribution

You can distribute the generated `claude-desktop.flatpak` bundle file to others. They can install it with:

```bash
flatpak install claude-desktop.flatpak
```

No need for them to build it themselves!

## Contributing

Feel free to modify the manifest to suit your needs. Common modifications:

- **Reduce permissions**: Remove finish-args you don't need
- **Add dependencies**: Add modules for additional tools
- **Change runtime version**: Update to newer Freedesktop Platform versions

## Notes

- This is a community-created Flatpak configuration
- Claude Desktop is developed by Anthropic
- Built from Anthropic's official Linux `.deb`, version 20.12914.0 (Electron 45.8.2)

## License

The Claude Desktop application is proprietary software by Anthropic. This Flatpak manifest configuration is provided as-is for packaging purposes.

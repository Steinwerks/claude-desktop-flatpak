# Running Claude Desktop on Bazzite

Both build scripts work on Bazzite, and neither needs rpm-ostree layering or a reboot — the whole
build runs on the host.

- **`./simple-build.sh`** — fewest moving parts; uses plain `flatpak build-*` commands.
- **`./build.sh`** — uses flatpak-builder. Install it from Flathub (no root, no reboot) with
  `flatpak install -y flathub org.flatpak.Builder`; the script falls back to
  `flatpak run org.flatpak.Builder` when there's no native binary.

Steps below use `simple-build.sh`; substitute `./build.sh` at Step 2 if you prefer that path.

Don't run the build inside a toolbox. A toolbox container has its own `/usr`, so it can't see
host-layered packages, and it ships no `flatpak` binary — the script's prerequisite checks fail
immediately there.

## Step 1 — Install prerequisites

**`ar` and `tar`** — both already in the Bazzite base image, nothing to install. Confirm with:

```bash
command -v ar tar    # → /usr/bin/ar, /usr/bin/tar
```

> If `ar` is ever missing, the package is `binutils`.

Nothing else is needed. The build no longer touches `app.asar`, so there is no `node`/`npx`/`7z`
requirement — Anthropic's official Linux `.deb` ships a ready-to-run Electron tree.

**Flatpak runtimes** — `simple-build.sh` installs whatever is missing
(`org.freedesktop.Platform`, `org.freedesktop.Sdk`, and `org.electronjs.Electron2.BaseApp`, all at
`25.08`). Bazzite's flathub remote is system-scope only, so those installs trigger a polkit prompt.
To install them user-scope with no prompt, add a user remote first:

```bash
flatpak remote-add --if-not-exists --user flathub https://flathub.org/repo/flathub.flatpakrepo
```

## Step 2 — Build

```bash
cd ~/Documents/Source/claude-desktop-flatpak
./simple-build.sh
```

This downloads the official Linux `.deb` (~180MB) and repackages it as
`claude-desktop.flatpak`.

## Step 3 — Install

```bash
./install.sh
```

This installs from the build's local repo through a `claude-desktop-local` user remote, so the
system-wide `flatpak update` (and Bazzite's update tooling) handles it cleanly. Don't install
`claude-desktop.flatpak` directly on the machine that built it. It can leave the app pointing
at a stale build, so every `flatpak update` fails with *"Update is older than current version"*.
Running `./install.sh` fixes that.

## Step 4 — Run

```bash
flatpak run com.anthropic.Claude
```

Or launch it from your app menu — it appears as **Claude** under Utility/Development.

From here on the app downloads new releases itself; quit it from the tray and reopen it when a
notification says one is ready. See [Updating](README.md#updating).

---

## Troubleshooting

**`SHA-256 mismatch` or a 404 on the download.** The Claude Desktop version is pinned in
`simple-build.sh` (`CLAUDE_VERSION`, `DEB_SHA256`). Anthropic eventually prunes old releases from
the apt pool, so an old pin will stop resolving. Run `./simple-build.sh --check-version` — it reads
the current apt index and prints the exact pair of constants to paste in.

**`simple-build.sh` fails at "Initializing flatpak" with `lsetxattr(security.selinux): Operation
not supported`.** That's [flatpak bug #6818](https://github.com/flatpak/flatpak/issues/6818):
flatpak 1.18.2 can't run `build-init --base` on an SELinux-enforcing system. It's fixed in 1.18.3,
so a system update clears it. Until then the script refuses to run on 1.18.2 and `./build.sh` is
the way through — it builds inside the `org.flatpak.Builder` flatpak, which carries its own,
unaffected flatpak.

**The app won't start under zypak.** Try the previous runtime branch: set `runtime-version` and
`base-version` to `24.08` in `com.anthropic.Claude.yml` and re-run `./build.sh` (which reads the
branch from the manifest). For `simple-build.sh` it's just `RUNTIME_VERSION=24.08 ./simple-build.sh`.

**Cowork / local agent mode doesn't work.** It needs `qemu-system-x86`, `ovmf` and `virtiofsd`,
which aren't in the Flatpak runtime. Use the official `.deb` on a mutable distro if you need it.

**Nothing gets layered by this guide.** If `rpm-ostree status` shows requested packages you added
for an earlier version of these instructions (e.g. `p7zip`, `nodejs`), you can drop them:
`rpm-ostree uninstall p7zip p7zip-plugins nodejs`.

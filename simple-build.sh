#!/bin/bash
# Simple Flatpak build for Claude Desktop, from Anthropic's official Linux .deb.
# Does not require flatpak-builder — uses basic flatpak commands instead.
# Requires: flatpak, ar (binutils), tar + xz/zstd, wget or curl

set -e

echo "🔨 Claude Desktop Flatpak Builder (simple, no flatpak-builder)"
echo ""

APP_ID="com.anthropic.Claude"
RUNTIME_VERSION="${RUNTIME_VERSION:-25.08}"

# Update these when Anthropic releases a new version.
# Check what's current with:  ./simple-build.sh --check-version
#
# Both can be overridden from the environment to test another release without
# editing this file, e.g.
#   CLAUDE_VERSION=2.26454.2 DEB_SHA256=<sha> ./simple-build.sh
CLAUDE_VERSION="${CLAUDE_VERSION:-20.12914.0}"
DEB_SHA256="${DEB_SHA256:-eba23f1f2c15e93b358158a7f6a74507b865f77c7aabdd56d8d7aecab01f06ba}"

# Anthropic's official Linux apt repository. The pool .deb is a plain
# electron-builder tree (its own Electron, an untouched app.asar, Linux-native
# node-pty), so nothing here needs patching — unlike the Windows repackaging
# this build used to do.
APT_BASE="https://downloads.claude.ai/claude-desktop/apt/stable"
DEB_FILE="claude-desktop_${CLAUDE_VERSION}_amd64.deb"
DEB_URL="${APT_BASE}/pool/main/c/claude-desktop/${DEB_FILE}"
PACKAGES_URL="${APT_BASE}/dists/stable/main/binary-amd64/Packages"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
WORK_DIR="${SCRIPT_DIR}/_deb_extract"
BUILD_DIR="simple-build"

# Newest version in the apt index, as "<version> <sha256>". The index is not
# sorted by version, and the components are not zero-padded, so sort -V.
# The final stanza has no trailing blank line, so flush it in END.
resolve_latest_release() {
    curl -fsSL "$PACKAGES_URL" \
        | awk '/^Version:/{v=$2} /^SHA256:/{s=$2} /^$/{if(v)print v, s; v=""} END{if(v)print v, s}' \
        | sort -V \
        | tail -1
}

if [ "${1:-}" = "--check-version" ]; then
    latest="$(resolve_latest_release)"
    echo "  pinned:  ${CLAUDE_VERSION}"
    if [ -z "$latest" ]; then
        echo "  current: could not read ${PACKAGES_URL}"
        exit 1
    fi
    latest_version="${latest%% *}"
    latest_sha="${latest##* }"
    echo "  current: ${latest_version}"
    if [ "$latest_version" = "$CLAUDE_VERSION" ]; then
        echo "  ✓ up to date."
    else
        echo ""
        echo "  A newer version is available. To update, set in this script:"
        echo "    CLAUDE_VERSION=\"${latest_version}\""
        echo "    DEB_SHA256=\"${latest_sha}\""
    fi
    exit 0
fi

# ── Cleanup ───────────────────────────────────────────────────────────────────
cleanup() {
    rm -rf "$WORK_DIR"
}
trap cleanup EXIT

# ── Prerequisites ─────────────────────────────────────────────────────────────
echo "🔍 Checking prerequisites..."

if ! command -v flatpak &>/dev/null; then
    echo "❌ Error: flatpak is not installed."
    echo "  Fedora/Bazzite: sudo dnf install flatpak"
    echo "  Ubuntu/Debian:  sudo apt install flatpak"
    exit 1
fi

if ! command -v ar &>/dev/null; then
    echo "❌ Error: ar is not installed (needed to unpack the .deb)."
    echo "  Bazzite:        already in the base image — nothing to install."
    echo "  Fedora:         sudo dnf install binutils"
    echo "  Ubuntu/Debian:  sudo apt install binutils"
    echo "  Arch:           sudo pacman -S binutils"
    exit 1
fi

if ! command -v tar &>/dev/null; then
    echo "❌ Error: tar is not installed."
    exit 1
fi

if ! command -v wget &>/dev/null && ! command -v curl &>/dev/null; then
    echo "❌ Error: Neither wget nor curl is installed. Please install one."
    exit 1
fi

# flatpak 1.18.2 cannot run `build-init --base` on an SELinux-enforcing system:
# it dies with "lsetxattr(security.selinux): Operation not supported".
# Fixed in 1.18.3 — see https://github.com/flatpak/flatpak/issues/6818.
# build.sh is unaffected when it runs via the org.flatpak.Builder flatpak,
# which carries its own flatpak build.
if [ "$(flatpak --version | awk '{print $2}')" = "1.18.2" ]; then
    echo "❌ Error: flatpak 1.18.2 cannot build this app (upstream bug #6818)."
    echo "  'build-init --base' fails with lsetxattr(security.selinux) on SELinux systems."
    echo "  Either update flatpak to 1.18.3+, or use the other build path:"
    echo "    flatpak install -y flathub org.flatpak.Builder && ./build.sh"
    exit 1
fi

# ── Runtimes ──────────────────────────────────────────────────────────────────
echo ""
echo "📦 Checking runtimes..."

# Prefer a user-scope install (no polkit prompt), but only if the user
# installation actually has a flathub remote to pull from.
if flatpak remotes --user --columns=name 2>/dev/null | grep -qx "flathub"; then
    SCOPE="--user"
elif flatpak remotes --system --columns=name 2>/dev/null | grep -qx "flathub"; then
    SCOPE="--system"
    echo "  ℹ No user-scope flathub remote; using the system one (expect a polkit prompt)."
    echo "    To avoid that: flatpak remote-add --if-not-exists --user flathub \\"
    echo "                     https://flathub.org/repo/flathub.flatpakrepo"
else
    echo "❌ Error: no 'flathub' remote is configured."
    echo "  flatpak remote-add --if-not-exists --user flathub https://flathub.org/repo/flathub.flatpakrepo"
    exit 1
fi

# Checks the exact branch, in any installation — `flatpak list | grep <name>`
# would match a different runtime version and silently skip the install.
ensure_ref() {
    local ref="$1"
    if flatpak info "$ref" &>/dev/null; then
        echo "  ✓ ${ref} already installed."
    else
        echo "  Installing ${ref}..."
        flatpak install -y --noninteractive $SCOPE flathub "$ref"
    fi
}

# build-init needs the Sdk present too, not just the Platform.
ensure_ref "org.freedesktop.Platform//${RUNTIME_VERSION}"
ensure_ref "org.freedesktop.Sdk//${RUNTIME_VERSION}"
ensure_ref "org.electronjs.Electron2.BaseApp//${RUNTIME_VERSION}"

# ── Download Claude Desktop package ──────────────────────────────────────────
cd "$SCRIPT_DIR"
if [ ! -f "$DEB_FILE" ]; then
    echo ""
    echo "⬇️  Downloading Claude Desktop v${CLAUDE_VERSION}..."
    if command -v wget &>/dev/null; then
        wget -q --show-progress -O "$DEB_FILE" "$DEB_URL" || {
            echo "❌ Download failed. Check the current version with: $0 --check-version"
            rm -f "$DEB_FILE"
            exit 1
        }
    else
        curl -fL --progress-bar -o "$DEB_FILE" "$DEB_URL" || {
            echo "❌ Download failed. Check the current version with: $0 --check-version"
            rm -f "$DEB_FILE"
            exit 1
        }
    fi
else
    echo "✓ ${DEB_FILE} already downloaded."
fi

echo "  Verifying checksum..."
echo "${DEB_SHA256}  ${DEB_FILE}" | sha256sum -c --quiet || {
    echo "❌ SHA-256 mismatch — the download may be corrupt or the constants need updating."
    rm -f "$DEB_FILE"
    exit 1
}
echo "  ✓ Checksum OK."

# ── Extract the .deb ──────────────────────────────────────────────────────────
echo ""
echo "📂 Extracting Claude Desktop package..."

rm -rf "$WORK_DIR"
mkdir -p "${WORK_DIR}/root"

# The payload member is data.tar.xz today; read its real name so a switch to
# .zst or .gz does not break the build.
DATA_MEMBER="$(ar t "$DEB_FILE" | grep '^data\.tar' | head -1)"
if [ -z "$DATA_MEMBER" ]; then
    echo "❌ No data.tar.* member in ${DEB_FILE}."
    exit 1
fi

case "$DATA_MEMBER" in
    *.xz)  TAR_DECOMP=(--xz) ;;
    *.zst) TAR_DECOMP=(--zstd) ;;
    *.gz)  TAR_DECOMP=(--gzip) ;;
    *.bz2) TAR_DECOMP=(--bzip2) ;;
    *.tar) TAR_DECOMP=() ;;
    *)     echo "❌ Unknown compression for ${DATA_MEMBER}."; exit 1 ;;
esac

ar p "$DEB_FILE" "$DATA_MEMBER" | tar -x "${TAR_DECOMP[@]}" -C "${WORK_DIR}/root"
echo "  → Unpacked ${DATA_MEMBER}."

DEB_APP_DIR="${WORK_DIR}/root/usr/lib/claude-desktop"
DEB_SHARE_DIR="${WORK_DIR}/root/usr/share"
if [ ! -f "${DEB_APP_DIR}/resources/app.asar" ]; then
    echo "❌ ${DEB_APP_DIR}/resources/app.asar is missing — the package layout changed."
    exit 1
fi
echo "  → Found the app tree (Electron $(cat "${DEB_APP_DIR}/version" 2>/dev/null || echo '?'))."

# ── Initialise Flatpak build dir ──────────────────────────────────────────────
echo ""
echo "📦 Initializing flatpak..."

rm -rf "$BUILD_DIR"
flatpak build-init "$BUILD_DIR" \
    "$APP_ID" \
    org.freedesktop.Sdk \
    org.freedesktop.Platform \
    "$RUNTIME_VERSION" \
    --base=org.electronjs.Electron2.BaseApp \
    --base-version="$RUNTIME_VERSION"

# ── Populate build directory ──────────────────────────────────────────────────
echo ""
echo "📁 Setting up application files..."

mkdir -p "$BUILD_DIR/files/lib"
mkdir -p "$BUILD_DIR/files/bin"
mkdir -p "$BUILD_DIR/files/share/applications"
mkdir -p "$BUILD_DIR/files/share/icons/hicolor"
mkdir -p "$BUILD_DIR/files/share/metainfo"

echo "  → Copying the app tree..."
cp -r "$DEB_APP_DIR" "$BUILD_DIR/files/lib/claude-desktop"

# chrome-sandbox is SUID root and unusable in a sandbox; zypak supersedes it.
rm -f "$BUILD_DIR/files/lib/claude-desktop/chrome-sandbox"

echo "  → Copying icons..."
# The package ships proper hicolor icons (16–256). Flatpak requires every
# exported icon to be named after the app ID.
icon_count=0
for src in "$DEB_SHARE_DIR"/icons/hicolor/*/apps/claude-desktop.png; do
    [ -f "$src" ] || continue
    size_dir="$(basename "$(dirname "$(dirname "$src")")")"
    install -Dm644 "$src" \
        "$BUILD_DIR/files/share/icons/hicolor/${size_dir}/apps/${APP_ID}.png"
    icon_count=$((icon_count + 1))
done
if [ "$icon_count" -eq 0 ]; then
    echo "❌ No hicolor icons found in the package."
    exit 1
fi
echo "    ${icon_count} icon sizes installed."

echo "  → Installing the launcher and self-updater..."
# The launcher runs the newer of this build and whatever claude-updater has
# downloaded since. The updater trusts only the bundled signing key.
install -m755 claude-launcher "$BUILD_DIR/files/bin/claude-desktop"
install -m755 claude-updater "$BUILD_DIR/files/bin/claude-updater"
install -Dm644 anthropic-apt-key.asc \
    "$BUILD_DIR/files/share/claude-updater/anthropic-apt-key.asc"
echo "$CLAUDE_VERSION" > "$BUILD_DIR/files/share/claude-updater/version"

echo "  → Installing MCP host-command passthrough..."
# Custom MCP servers name host tools (npx, uvx, docker...) that the runtime
# lacks; these symlinks hand them to the host. See claude-host-command.
install -m755 claude-host-command "$BUILD_DIR/files/bin/claude-host-command"
for cmd in node npm npx pnpm pnpx yarn bun bunx deno uv uvx docker podman; do
    ln -s claude-host-command "$BUILD_DIR/files/bin/$cmd"
done

echo "  → Installing desktop file..."
# Ship the package's own desktop entry — it carries the claude:// scheme
# handler, the .mcpb/.skill MIME types and the launcher actions. Only the icon
# name needs rewriting to the app ID. Exec= is rewritten by build-export.
DESKTOP_SRC="${DEB_SHARE_DIR}/applications/${APP_ID}.desktop"
if [ ! -f "$DESKTOP_SRC" ]; then
    echo "❌ ${APP_ID}.desktop is missing from the package."
    exit 1
fi
sed 's/^Icon=claude-desktop$/Icon='"${APP_ID}"'/' "$DESKTOP_SRC" \
    > "$BUILD_DIR/files/share/applications/${APP_ID}.desktop"

echo "  → Installing metainfo..."
cp "${APP_ID}.metainfo.xml" "$BUILD_DIR/files/share/metainfo/"

# ── Sanity checks ─────────────────────────────────────────────────────────────
echo ""
echo "🔎 Verifying the staged tree..."

APP_FILES="$BUILD_DIR/files/lib/claude-desktop"
for required in \
    "claude-desktop" \
    "resources/app.asar" \
    "resources/app.asar.unpacked/node_modules/node-pty/prebuilds/linux-x64/pty.node"
do
    if [ ! -e "${APP_FILES}/${required}" ]; then
        echo "❌ Missing ${required} — the app would not work."
        exit 1
    fi
done
if [ -e "${APP_FILES}/chrome-sandbox" ]; then
    echo "❌ chrome-sandbox is still present."
    exit 1
fi
echo "  ✓ App binary, app.asar and the Linux node-pty prebuild are in place."

# ── Finish, export, bundle ────────────────────────────────────────────────────
echo ""
echo "🔧 Finishing build..."

flatpak build-finish "$BUILD_DIR" \
    --share=network \
    --share=ipc \
    --socket=x11 \
    --socket=wayland \
    --socket=pulseaudio \
    --socket=session-bus \
    --device=dri \
    --filesystem=home \
    --filesystem=xdg-config/claude:create \
    --talk-name=org.freedesktop.Notifications \
    --talk-name=org.freedesktop.secrets \
    --talk-name=org.kde.StatusNotifierWatcher \
    --talk-name=org.freedesktop.portal.FileChooser \
    --talk-name=org.freedesktop.Flatpak \
    --command=claude-desktop

echo "📤 Exporting to repository..."
rm -rf repo
flatpak build-export repo "$BUILD_DIR"

echo "🎁 Creating bundle..."
flatpak build-bundle repo claude-desktop.flatpak "$APP_ID"

echo ""
echo "✅ Build complete!"
echo ""
echo "📦 Created: claude-desktop.flatpak"
echo "   Size: $(du -h claude-desktop.flatpak | cut -f1)"
echo ""
echo "To install or update this machine (from repo/, so flatpak update keeps working):"
echo "  ./install.sh"
echo ""
echo "To install on another machine:"
echo "  flatpak install --user claude-desktop.flatpak"
echo ""
echo "To run:"
echo "  flatpak run ${APP_ID}"
echo ""

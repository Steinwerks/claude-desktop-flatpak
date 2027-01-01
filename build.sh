#!/bin/bash
# Flatpak build for Claude Desktop, from Anthropic's official Linux .deb,
# using flatpak-builder.
# Requires: flatpak, flatpak-builder, ar (binutils), tar + xz/zstd
# Usage: ./build.sh [--no-bundle] [--keep-staging]

set -e

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()    { echo -e "${GREEN}✓${NC} $*"; }
warn()    { echo -e "${YELLOW}!${NC} $*"; }
error()   { echo -e "${RED}✗${NC} $*" >&2; }
section() { echo ""; echo "$*"; }

# ── Constants ─────────────────────────────────────────────────────────────────
APP_ID="com.anthropic.Claude"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MANIFEST="${SCRIPT_DIR}/${APP_ID}.yml"

# flatpak-builder builds against whatever the manifest says, so read the branch
# from there rather than keeping a second copy that can drift out of sync. To
# move runtimes, edit runtime-version and base-version in the manifest.
RUNTIME_VERSION="$(sed -n "s/^runtime-version: *'\{0,1\}\([0-9.]*\)'\{0,1\}/\1/p" "$MANIFEST")"
if [ -z "$RUNTIME_VERSION" ]; then
    echo "✗ Could not read runtime-version from ${MANIFEST}." >&2
    exit 1
fi

# Update these when Anthropic releases a new version.
# Check what's current with:  ./simple-build.sh --check-version
CLAUDE_VERSION="${CLAUDE_VERSION:-20.12914.0}"
DEB_SHA256="${DEB_SHA256:-eba23f1f2c15e93b358158a7f6a74507b865f77c7aabdd56d8d7aecab01f06ba}"

# Anthropic's official Linux apt repository. The pool .deb is a plain
# electron-builder tree (its own Electron, an untouched app.asar, Linux-native
# node-pty), so nothing here needs patching.
APT_BASE="https://downloads.claude.ai/claude-desktop/apt/stable"
DEB_FILE="claude-desktop_${CLAUDE_VERSION}_amd64.deb"
DEB_URL="${APT_BASE}/pool/main/c/claude-desktop/${DEB_FILE}"

STAGING_DIR="${SCRIPT_DIR}/build-staging"
WORK_DIR="${SCRIPT_DIR}/_deb_extract"
BUILD_DIR="${SCRIPT_DIR}/build-dir"
REPO_DIR="${SCRIPT_DIR}/repo"

# ── Flags ─────────────────────────────────────────────────────────────────────
NO_BUNDLE=false
KEEP_STAGING=false
for arg in "$@"; do
    case "$arg" in
        --no-bundle)    NO_BUNDLE=true ;;
        --keep-staging) KEEP_STAGING=true ;;
        --help|-h)
            echo "Usage: $0 [--no-bundle] [--keep-staging]"
            echo "  --no-bundle     Skip creating claude-desktop.flatpak (the app is still installed)"
            echo "  --keep-staging  Keep build-staging/ after build (useful for debugging)"
            exit 0
            ;;
    esac
done

# ── Cleanup ───────────────────────────────────────────────────────────────────
cleanup() {
    local exit_code=$?
    rm -rf "$WORK_DIR"
    if [ "$KEEP_STAGING" = false ] && [ -d "$STAGING_DIR" ]; then
        rm -rf "$STAGING_DIR"
    fi
    exit $exit_code
}
trap cleanup EXIT

# ── Banner ────────────────────────────────────────────────────────────────────
echo ""
echo "🔨 Claude Desktop Flatpak Builder (flatpak-builder)"
echo "   App: ${APP_ID}  |  Claude: v${CLAUDE_VERSION}  |  Runtime: ${RUNTIME_VERSION}"
echo ""

# ── 1. Prerequisites ──────────────────────────────────────────────────────────
section "🔍 Checking prerequisites..."

if ! command -v flatpak &>/dev/null; then
    error "flatpak is not installed."
    echo "  Fedora/Bazzite:   sudo dnf install flatpak"
    echo "  Ubuntu/Debian:    sudo apt install flatpak"
    echo "  Arch:             sudo pacman -S flatpak"
    exit 1
fi
info "flatpak: $(flatpak --version)"

# flatpak-builder may be a native binary or the org.flatpak.Builder flatpak
# (the usual choice on immutable systems like Bazzite, where layering costs a reboot).
if command -v flatpak-builder &>/dev/null; then
    FB=(flatpak-builder)
elif flatpak info org.flatpak.Builder &>/dev/null; then
    FB=(flatpak run org.flatpak.Builder)
else
    error "flatpak-builder is not installed."
    echo "  Any distro (no root, no reboot):"
    echo "    flatpak install -y flathub org.flatpak.Builder"
    echo "  Fedora (mutable):  sudo dnf install flatpak-builder"
    echo "  Ubuntu/Debian:     sudo apt install flatpak-builder"
    echo "  Arch:              sudo pacman -S flatpak-builder"
    echo ""
    echo "  Alternatively, use ./simple-build.sh which does not require flatpak-builder."
    exit 1
fi
info "flatpak-builder: $("${FB[@]}" --version 2>&1 | head -1)"

if ! command -v ar &>/dev/null; then
    error "ar is not installed (needed to unpack the .deb)."
    echo "  Bazzite:        already in the base image — nothing to install."
    echo "  Fedora:         sudo dnf install binutils"
    echo "  Ubuntu/Debian:  sudo apt install binutils"
    echo "  Arch:           sudo pacman -S binutils"
    exit 1
fi
info "ar: found"

if ! command -v tar &>/dev/null; then
    error "tar is not installed."
    exit 1
fi

if ! command -v wget &>/dev/null && ! command -v curl &>/dev/null; then
    error "Neither wget nor curl is installed. Please install one."
    exit 1
fi

# ── 2. Runtimes ───────────────────────────────────────────────────────────────
section "📦 Checking Flatpak runtimes..."

install_runtime_if_missing() {
    local ref="$1"
    # Match the exact branch: a bare name grep would match a different runtime
    # version (e.g. 24.08) and silently skip installing the one we need.
    if ! flatpak info "$ref" &>/dev/null; then
        warn "${ref} not found — installing from flathub..."
        flatpak install -y --noninteractive flathub "${ref}" || {
            error "Failed to install ${ref}. Make sure flathub is enabled:"
            echo "  flatpak remote-add --if-not-exists flathub https://flathub.org/repo/flathub.flatpakrepo"
            exit 1
        }
    else
        info "${ref} already installed."
    fi
}

install_runtime_if_missing "org.freedesktop.Platform//${RUNTIME_VERSION}"
install_runtime_if_missing "org.freedesktop.Sdk//${RUNTIME_VERSION}"
install_runtime_if_missing "org.electronjs.Electron2.BaseApp//${RUNTIME_VERSION}"

# ── 3. Download the official .deb ─────────────────────────────────────────────
section "⬇️  Fetching Claude Desktop v${CLAUDE_VERSION}..."

cd "$SCRIPT_DIR"

if [ -f "$DEB_FILE" ]; then
    info "${DEB_FILE} already downloaded — skipping."
else
    info "Downloading ${DEB_URL} ..."
    if command -v wget &>/dev/null; then
        wget -q --show-progress -O "$DEB_FILE" "$DEB_URL" || {
            error "Download failed. Check the current version with: ./simple-build.sh --check-version"
            rm -f "$DEB_FILE"
            exit 1
        }
    else
        curl -fL --progress-bar -o "$DEB_FILE" "$DEB_URL" || {
            error "Download failed. Check the current version with: ./simple-build.sh --check-version"
            rm -f "$DEB_FILE"
            exit 1
        }
    fi
fi

info "Verifying checksum..."
echo "${DEB_SHA256}  ${DEB_FILE}" | sha256sum -c --quiet || {
    error "SHA-256 mismatch — the download may be corrupt or the constants need updating."
    rm -f "$DEB_FILE"
    exit 1
}
info "Checksum OK."

# ── 4. Extract the .deb ───────────────────────────────────────────────────────
section "📂 Extracting the package..."

rm -rf "$WORK_DIR"
mkdir -p "${WORK_DIR}/root"

# The payload member is data.tar.xz today; read its real name so a switch to
# .zst or .gz does not break the build.
DATA_MEMBER="$(ar t "$DEB_FILE" | grep '^data\.tar' | head -1)"
if [ -z "$DATA_MEMBER" ]; then
    error "No data.tar.* member in ${DEB_FILE}."
    exit 1
fi

case "$DATA_MEMBER" in
    *.xz)  TAR_DECOMP=(--xz) ;;
    *.zst) TAR_DECOMP=(--zstd) ;;
    *.gz)  TAR_DECOMP=(--gzip) ;;
    *.bz2) TAR_DECOMP=(--bzip2) ;;
    *.tar) TAR_DECOMP=() ;;
    *)     error "Unknown compression for ${DATA_MEMBER}."; exit 1 ;;
esac

ar p "$DEB_FILE" "$DATA_MEMBER" | tar -x "${TAR_DECOMP[@]}" -C "${WORK_DIR}/root"
info "Unpacked ${DATA_MEMBER}."

DEB_APP_DIR="${WORK_DIR}/root/usr/lib/claude-desktop"
DEB_SHARE_DIR="${WORK_DIR}/root/usr/share"
if [ ! -f "${DEB_APP_DIR}/resources/app.asar" ]; then
    error "${DEB_APP_DIR}/resources/app.asar is missing — the package layout changed."
    exit 1
fi
info "Found the app tree (Electron $(cat "${DEB_APP_DIR}/version" 2>/dev/null || echo '?'))."

# ── 5. Stage files for flatpak-builder ───────────────────────────────────────
section "📁 Staging files for flatpak-builder..."

rm -rf "$STAGING_DIR"
mkdir -p "${STAGING_DIR}/icons"

info "Copying the app tree..."
cp -r "$DEB_APP_DIR" "${STAGING_DIR}/claude-desktop"

# chrome-sandbox is SUID root and unusable in a sandbox; zypak supersedes it.
rm -f "${STAGING_DIR}/claude-desktop/chrome-sandbox"

# The launcher compares this with whatever claude-updater has downloaded.
echo "$CLAUDE_VERSION" > "${STAGING_DIR}/version"

# The package ships proper hicolor icons (16–256). Flatpak requires every
# exported icon to be named after the app ID.
info "Copying icons..."
icon_count=0
for src in "$DEB_SHARE_DIR"/icons/hicolor/*/apps/claude-desktop.png; do
    [ -f "$src" ] || continue
    size_dir="$(basename "$(dirname "$(dirname "$src")")")"
    install -Dm644 "$src" "${STAGING_DIR}/icons/hicolor/${size_dir}/apps/${APP_ID}.png"
    icon_count=$((icon_count + 1))
done
if [ "$icon_count" -eq 0 ]; then
    error "No hicolor icons found in the package."
    exit 1
fi
info "${icon_count} icon sizes staged."

# Ship the package's own desktop entry — it carries the claude:// scheme
# handler, the .mcpb/.skill MIME types and the launcher actions. Only the icon
# name needs rewriting to the app ID. Exec= is rewritten by build-export.
info "Staging desktop entry..."
DESKTOP_SRC="${DEB_SHARE_DIR}/applications/${APP_ID}.desktop"
if [ ! -f "$DESKTOP_SRC" ]; then
    error "${APP_ID}.desktop is missing from the package."
    exit 1
fi
sed 's/^Icon=claude-desktop$/Icon='"${APP_ID}"'/' "$DESKTOP_SRC" \
    > "${STAGING_DIR}/${APP_ID}.desktop"

for required in \
    "claude-desktop" \
    "resources/app.asar" \
    "resources/app.asar.unpacked/node_modules/node-pty/prebuilds/linux-x64/pty.node"
do
    if [ ! -e "${STAGING_DIR}/claude-desktop/${required}" ]; then
        error "Missing ${required} — the app would not work."
        exit 1
    fi
done
info "Staging complete: ${STAGING_DIR}"

# ── 6. flatpak-builder ────────────────────────────────────────────────────────
section "🔧 Running flatpak-builder..."

cd "$SCRIPT_DIR"

# Absolute paths: when FB is the org.flatpak.Builder flatpak, the sandbox may
# not inherit this working directory.
#
# No --install: that installs from flatpak-builder's private cache repo and
# leaves the app's remote pointing there, so later `flatpak update`s pull a
# stale build. install.sh installs from repo/ instead (step 8).
"${FB[@]}" \
    --force-clean \
    --user \
    "$BUILD_DIR" \
    "${SCRIPT_DIR}/com.anthropic.Claude.yml"

info "Build complete."

# ── 7. Export ─────────────────────────────────────────────────────────────────
section "📤 Exporting to repository..."
rm -rf "$REPO_DIR"
flatpak build-export "$REPO_DIR" "$BUILD_DIR"
info "Repository written to: ${REPO_DIR}"

# ── 8. Install ────────────────────────────────────────────────────────────────
section "📥 Installing from ${REPO_DIR}..."
"${SCRIPT_DIR}/install.sh"
info "Installed."

# ── 9. Bundle ─────────────────────────────────────────────────────────────────
if [ "$NO_BUNDLE" = false ]; then
    section "🎁 Creating claude-desktop.flatpak bundle..."
    flatpak build-bundle "$REPO_DIR" "${SCRIPT_DIR}/claude-desktop.flatpak" "$APP_ID"
    info "Bundle created: claude-desktop.flatpak"
    echo "   Size: $(du -h "${SCRIPT_DIR}/claude-desktop.flatpak" | cut -f1)"
else
    warn "--no-bundle: skipping the bundle."
fi

# ── Done ──────────────────────────────────────────────────────────────────────
echo ""
echo -e "${GREEN}✅ Build complete!${NC}"
echo ""
if [ "$NO_BUNDLE" = false ]; then
    echo "📦 Created: claude-desktop.flatpak"
    echo ""
    echo "To install on another machine:"
    echo "  flatpak install --user claude-desktop.flatpak"
    echo ""
fi
echo "Installed from ${REPO_DIR} (remote claude-desktop-local)."
echo ""
echo "To run:"
echo "  flatpak run ${APP_ID}"
echo ""

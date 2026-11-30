#!/bin/bash
# Install or update Claude Desktop from this checkout's Flatpak repo (repo/,
# written by build.sh or simple-build.sh).
#
# The app is installed from a user remote, claude-desktop-local, that points at
# repo/. After a rebuild, a plain `flatpak update` picks up the new build, and
# between rebuilds it has nothing to do.
#
# Installs made another way get an origin remote of flatpak's own choosing.
# flatpak-builder --install points it at its private cache repo, a bundle
# reinstall keeps it, and from then on every `flatpak update` pulls the stale
# cache build and fails with "Update is older than current version". This
# script moves such an install over to the local remote.

set -euo pipefail

APP_ID="com.anthropic.Claude"
REMOTE="claude-desktop-local"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd -P)"
REPO_DIR="${SCRIPT_DIR}/repo"
REPO_URL="file://${REPO_DIR// /%20}"
REF="app/${APP_ID}/x86_64/master"

if [ ! -f "${REPO_DIR}/refs/heads/${REF}" ]; then
    echo "✗ No build in ${REPO_DIR} — run ./simple-build.sh or ./build.sh first." >&2
    exit 1
fi

# remote-modify also repairs the URL if the checkout has moved.
if flatpak remotes --user --columns=name | grep -qx "$REMOTE"; then
    flatpak remote-modify --user --url="$REPO_URL" "$REMOTE"
else
    echo "Adding the ${REMOTE} remote → ${REPO_URL}"
    flatpak remote-add --user --no-gpg-verify --no-enumerate \
        --title="Claude Desktop (local build)" "$REMOTE" "$REPO_URL"
fi

origin="$(flatpak info --user --show-origin "$APP_ID" 2>/dev/null || true)"

if [ "$origin" = "$REMOTE" ]; then
    flatpak update --user -y --noninteractive "$APP_ID"
else
    if [ -n "$origin" ]; then
        echo "Moving ${APP_ID} from remote '${origin}' to '${REMOTE}'..."
        # flatpak won't replace an installed build with an older one, even
        # from another remote ("Update is older than current version"). The
        # installed one may come from a later build elsewhere (another
        # checkout, a bundle), so re-commit repo/'s build with the current
        # time. Same content; only the timestamp changes.
        flatpak build-commit-from --force --timestamp=NOW \
            --src-ref="$REF" "$REPO_DIR" "$REF"
    fi
    # --reinstall switches the origin; app data in ~/.var/app is kept.
    flatpak install --user -y --noninteractive --reinstall "$REMOTE" "$APP_ID"

    # Drop the old origin remote if flatpak made it up (claude-origin, or
    # claude-origin-1 after a name clash). Without --force, remote-delete
    # refuses while anything is still installed from it.
    case "$origin" in
        *-origin|*-origin-[0-9]*)
            flatpak remote-delete --user "$origin" 2>/dev/null \
                && echo "Removed the stale '${origin}' remote." || true
            ;;
    esac
fi

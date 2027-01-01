#!/bin/bash
# Rebuild and reinstall the Claude Desktop Flatpak when Anthropic publishes a
# new release. Optional: the app already updates itself (claude-updater). This
# also moves the version built into the Flatpak and the pins in the checkout.
#
#   ./auto-update.sh              check once; rebuild + reinstall if newer
#   ./auto-update.sh --install    run that daily via a systemd user timer
#   ./auto-update.sh --uninstall  remove the timer
#
# A successful update also bumps the pins in build.sh and simple-build.sh in
# the working tree (not committed), so manual builds stay on the new version.

set -euo pipefail

APP_ID="com.anthropic.Claude"
UNIT="claude-desktop-update"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
UNIT_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user"

notify() {
    echo "$1: $2"
    command -v notify-send &>/dev/null \
        && notify-send --app-name="Claude Desktop" --icon="$APP_ID" "$1" "$2" || true
}

case "${1:-}" in
    --install)
        mkdir -p "$UNIT_DIR"
        cat > "${UNIT_DIR}/${UNIT}.service" << EOF
[Unit]
Description=Rebuild the Claude Desktop Flatpak when a new release is out
Wants=network-online.target
After=network-online.target

[Service]
Type=oneshot
ExecStart=${SCRIPT_DIR}/auto-update.sh
Nice=10
EOF
        cat > "${UNIT_DIR}/${UNIT}.timer" << EOF
[Unit]
Description=Daily check for a new Claude Desktop release

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
EOF
        systemctl --user daemon-reload
        systemctl --user enable --now "${UNIT}.timer"
        echo "Installed. Next check:"
        systemctl --user list-timers "${UNIT}.timer" --no-pager
        echo "Logs: journalctl --user -u ${UNIT}.service"
        exit 0
        ;;
    --uninstall)
        systemctl --user disable --now "${UNIT}.timer" 2>/dev/null || true
        rm -f "${UNIT_DIR}/${UNIT}.service" "${UNIT_DIR}/${UNIT}.timer"
        systemctl --user daemon-reload
        echo "Removed the ${UNIT} timer."
        exit 0
        ;;
    "") ;;
    *)
        sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'
        exit 1
        ;;
esac

cd "$SCRIPT_DIR"

# One run at a time — a manual run and the timer must not share build dirs.
exec 9> "${XDG_RUNTIME_DIR:-/tmp}/${UNIT}.lock"
flock -n 9 || { echo "Another update is already running."; exit 0; }

# --check-version prints the new constants only when the pin is behind.
check="$(./simple-build.sh --check-version)"
new_version="$(sed -n 's/^ *CLAUDE_VERSION="\(.*\)"$/\1/p' <<< "$check")"
new_sha="$(sed -n 's/^ *DEB_SHA256="\(.*\)"$/\1/p' <<< "$check")"

if [ -z "$new_version" ]; then
    if grep -q "up to date" <<< "$check"; then
        echo "Claude Desktop is up to date."
        exit 0
    fi
    notify "Claude Desktop update check failed" "Could not read the apt index."
    exit 1
fi

old_version="$(sed -n 's/^CLAUDE_VERSION="${CLAUDE_VERSION:-\(.*\)}"$/\1/p' simple-build.sh)"
echo "Updating Claude Desktop ${old_version} → ${new_version}"

if ! CLAUDE_VERSION="$new_version" DEB_SHA256="$new_sha" ./simple-build.sh; then
    notify "Claude Desktop ${new_version} build failed" \
        "The package layout may have changed. Run ./simple-build.sh in ${SCRIPT_DIR} to see why."
    exit 1
fi

if ! ./install.sh; then
    notify "Claude Desktop ${new_version} install failed" \
        "The build succeeded; run ./install.sh in ${SCRIPT_DIR} to see why."
    exit 1
fi

for script in build.sh simple-build.sh; do
    sed -i \
        -e "s/^CLAUDE_VERSION=\"\${CLAUDE_VERSION:-.*}\"$/CLAUDE_VERSION=\"\${CLAUDE_VERSION:-${new_version}}\"/" \
        -e "s/^DEB_SHA256=\"\${DEB_SHA256:-.*}\"$/DEB_SHA256=\"\${DEB_SHA256:-${new_sha}}\"/" \
        "$script"
done

# Each .deb is ~150 MB; keep only the one just built.
find "$SCRIPT_DIR" -maxdepth 1 -name 'claude-desktop_*_amd64.deb' \
    ! -name "claude-desktop_${new_version}_amd64.deb" -delete

notify "Claude Desktop updated to ${new_version}" \
    "Restart Claude to use it. Pins bumped in ${SCRIPT_DIR} (not committed)."

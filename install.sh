#!/usr/bin/env bash

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LABEL="com.mac.system.monitor"
PLIST_PATH="${HOME}/Library/LaunchAgents/${LABEL}.plist"

chmod +x "${SCRIPT_DIR}/config.sh" "${SCRIPT_DIR}/monitor.sh" "${SCRIPT_DIR}/install.sh"

if [[ ! -f "${SCRIPT_DIR}/.env" ]]; then
    cp "${SCRIPT_DIR}/.env.example" "${SCRIPT_DIR}/.env"
    echo "[INFO] Created .env from .env.example. Please edit ${SCRIPT_DIR}/.env before relying on alerts."
fi

# Read CHECK_INTERVAL from .env if present
CHECK_INTERVAL=300
if [[ -f "${SCRIPT_DIR}/.env" ]]; then
    # shellcheck disable=SC1090
    source "${SCRIPT_DIR}/.env"
    CHECK_INTERVAL="${CHECK_INTERVAL:-300}"
fi

mkdir -p "${HOME}/Library/LaunchAgents" "${SCRIPT_DIR}/logs"

cat > "${PLIST_PATH}" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key>
    <string>${LABEL}</string>
    <key>ProgramArguments</key>
    <array>
        <string>/bin/bash</string>
        <string>${SCRIPT_DIR}/monitor.sh</string>
    </array>
    <key>StartInterval</key>
    <integer>${CHECK_INTERVAL}</integer>
    <key>RunAtLoad</key>
    <true/>
    <key>ProcessType</key>
    <string>Background</string>
    <key>LowPriorityIO</key>
    <true/>
    <key>StandardOutPath</key>
    <string>${SCRIPT_DIR}/logs/monitor.out.log</string>
    <key>StandardErrorPath</key>
    <string>${SCRIPT_DIR}/logs/monitor.err.log</string>
</dict>
</plist>
EOF

GUI_DOMAIN="gui/$(id -u)"
launchctl bootout "${GUI_DOMAIN}/${LABEL}" >/dev/null 2>&1 || launchctl unload "${PLIST_PATH}" >/dev/null 2>&1 || true
launchctl bootstrap "${GUI_DOMAIN}" "${PLIST_PATH}" >/dev/null 2>&1 || launchctl load "${PLIST_PATH}"

echo "[OK] Installed and started LaunchAgent: ${LABEL} (interval: ${CHECK_INTERVAL}s)"

if command -v swiftc >/dev/null 2>&1 && [[ -f "${SCRIPT_DIR}/build_app.sh" ]]; then
    bash "${SCRIPT_DIR}/build_app.sh"
    cp -R "${SCRIPT_DIR}/MacSystemMonitor.app" /Applications/
    echo "[OK] Installed MacSystemMonitor.app to /Applications/"
fi

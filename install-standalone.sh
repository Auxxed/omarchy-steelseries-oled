#!/usr/bin/env bash
set -euo pipefail

# Standalone Linux installer for SteelSeries Apex OLED (no Omarchy required).
# Installs ~/.local/bin/steelseries-oled and optionally sets up a systemd user service.
REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
BIN_DIR="${HOME}/.local/bin"
UNIT_DIR="${HOME}/.config/systemd/user"
MODE="${1:-clock}"

mkdir -p "${BIN_DIR}" "${UNIT_DIR}"

cat > "${BIN_DIR}/steelseries-oled" <<EOF
#!/usr/bin/env bash
exec /usr/bin/python3 -I "${REPO_DIR}/apply.py" "\$@"
EOF
chmod +x "${BIN_DIR}/steelseries-oled"

echo "Installed ${BIN_DIR}/steelseries-oled"

if [[ "${MODE}" == "--service" ]]; then
  INFO_MODE="${2:-clock}"
  cat > "${UNIT_DIR}/steelseries-oled.service" <<EOF
[Unit]
Description=SteelSeries Apex OLED live display (${INFO_MODE})
After=graphical-session.target

[Service]
ExecStart=/usr/bin/python3 -I ${REPO_DIR}/apply.py --watch --info ${INFO_MODE}
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF
  systemctl --user daemon-reload
  systemctl --user enable --now steelseries-oled.service
  echo "Enabled steelseries-oled.service (--info ${INFO_MODE})."
else
  echo ""
  echo "Next steps:"
  echo "  1. One-time udev rule (allows non-root HID access):"
  echo "       sudo ${REPO_DIR}/install-udev.sh"
  echo "  2. Try it immediately:"
  echo "       steelseries-oled --have"
  echo "       steelseries-oled --watch --info clock     # or: system | media"
  echo "  3. Optional: install as an always-on systemd user service:"
  echo "       ${REPO_DIR}/install-standalone.sh --service clock"
fi

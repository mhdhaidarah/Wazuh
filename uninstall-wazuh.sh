#!/usr/bin/env bash
# Remove Wazuh (indexer, manager, dashboard) and ALL its data and configuration from this server.
#   curl -fsSL https://raw.githubusercontent.com/mhdhaidarah/Wazuh/main/uninstall-wazuh.sh | sudo bash
set -euo pipefail
# The installer of the version that is installed (wazuh-manager's package version), else 5.0.0.
WAZUH_VERSION="${WAZUH_VERSION:-$(dpkg-query -W -f='${Version}' wazuh-manager 2>/dev/null | sed -E 's/^([0-9]+\.[0-9]+\.[0-9]+).*/\1/')}"
WAZUH_VERSION="${WAZUH_VERSION:-5.0.0}"
WAZUH_MAJOR="${WAZUH_VERSION%%.*}"
[ "$(id -u)" -eq 0 ] || { echo "Please run as root: sudo bash $0" >&2; exit 1; }
echo "This removes Wazuh and ALL its alerts, agents and settings from $(hostname)."
if [ "${WAZUH_UNINSTALL_YES:-}" != "1" ]; then
  { exec 3</dev/tty; } 2>/dev/null || { echo "No terminal to confirm on. Run with WAZUH_UNINSTALL_YES=1 to remove without asking." >&2; exit 1; }
  read -r -p "Type YES to continue: " ans <&3
  [ "${ans}" = "YES" ] || { echo "Cancelled."; exit 1; }
fi
mkdir -p /root/wazuh-install && cd /root/wazuh-install
[ -f wazuh-install.sh ] || curl -fsSL -o wazuh-install.sh \
  "https://packages.wazuh.com/production/${WAZUH_MAJOR}.x/installation-assistant/wazuh-install-${WAZUH_VERSION}.sh"
bash ./wazuh-install.sh -u < /dev/null
rm -f /root/wazuh-credentials.txt
echo "Wazuh removed."

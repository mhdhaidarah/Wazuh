#!/usr/bin/env bash
# Wazuh all-in-one installer (Wazuh indexer + manager + dashboard on one server).
#
#   curl -fsSL https://raw.githubusercontent.com/mhdhaidarah/Wazuh/main/install-wazuh.sh | sudo bash
#
# What it does:
#   - Checks the OS (Ubuntu 24.04 / 26.04, RHEL 9 / 10, Amazon Linux 2023) and the hardware
#   - Downloads the official Wazuh installation assistant and runs it in all-in-one mode
#   - Puts nginx in front of the dashboard (https on 443, http on 80 redirects to it)
#   - Prints the dashboard address and the admin login, and saves them to /root/wazuh-credentials.txt
#
# Run it again on a server where Wazuh is already installed: it only prints the login again.
# Options (environment variables):
#   WAZUH_VERSION=5.0.0        install this version (default: the newest Wazuh release)
#   WAZUH_EXTRA_ADDRESS=x.x.x  extra IP/DNS name agents use to reach this server (public IP, FQDN)
set -euo pipefail

FALLBACK_VERSION="5.0.0"   # used only when the newest release cannot be found
installer_url() { echo "https://packages.wazuh.com/production/${1%%.*}.x/installation-assistant/wazuh-install-${1}.sh"; }
latest_version() {
  # Wazuh's newest release on GitHub (pre-releases are never "latest"), kept only if its installer is published.
  local v
  v="$(curl -fsSL --max-time 15 https://api.github.com/repos/wazuh/wazuh/releases/latest 2>/dev/null \
       | sed -nE 's/.*"tag_name": *"v?([0-9]+\.[0-9]+\.[0-9]+)".*/\1/p' | head -1)"
  if [ -n "${v}" ] && curl -fsI --max-time 15 "$(installer_url "${v}")" >/dev/null 2>&1; then echo "${v}"; else echo "${FALLBACK_VERSION}"; fi
}
WORK_DIR="/root/wazuh-install"
CRED_FILE="/root/wazuh-credentials.txt"
INDEXER_CRED="/etc/wazuh-indexer/export/credentials.env"
DASH_YML="/etc/wazuh-dashboard/opensearch_dashboards.yml"
DASH_PORT=8443   # the dashboard listens here on 127.0.0.1 only; nginx serves 443

log()  { echo -e "\n\033[1;36m==> $*\033[0m"; }
warn() { echo -e "\033[1;33mWARNING: $*\033[0m"; }
die()  { echo -e "\033[1;31mERROR: $*\033[0m" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "Please run as root:  sudo bash $0"

server_ip() { ip -4 route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src"){print $(i+1); exit}}'; }

print_login() {
  local pass ip
  pass="$(grep '^WAZUH_INDEXER_ADMIN_PASSWORD=' "${INDEXER_CRED}" | cut -d= -f2-)"
  ip="$(server_ip)"
  [ -n "${pass}" ] || die "Could not read the admin password from ${INDEXER_CRED}"
  umask 077
  cat > "${CRED_FILE}" <<CRED
Wazuh ${WAZUH_VERSION} - installed $(date -u +'%Y-%m-%d %H:%M UTC')
Dashboard: https://${ip}
User:      admin
Password:  ${pass}
CRED
  chmod 600 "${CRED_FILE}"
  cat <<SUMMARY

======================================================================
 Wazuh is installed and running.

  Dashboard:      https://${ip}
  User:           admin
  Password:       ${pass}

  Saved to:       ${CRED_FILE}  (root only)
  Show it again:  sudo cat ${CRED_FILE}

  The browser warns about the certificate the first time: it is
  self-signed. Choose "Advanced" -> "Proceed".

  Agents connect to this server on TCP 1514/1515 (and 1517 on Wazuh 5).
  Add agents from the dashboard: Agents management -> Deploy new agent.
======================================================================
SUMMARY
}

setup_nginx() {
  log "Putting nginx in front of the dashboard"
  export DEBIAN_FRONTEND=noninteractive
  if command -v apt-get >/dev/null; then apt-get install -y -q nginx >/dev/null; else dnf install -y -q nginx >/dev/null; fi
  # The dashboard moves to 127.0.0.1:${DASH_PORT}; only nginx is reachable from outside.
  sed -i -E "s/^server\.host:.*/server.host: 127.0.0.1/; s/^server\.port:.*/server.port: ${DASH_PORT}/" "${DASH_YML}"
  grep -q "^server.port: ${DASH_PORT}" "${DASH_YML}" || die "Could not move the dashboard to port ${DASH_PORT} in ${DASH_YML}"
  systemctl restart wazuh-dashboard
  # nginx uses the dashboard's own certificate (self-signed by the Wazuh root CA).
  install -d -m 700 /etc/nginx/ssl
  local crt key
  crt="$(sed -nE "s/^server\.ssl\.certificate:[[:space:]]*'?([^']+)'?.*/\1/p" "${DASH_YML}")"
  key="$(sed -nE "s/^server\.ssl\.key:[[:space:]]*'?([^']+)'?.*/\1/p" "${DASH_YML}")"
  [ -f "${crt}" ] && [ -f "${key}" ] || die "Could not find the dashboard certificate (${crt:-?}, ${key:-?}) in ${DASH_YML}"
  install -m 600 "${crt}" /etc/nginx/ssl/wazuh.pem
  install -m 600 "${key}" /etc/nginx/ssl/wazuh-key.pem
  local conf=/etc/nginx/conf.d/wazuh.conf
  [ -d /etc/nginx/sites-enabled ] && { rm -f /etc/nginx/sites-enabled/default; conf=/etc/nginx/sites-available/wazuh; }
  cat > "${conf}" <<NGINX
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;
    return 301 https://\$host\$request_uri;
}
server {
    listen 443 ssl default_server;
    listen [::]:443 ssl default_server;
    server_name _;
    ssl_certificate     /etc/nginx/ssl/wazuh.pem;
    ssl_certificate_key /etc/nginx/ssl/wazuh-key.pem;
    ssl_protocols TLSv1.2 TLSv1.3;
    client_max_body_size 100m;
    location / {
        proxy_pass https://127.0.0.1:${DASH_PORT};
        proxy_ssl_verify off;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto https;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_read_timeout 300s;
    }
}
NGINX
  [ "${conf}" = /etc/nginx/sites-available/wazuh ] && ln -sf "${conf}" /etc/nginx/sites-enabled/wazuh
  nginx -t >/dev/null 2>&1 || { nginx -t; die "nginx configuration test failed"; }
  systemctl enable --now nginx >/dev/null 2>&1; systemctl reload nginx
  local code=000
  for _ in $(seq 1 60); do
    code=$(curl -k -s -o /dev/null -w "%{http_code}" --max-time 5 https://127.0.0.1/app/login || true)
    case "${code}" in 200|302) break ;; esac
    sleep 5
  done
  case "${code}" in 200|302) echo "nginx -> dashboard: OK (HTTP ${code})" ;; *) warn "The dashboard did not answer through nginx yet (HTTP ${code}). Check: systemctl status wazuh-dashboard nginx" ;; esac
}

# Already installed: print the login, change nothing.
if [ -f "${INDEXER_CRED}" ] && systemctl is-active --quiet wazuh-dashboard 2>/dev/null; then
  log "Wazuh is already installed on this server"
  print_login
  exit 0
fi

log "Checking the system"
. /etc/os-release
case "${ID}:${VERSION_ID}" in
  ubuntu:24.04|ubuntu:26.04|rhel:9*|rhel:10*|amzn:2023) echo "OS: ${PRETTY_NAME} - supported" ;;
  *) die "${PRETTY_NAME} is not supported by Wazuh. Use Ubuntu 24.04 / 26.04, RHEL 9 / 10 or Amazon Linux 2023." ;;
esac
case "$(uname -m)" in x86_64|aarch64) ;; *) die "Only 64-bit x86_64 or ARM64 is supported." ;; esac
cores=$(nproc); ram_mb=$(free -m | awk 'NR==2{print $2}'); disk_gb=$(df -BG --output=avail / | tail -1 | tr -dc 0-9)
echo "CPU: ${cores} cores   RAM: ${ram_mb} MB   Free disk: ${disk_gb} GB"
[ "${cores}" -ge 4 ] && [ "${ram_mb}" -ge 7500 ] || warn "Wazuh recommends 4 CPU cores and 8 GB RAM for an all-in-one server (up to 25 agents). It will install, but it may be slow or stop under load."
[ "${disk_gb}" -ge 50 ] || warn "Less than 50 GB free on /. Wazuh recommends 120 GB for 90 days of alerts from 25 agents."
for p in 80 443 1514 1515 1517 9200 55000 ${DASH_PORT}; do
  if ss -ltnH "sport = :${p}" | grep -q .; then die "Port ${p} is already in use on this server. Wazuh needs it free."; fi
done

command -v curl >/dev/null || { apt-get update -q && apt-get install -y -q curl; }
WAZUH_VERSION="${WAZUH_VERSION:-$(latest_version)}"
INSTALLER_URL="$(installer_url "${WAZUH_VERSION}")"
log "Downloading the Wazuh ${WAZUH_VERSION} installation assistant"
mkdir -p "${WORK_DIR}" && cd "${WORK_DIR}"
curl -fsSL -o wazuh-install.sh "${INSTALLER_URL}" || die "Could not download ${INSTALLER_URL}"

log "Installing Wazuh (indexer + manager + dashboard). This takes 5-15 minutes."
args=(-a -id)
[ -n "${WAZUH_EXTRA_ADDRESS:-}" ] && args=(-as "${WAZUH_EXTRA_ADDRESS}" "${args[@]}")
bash ./wazuh-install.sh "${args[@]}" < /dev/null

[ -f "${INDEXER_CRED}" ] || die "The installation did not finish. See /var/log/wazuh-install.log"
setup_nginx
print_login

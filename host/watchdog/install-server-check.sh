#!/usr/bin/env bash
# Install the jeremy-n100 dead-man's switch on watchdog (192.168.68.94).
#   sudo bash install-server-check.sh
# Needs /etc/default/server-check with NTFY_URL=https://ntfy.sh/<topic> (mode 600), the same topic as
# NTFY_URL in the homelab's secrets/grafana.env.
# Installs: /usr/local/sbin/server-check, /etc/systemd/system/server-check.{service,timer}
set -euo pipefail
cd "$(dirname "$0")"
[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
grep -q '^NTFY_URL=https://' /etc/default/server-check 2>/dev/null \
    || { echo "put NTFY_URL=https://ntfy.sh/<topic> in /etc/default/server-check first"; exit 1; }
chmod 600 /etc/default/server-check
command -v curl >/dev/null || apt-get install -y curl

echo "== install"
install -m 755 -o root -g root server-check.sh /usr/local/sbin/server-check
install -m 644 -o root -g root server-check.service server-check.timer /etc/systemd/system/
systemctl daemon-reload

echo "== first run"
systemctl start server-check.service
journalctl -u server-check.service --since "-1 min" --no-pager -o cat | tail -5
[[ $(systemctl show -p Result --value server-check.service) == success ]] || { echo "FIRST RUN FAILED; timer not enabled"; exit 1; }

echo "== enable 1-minute timer"
systemctl enable --now server-check.timer
systemctl list-timers server-check.timer --no-pager
echo "All good."

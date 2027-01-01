#!/usr/bin/env bash
# Make watchdog's upsmon push low-battery and shutdown events to ntfy.
#   sudo bash install-ups-notify.sh        (after install-server-check.sh: reuses its NTFY_URL)
# Installs /usr/local/bin/ups-notify and /etc/nut/ups-notify.env, and adds NOTIFYCMD/NOTIFYFLAG lines to
# /etc/nut/upsmon.conf (original kept once as upsmon.conf.pre-notify). Safe to re-run. Sends a test push.
set -euo pipefail
cd "$(dirname "$0")"
[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
CONF=/etc/nut/upsmon.conf
CMD=/usr/local/bin/ups-notify
[[ -f $CONF ]] || { echo "$CONF not found: run this on watchdog"; exit 1; }
url=$(grep '^NTFY_URL=https://' /etc/default/server-check) || { echo "run install-server-check.sh first"; exit 1; }
if grep -E '^[[:space:]]*NOTIFYCMD' "$CONF" | grep -vF "$CMD"; then
    echo "$CONF already has the NOTIFYCMD above; nothing changed"; exit 1
fi

echo "== install"
install -m 755 -o root -g root ups-notify.sh "$CMD"
install -m 640 -o root -g nut /dev/null /etc/nut/ups-notify.env
echo "$url" > /etc/nut/ups-notify.env

echo "== test push (as user nut, like upsmon)"
runuser -u nut -- env NOTIFYTYPE=TEST "$CMD" "Test from watchdog: UPS pushes work."

echo "== config"
[[ -f $CONF.pre-notify ]] || cp -p "$CONF" "$CONF.pre-notify"
tmp=$(mktemp)
trap 'rm -f "$tmp"' EXIT
grep -vE '^[[:space:]]*(NOTIFYCMD|NOTIFYFLAG[[:space:]]+(LOWBATT|SHUTDOWN))([[:space:]]|$)|^# ups-notify:' "$CONF" > "$tmp"
cat >> "$tmp" <<EOF
# ups-notify: managed by host/watchdog/install-ups-notify.sh
NOTIFYCMD $CMD
NOTIFYFLAG LOWBATT SYSLOG+WALL+EXEC
NOTIFYFLAG SHUTDOWN SYSLOG+WALL+EXEC
EOF
cat "$tmp" > "$CONF"   # keeps the file's owner and mode

systemctl restart nut-monitor.service
sleep 3
systemctl is-active nut-monitor.service
echo "All good: a test push should be on your phone."

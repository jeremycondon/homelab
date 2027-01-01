#!/usr/bin/env bash
# Make this host a NUT client (upsmon secondary) of the UPS server on watchdog: it shuts down cleanly when
# the UPS is on battery and low, or when watchdog orders a forced shutdown.
#   sudo bash install-nut-client.sh        (needs secrets/nut.env)
# Writes: /etc/nut/nut.conf, /etc/nut/upsmon.conf (originals kept once as *.dist)
# Nothing is changed unless watchdog answers for the UPS.
set -euo pipefail
cd "$(dirname "$0")"
[[ $EUID -eq 0 ]] || { echo "run with sudo"; exit 1; }
ENV=../../secrets/nut.env
[[ -f $ENV ]] || { echo "missing secrets/nut.env (copy nut.env.example)"; exit 1; }
# shellcheck disable=SC1090
source "$ENV"
: "${NUT_UPS:?}" "${NUT_SERVER:?}" "${NUT_USER:?}" "${NUT_PASSWORD:?}"
[[ $NUT_PASSWORD != changeme ]] || { echo "set NUT_PASSWORD in secrets/nut.env"; exit 1; }

echo "== package"
dpkg -s nut-client >/dev/null 2>&1 || apt-get install -y nut-client

echo "== check the server"
upsc "$NUT_UPS@$NUT_SERVER" ups.status || { echo "no answer for $NUT_UPS@$NUT_SERVER; nothing changed"; exit 1; }

echo "== config"
for f in nut.conf upsmon.conf; do
  [[ ! -f /etc/nut/$f || -f /etc/nut/$f.dist ]] || cp -p "/etc/nut/$f" "/etc/nut/$f.dist"
done
install -m 640 -o root -g nut /dev/null /etc/nut/nut.conf
echo "MODE=netclient" > /etc/nut/nut.conf
install -m 640 -o root -g nut /dev/null /etc/nut/upsmon.conf
cat > /etc/nut/upsmon.conf <<EOF
# Managed by ~/homelab/host/nut-client; re-run install-nut-client.sh instead of editing.
MONITOR $NUT_UPS@$NUT_SERVER 1 $NUT_USER $NUT_PASSWORD secondary
MINSUPPLIES 1
SHUTDOWNCMD "/sbin/shutdown -h +0"
POLLFREQ 5
POLLFREQALERT 5
HOSTSYNC 15
DEADTIME 15
FINALDELAY 5
EOF

echo "== this host has no UPS of its own: stop the local server"
if systemctl cat nut-server.service >/dev/null 2>&1; then
  systemctl disable --now nut-server.service || true
  systemctl reset-failed nut-server.service 2>/dev/null || true
fi

echo "== start upsmon"
systemctl reset-failed nut-monitor.service 2>/dev/null || true
systemctl enable nut-monitor.service
systemctl restart nut-monitor.service
sleep 7
systemctl is-active nut-monitor.service
journalctl -u nut-monitor.service --since "-15 sec" --no-pager -o cat
# upsmon keeps running after a rejected login, so check the server lists this host's address
# (watchdog's own upsmon shows up there too)
me=$(ip -o route get "$NUT_SERVER" | grep -oP 'src \K\S+')
clients=$(upsc -c "$NUT_UPS@$NUT_SERVER" || true)
echo "Clients on $NUT_SERVER:"
echo "$clients"
grep -qF "$me" <<<"$clients" || { echo "WARNING: $me is not logged in; check the user/password and the log above"; exit 1; }

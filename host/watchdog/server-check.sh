#!/usr/bin/env bash
# Dead-man's switch for jeremy-n100, run on watchdog (192.168.68.94) every minute by server-check.timer.
# Grafana alerting lives on the server, so it can't report the server itself going away: this does,
# posting straight to ntfy. One push when it's been failing for FAIL_AFTER minutes, one when it recovers.
# A push that can't be sent (internet down too) is retried every minute until it gets out.
#   Checks: server answers ping, and Grafana answers /api/health through Traefik (= Docker, Traefik and
#   Grafana are up; if Prometheus dies instead, Grafana's own rules go to Error and notify).
# Config: /etc/default/server-check (NTFY_URL=https://ntfy.sh/<topic>, same topic as secrets/grafana.env).
set -uo pipefail

SERVER=${SERVER:-192.168.68.91}
GRAFANA_HOST=${GRAFANA_HOST:-grafana.pi-io.net}
FAIL_AFTER=${FAIL_AFTER:-5}
STATE_DIR=/var/lib/server-check
: "${NTFY_URL:?set NTFY_URL in /etc/default/server-check}"

mkdir -p "$STATE_DIR"
fails=$(cat "$STATE_DIR/fails" 2>/dev/null || echo 0)
alerted=$(cat "$STATE_DIR/alerted" 2>/dev/null || echo 0)   # nonzero = the down push was sent

ntfy() {   # ntfy <priority> <tags> <title> <message>; fails if the push wasn't sent
    curl -fsS -m 15 -H "Priority: $1" -H "Tags: $2" -H "Title: $3" -d "$4" "$NTFY_URL" >/dev/null \
        || { echo "ntfy push failed, retrying next run"; return 1; }
}

problem=""
if ! ping -c 3 -W 2 -q "$SERVER" >/dev/null 2>&1; then
    problem="jeremy-n100 ($SERVER) doesn't answer ping: powered off, hung or off the network."
elif ! grep -q '"database": *"ok"' <<<"$(curl -sk -m 10 --resolve "$GRAFANA_HOST:443:$SERVER" "https://$GRAFANA_HOST/api/health")"; then
    problem="jeremy-n100 answers ping but Grafana doesn't (https://$GRAFANA_HOST/api/health): Docker, Traefik or Grafana is down, so no other alerts can be sent. Check: docker compose ps"
fi

if [[ -n $problem ]]; then
    fails=$((fails + 1))
    echo "check failed ($fails): $problem"
    if (( fails >= FAIL_AFTER && alerted == 0 )); then
        ntfy 5 rotating_light "Critical: homelab server down" "$problem (failing for $fails min, reported by watchdog)" \
            && alerted=1
    fi
else
    # if the push fails, keep the state so the next run tries again
    if (( alerted == 0 )) \
        || ntfy 3 white_check_mark "Resolved: homelab server down" "jeremy-n100 and Grafana are answering again (down about $fails min)."; then
        fails=0
        alerted=0
    fi
fi

echo "$fails" >"$STATE_DIR/fails"
echo "$alerted" >"$STATE_DIR/alerted"

#!/usr/bin/env bash
# upsmon NOTIFYCMD on watchdog: pushes UPS low-battery and shutdown events straight to ntfy. Grafana has the same
# alert, but it runs on jeremy-n100, which is halting by the time the alert would go out.
# upsmon runs this as user nut with the message as $1 and the event in NOTIFYTYPE.
# Config: /etc/nut/ups-notify.env (NTFY_URL=...), written by install-ups-notify.sh.
set -uo pipefail
# shellcheck disable=SC1091
source /etc/nut/ups-notify.env

prio=5 tags=rotating_light
case "${NOTIFYTYPE:-}" in
    LOWBATT)  title="Critical: UPS battery low"; text="The servers are about to shut down." ;;
    SHUTDOWN) title="Critical: UPS shutdown"; text="watchdog and jeremy-n100 are shutting down now; the UPS cuts power after." ;;
    *)        title="UPS: ${NOTIFYTYPE:-event}"; text=""; prio=3 tags=electric_plug ;;
esac
curl -fsS -m 10 -H "Priority: $prio" -H "Tags: $tags" -H "Title: $title" -d "${1:-} $text" "$NTFY_URL" >/dev/null

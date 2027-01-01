#!/bin/sh
# Daily Teleporter export of each Pi-hole (settings, blocklists, groups, local DNS records) to /backups,
# which is /data/pihole-backups on the host, so the nightly NVMe->ZFS backup (host/nvme-backup) keeps copies.
# Runs at RUN_AT (local time, before nvme-backup's 03:30). Pi-holes and app passwords come from PRIMARY and
# REPLICAS ("url|password", comma-separated), the same variables nebula-sync uses (secrets/pihole-sync.env).
# Restore: Pi-hole web UI > Settings > Teleporter > Import, or POST the zip to /api/teleporter.
# Run once now: docker exec pihole-backup /backup.sh --once
set -u

RUN_AT=${RUN_AT:-03:00}
KEEP_DAYS=${KEEP_DAYS:-30}
DEST=/backups

log() { echo "$(date '+%F %T') $*"; }

ntfy() {   # ntfy <title> <message>
    [ -n "${NTFY_URL:-}" ] || return 0
    curl -fsS -m 15 -H "Priority: 4" -H "Tags: warning" -H "Title: $1" -d "$2" "$NTFY_URL" >/dev/null \
        || log "ntfy push failed"
}

# export_one "url|password" -> pihole-<host>-<date>.zip in DEST
export_one() {
    url=${1%%|*}
    pw=${1#*|}
    host=$(echo "$url" | sed 's#^[a-z]*://##; s#[:/].*##')
    out="$DEST/pihole-$host-$(date +%F).zip"
    sid=$(curl -fsS -m 15 -X POST "$url/api/auth" --data "{\"password\":\"$pw\"}" \
        | sed -n 's/.*"sid":"\([^"]*\)".*/\1/p')
    if [ -z "$sid" ]; then
        log "$host: login failed"
        return 1
    fi
    curl -fsS -m 120 -H "X-FTL-SID: $sid" -o "$out.tmp" "$url/api/teleporter"
    rc=$?
    # log out: Pi-hole has a limited number of API sessions
    curl -fsS -m 15 -o /dev/null -X DELETE -H "X-FTL-SID: $sid" "$url/api/auth" || true
    if [ $rc -ne 0 ] || [ "$(head -c 2 "$out.tmp" 2>/dev/null)" != "PK" ]; then
        log "$host: export failed (curl exit $rc, or not a zip)"
        rm -f "$out.tmp"
        return 1
    fi
    mv "$out.tmp" "$out"
    log "$host: saved $out ($(wc -c < "$out") bytes)"
    # only after a good export, so a Pi-hole that keeps failing doesn't lose its last backups
    find "$DEST" -name "pihole-$host-*.zip" -mtime +"$KEEP_DAYS" -delete
}

run_all() {
    failed=""
    for entry in $(echo "$PRIMARY,$REPLICAS" | tr ',' ' '); do
        export_one "$entry" || failed="$failed ${entry%%|*}"
    done
    [ -z "$failed" ]
}

# run_all, retried twice 10 min apart; one ntfy push if it still fails
run_with_retries() {
    for attempt in 1 2 3; do
        run_all && return 0
        [ $attempt -lt 3 ] && sleep 600
    done
    ntfy "Pi-hole backup failed" "Teleporter export failed for:$failed. Logs: docker logs pihole-backup"
}

: "${PRIMARY:?set PRIMARY in secrets/pihole-sync.env}"
: "${REPLICAS:?set REPLICAS in secrets/pihole-sync.env}"
mkdir -p "$DEST"

if [ "${1:-}" = "--once" ]; then
    run_all
    exit
fi

log "backing up daily at $RUN_AT, keeping $KEEP_DAYS days"
while :; do
    # seconds until the next RUN_AT
    now=$(( $(date +%H | sed 's/^0//') * 3600 + $(date +%M | sed 's/^0//') * 60 + $(date +%S | sed 's/^0//') ))
    at=$(( $(echo "${RUN_AT%%:*}" | sed 's/^0//') * 3600 + $(echo "${RUN_AT##*:}" | sed 's/^0//') * 60 ))
    wait=$(( (at - now + 86400) % 86400 ))
    [ $wait -eq 0 ] && wait=86400
    sleep $wait
    run_with_retries
done

# Architecture

One Ubuntu server (`jeremy-n100`, .91) runs everything in Docker Compose. Small Pis around it run the
things that must survive the server being down: DNS, UPS control, and the dead-man's switch.

## 1. Hosts

```mermaid
flowchart LR
  subgraph LAN["LAN 192.168.68.0/24"]
    server["<b>jeremy-n100</b> .91<br/>Docker Compose<br/>ZFS pool tank"]
    dns1["<b>dns1</b> .93<br/>Pi-hole"]
    dns2["<b>dns2</b> .82<br/>Pi-hole + CUPS"]
    watchdog["<b>watchdog</b> .94<br/>NUT server + server-check"]
    piaware["<b>piaware</b><br/>ADS-B feeder"]
    hottub["<b>hottub</b><br/>ESP32 spa bridge"]
    printer["Printer .85"]
    ups[("UPS CP1500C")]
  end
  ups -- USB --> watchdog
  watchdog -- "NUT :3493" --> server
  dns2 --> printer
  server -. "DNS" .-> dns1 & dns2
  watchdog -. "ping + Grafana health" .-> server
  watchdog & server -- alerts --> ntfy(["ntfy.sh → phone"])
```

## 2. Request routing

```mermaid
flowchart LR
  client["Browser / app"] -- "*.DOMAIN → .91" --> traefik["Traefik :443<br/>TLS, HTTP→HTTPS"]
  traefik --> docker["Docker-label routers<br/>grafana · prometheus · portainer<br/>photos · uptime · traefik"]
  traefik --> host["Host-network services<br/>plex :32400 · home :8123"]
  traefik -- "dynamic/pi.yml" --> pis["pihole → dns1 nginx<br/>cups → dns2 nginx"]
  client -- "SMB" --> samba["Samba host network<br/>tank · files · documents · timemachine"]
```

Host-network services (Plex, Home Assistant, Samba, node_exporter) need discovery/mDNS/broadcast; everything
else is on the `homelab` bridge network.

## 3. Monitoring & alerting

```mermaid
flowchart LR
  subgraph server["jeremy-n100"]
    timers["systemd timers<br/>disk-health · nvme-backup"] -- ".prom textfiles" --> node["node_exporter"]
    cadvisor["cAdvisor"]
    exp["pihole-exporter ×2<br/>piaware-exporter<br/>nut-exporter<br/>blackbox DNS probes"]
    traefikm["Traefik :8082"]
    ha["Home Assistant /api/prometheus<br/>Deco mesh"]
    prom[("Prometheus")]
    graf["Grafana<br/>dashboards + alert rules"]
  end
  remote["Pis node_exporter :9100<br/>hottub :9100"]
  node & cadvisor & exp & traefikm & ha & remote --> prom --> graf -- "critical 4h / warning 12h" --> ntfy(["ntfy"])
```

Grafana can't report its own host dying — `host/watchdog/server-check` on watchdog covers that, and
`host/watchdog/ups-notify` pushes "battery low" and "shutting down", because the server halts before Grafana can.

## 4. Storage & backup

```mermaid
flowchart LR
  nvme["NVMe<br/>/data · docker volumes · /etc · repo"] -- "nightly 03:30<br/>rsync + DB dumps" --> bk["tank/backups/hosts/jeremy-n100<br/>@nvme-* snapshots<br/>30 daily + 12 monthly"]
  subgraph tank["ZFS pool tank"]
    media["media · photos · documents"]
    bk
    tm["backups/timemachine 2T quota"]
  end
  media --> plex["Plex ro"] & pp["PhotoPrism"]
  mac["Macs"] -- SMB --> tm
```

## 5. Config, secrets & updates

```mermaid
flowchart LR
  renovate["Renovate PRs<br/>digest-pinned images"] --> ci["CI: Trivy scan<br/>+ cosign verify"] --> main["main"]
  main -- "make update" --> server["server: decrypt + compose pull + up"]
  secrets["secrets/*.enc<br/>SOPS + age"] -- "make decrypt-secrets" --> server
  key["age key<br/>backed up in 1Password"] -.-> secrets
```

## Where things live

| Path | What |
|---|---|
| `docker-compose.yml` | All containers |
| `services/<name>/` | Per-service config (Traefik, Prometheus, Grafana, HA, exporters) |
| `host/` | systemd units for the server (disk-health, nvme-backup, nut-client) and watchdog (server-check, ups-notify) |
| `pi/` | Pi-hole + CUPS bootstrap for the DNS Pis |
| `secrets/` | SOPS-encrypted `.enc` files + `.example` templates |

Details and runbooks: [README](../README.md), [pi/README](../pi/README.md).

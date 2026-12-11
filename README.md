# NodeN8N – n8n für Proxmox (Einzeiler)

Installiert **n8n** (Workflow-Automation) als LXC-Container oder VM auf Proxmox VE –
Docker Compose, SQLite, Web-UI auf Port **5678**. Keine Cloud-Dienste, keine
Telemetrie (`N8N_DIAGNOSTICS_ENABLED=false`), kein Reverse Proxy.

> Repo: `https://github.com/HatchetMan111/NodeN8N-Proxmox` (Branch `main`).
> Der Einzeiler lädt Outer- und Inner-Installer sowie die Compose-Datei direkt von dort.

## Installation (auf dem Proxmox-Host als root)

```bash
bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/NodeN8N-Proxmox/main/install/n8n.sh)"
```

Standardmäßig wird die **nächste freie ID** verwendet und der Gast heißt `NodN8N`
(2 vCPU / 2048 MB RAM / 8 GB Disk, unprivilegiert, `nesting=1,keyctl=1`, `onboot=1`).

Bestehenden Container aktualisieren (z. B. ID 110):

```bash
CT_ID=110 bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/NodeN8N-Proxmox/main/install/n8n.sh)"
```

### Optionen

```bash
bash n8n.sh --ctid 150 --hostname NodN8N --cores 2 --memory 2048 --disk 8 \
  --bridge vmbr0 --storage local-lvm

bash n8n.sh --type vm --ctid 151    # VM statt LXC (cloud-init)
bash n8n.sh --ctid 150 --update     # n8n-Image im bestehenden Gast aktualisieren
bash n8n.sh --ctid 150 --uninstall  # n8n-Stack im Gast entfernen (Docker bleibt)
bash n8n.sh --ctid 150 --with-sandbox  # Assistant-Sandbox mit aktivieren (Dev/Test)
bash n8n.sh --debug                 # bash -x + komplette Fehlerkette
bash n8n.sh --help
```

| Option | Bedeutung | Default |
|---|---|---|
| `--ctid ID` | Container-/VM-ID | nächste freie ID (`pvesh get /cluster/nextid`) |
| `--hostname NAME` | Hostname / VM-Name | `NodN8N` |
| `--type lxc\|vm` | LXC oder VM (cloud-init) | `lxc` |
| `--cores`, `--memory`, `--disk` | Ressourcen | 2 / 2048 MB / 8 GB |
| `--storage`, `--template-store`, `--bridge` | Proxmox-Ziele | auto / `local` / `vmbr0` |
| `--password`, `--ssh-key` | Zugang zum Gast | zufällig (Datei unter `/root/`) / keiner |
| `--update` | `docker compose pull && up -d` im Gast | – |
| `--uninstall` | Container + Volume + `/opt/n8n` löschen | – |
| `--with-sandbox` | Assistant-Sandbox (Profile `sandbox`) mit ausbringen; RAM/Disk-Defaults werden auf 4096 MB/16 GB angehoben | aus |
| `--debug` | `bash -x`, volle Fehlerkette | aus |

Umgebungsvariablen: `CT_ID`, `CORES`, `RAM`, `DISK`, `TZ` (Default `Europe/Berlin`),
`N8N_VERSION` (Default `latest`), `N8N_SANDBOX_VERSION`, `DEBUG=1`.

Hinweise:

- Explizit gesetzte `--cores`/`--memory`/`--disk` (oder Env-Werte) werden auch im
  VM-Modus respektiert statt mit VM-Defaults überschrieben.
- `--update`/`--uninstall` verlangen eine bestehende ID (`--ctid`); auf einer
  frischen ID bricht der Installer ab, statt erst einen Gast anzulegen.
- Mit `N8N_VERSION=<version>` (z. B. `1.70.0`) + `--update` wird das Image in der
  `.env` auf diese Version gepinnt; ohne Wert bleibt ein vorhandener Pin erhalten.
  Bei jedem Lauf werden `N8N_HOST`/`WEBHOOK_URL` in der `.env` auf die aktuelle
  Gast-IP gezogen (Encryption-Key bleibt unverändert).

## Was das Script macht

1. Prüft Host/Tools (`pct`, `qm`, `pvesh`, `pvesm`, `pveam`), nimmt die nächste freie ID.
2. Löst die Download-Hosts (Debian, Docker, n8n-Registry) auf dem **Proxmox-Host** auf
   und pinnt sie per `pct push` in die `/etc/hosts` des Gastes – der Gast hängt damit
   nicht an flakigem DNS. Fallback-IPs sind eingebaut.
3. Lädt das neueste `debian-12-standard`-Template (bzw. Debian-Cloud-Image für VMs)
   und erstellt den Gast `NodN8N`; **vorhandene IDs werden aktualisiert, nicht neu gebaut**.
4. Der Inner-Installer im Gast: entfernt evtl. vorhandenes **LocalDash** restlos
   (Service, Verzeichnisse, User), richtet Docker CE + Compose ein und startet den
   n8n-Stack unter `/opt/n8n` (Volume `n8n_data` für SQLite, Credentials, Keys).
5. Verifiziert `systemctl is-active docker` und `GET /healthz` auf Port 5678 und
   gibt am Ende `http://<IP>:5678` aus.

## Nach der Installation

- **UI:** `http://<gast-ip>:5678` – beim ersten Aufruf den **Owner-Account anlegen**
  (n8n bringt eigene Benutzerverwaltung mit).
- **Stack:** `/opt/n8n/docker-compose.yml`, `/opt/n8n/.env` (0600, enthält den Encryption-Key).
- **Dienst:** Docker-Container `n8n` mit `restart: unless-stopped` – startet nach
  Reboot automatisch (`onboot=1` + Docker-Autostart).
- **Logs des Stacks:** `pct exec <ID> -- bash -c 'cd /opt/n8n && docker compose logs -n 50'`.

### Wichtig: Encryption-Key sichern

`N8N_ENCRYPTION_KEY` in `/opt/n8n/.env` verschlüsselt alle gespeicherten
Credentials. **Ohne diesen Key sind Backups wertlos** – `.env` immer mitsichern.
Der Key wird einmalig erzeugt und bei jedem weiteren Lauf unverändert übernommen.

## Produktiv nutzen

### Ersteinrichtung

Beim ersten Aufruf der Web-UI legst du den **Owner-Account** an (E-Mail +
Passwort) – dieser Account verwaltet die Installation. Weitere Nutzer-Accounts
legst du danach über die UI an bzw. lädst sie ein. Workflows, Credentials und
Nodes erklärt die offizielle Doku: https://docs.n8n.io

### Zugriff einrichten

**Variante A – nur LAN/VPN (Standard, empfohlen fürs Heimnetz):**
Die UI ist unter `http://<gast-ip>:5678` im eigenen Netz bzw. VPN
(z. B. Tailscale) erreichbar. **Kein Port-Forwarding** im Router auf den Gast –
HTTP ist unverschlüsselt, die Zugangsdaten liegen zwar verschlüsselt im Volume,
der Login-Verkehr selbst aber im Klartext.

**Variante B – mit Domain und TLS (Reverse Proxy):**
Ein Reverse Proxy (Caddy, nginx, Traefik) auf einem anderen Host oder im Gast
terminiert TLS und leitet auf `<gast-ip>:5678` weiter. Danach in der
`/opt/n8n/.env` im Gast (Datei bleibt 0600) die Domain eintragen:

```ini
N8N_HOST=n8n.example.com
N8N_PROTOCOL=https
N8N_SECURE_COOKIE=true
WEBHOOK_URL=https://n8n.example.com/
# optional, wenn der Proxy im selben Gast läuft:
N8N_BIND=127.0.0.1
```

Anschließend im Gast `cd /opt/n8n && docker compose up -d`. Der Installer
erkennt eigene Domain-Werte in der `.env` und überschreibt sie bei Updates
**nicht** (nur auto-generierte IP-Werte zieht er auf die aktuelle Gast-IP nach).
`WEBHOOK_URL` muss zur externen Erreichbarkeit passen, sonst liefern
Webhook-Workflows falsche Callback-URLs.

Caddy-Beispiel für den Proxy:

```caddyfile
n8n.example.com {
	reverse_proxy <gast-ip>:5678
}
```

### Assistant-Sandbox (optional, nur für n8n Assistant)

Für den KI-Assistenten im Editor („Add a code sandbox“) ist die Sandbox nötig –
für klassische Workflows ist sie es **nicht**, der Dialog kann dann einfach
übersprungen werden. Mit `--with-sandbox` bringt der Installer den
Bündel-Sandbox-Stack von n8n (`sandbox-api` + privileged Docker-in-Docker-Runner)
im selben Compose-Netz mit aus und generiert die Secrets. **Achtung:** Das ist
laut n8n-Doku Entwicklung/Test mit schwacher Isolation (privileged Runner) –
für Produktion empfiehlt n8n den Sandbox-Service mit Sysbox auf Kubernetes
oder Daytona. Der Installer gibt in der Abschlussausgabe die Werte für den
Dialog aus:

```
Assistant-Sandbox: aktiviert (Dev/Test, privileged Runner)
Sandbox-Dialog Service-URL: http://sandbox-api:8080
Sandbox-Dialog API-Key    : <64-stelliger Hex-Key>
```

Diese beiden Werte trägst du in den Dialog ein (Service-URL ist der interne
Compose-DNS-Name, kein Platzhalter aus dem Dialog). Der Key liegt zusätzlich
im Gast in `/opt/n8n/.env` (`N8N_SANDBOX_SERVICE_API_KEY`, 0600) und auf dem
Host unter `/root/n8n-sandbox-api-key`. Für den Assistant brauchst du außerdem
einen LLM-Key (OpenRouter/Anthropic/OpenAI) – den trägst du wie in der
n8n-Doku beschrieben ein. Ohne `--with-sandbox` wird die Sandbox nicht
mitinstalliert; ein späterer Lauf mit `--ctid <ID> --with-sandbox` aktiviert
sie nachträglich (bestehende Secrets/Daten bleiben).

### Updates und Neuinstallation

- **Aktualisieren** (Daten + Encryption-Key bleiben): bestehende ID mit dem
  Einzeiler erneut laufen lassen oder explizit mit `--update` (siehe oben).
  Vor Versions-Sprüngen Backup ziehen (nächster Abschnitt).
- **Echt neu installieren**: Das geht nur mit neuem Gast – ein Lauf mit
  bekannter ID ist immer ein Update. Also erst den alten Gast zerstören
  (**Daten gehen verloren**, vorher Backup, falls nötig) und dann neu installieren:

  ```bash
  pct stop <ID> && pct destroy <ID>     # bzw. qm stop/qm destroy <ID> bei VM
  bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/NodeN8N-Proxmox/main/install/n8n.sh)"
  ```

## Backup / Restore

```bash
CT=110   # im Gast ausführen (pct exec $CT -- bash -c '...')
docker run --rm -v n8n_n8n_data:/data -v /root:/backup alpine \
  tar czf /backup/n8n-data-$(date +%F).tar.gz -C /data .
cp /opt/n8n/.env /root/n8n-env-$(date +%F).bak
```

Restore: Volume `n8n_n8n_data` neu befüllen, `.env` nach `/opt/n8n/.env`
zurückkopieren, `docker compose up -d` in `/opt/n8n`.

## Reboot-Test (Reboot-sicher belegen)

```bash
CT=110
pct reboot "$CT"
sleep 60
pct exec "$CT" -- systemctl is-active docker
curl -fs "http://<LXC-IP>:5678/healthz" && echo WEB_UI_OK
```

Erwartung: `active` und `{"status":"ok"}`.

## Debugging

- Jeder Fehler liefert **Befehl + Zeile + Exit-Code + Log-Auszug + Docker-Status**,
  nie nur die letzte Zeile.
- Voll-Log Host: `/var/log/n8n-install-<zeit>.log` (Inner: `/var/log/n8n-install-inner.log`).
- `bash n8n.sh --debug` aktiviert `bash -x`.
- Im Gast: `pct exec 110 -- journalctl -u docker -n 100 --no-pager`.

## Migration von LocalDash

Ein Gast, in dem noch LocalDash (Port 8080) läuft, wird beim nächsten Lauf des
Installers automatisch bereinigt: systemd-Unit, `/opt/localdash`, `/var/lib/localdash`
und der User `localdash` werden entfernt – n8n-Daten (Volume) bleiben unangetastet.
Die LocalDash-App-Codes sind aus diesem Repo entfernt; alte Specs/Pläne stehen unter
`docs/superpowers/` als Historie (markiert als abgelöst).

## Voraussetzungen

- Proxmox VE 8.x, Root auf dem Host, Internetzugang.
- Debian-12-Template (`pveam`) für LXC bzw. Debian-12-Cloud-Image für VMs.
- LXC läuft unprivilegiert mit `nesting=1,keyctl=1` (Docker-Voraussetzung).

## Lokale Entwicklung / Tests

```bash
bash tests/validate_compose.sh     # statischer Compose-Check
bash -n install/*.sh tests/*.sh    # Syntax
shellcheck -S warning install/*.sh tests/*.sh
bash tests/mock_proxmox.sh         # Offline-Test mit gemockten pct/qm/pvesh/pveam
```

Der Mock-Harness deckt ab: Einzeiler-Lauf (LXC), Idempotenz (zweiter Lauf ohne
`pct create`), Reboot-Simulation, VM-Smoke, DNS-Pin-Format, keyctl=1, Docker-Setup,
LocalDash-Cleanup, Encryption-Key-Idempotenz und Update/Uninstall-Modi.

#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP="$(mktemp -d)"
BIN="$TMP/bin"
STATE="$TMP/state"
mkdir -p "$BIN" "$STATE"
trap 'rm -rf "$TMP"' EXIT

# Statischer Compose-Check zuerst (Assets müssen zum Inner passen).
bash "$ROOT/tests/validate_compose.sh" || { echo "FAIL: Compose-Assets ungültig."; exit 1; }

# Repo-Aufräumen prüfen (LocalDash-Payload muss weg sein).
[[ ! -d "$ROOT/app" ]] || { echo "FAIL: app/ existiert noch."; exit 1; }
[[ ! -d "$ROOT/web" ]] || { echo "FAIL: web/ existiert noch."; exit 1; }
[[ ! -f "$ROOT/systemd/localdash.service" ]] || { echo "FAIL: localdash.service existiert noch."; exit 1; }
grep -q 'n8n' "$ROOT/README.md" || { echo "FAIL: README erwähnt n8n nicht."; exit 1; }

cat > "$BIN/pvesh" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-} ${2:-}" == "get /cluster/nextid" ]]; then
  echo 900
fi
exit 0
STUB

cat > "$BIN/pvesm" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "path" ]]; then
  echo "${MOCK_STATE:-/tmp}/snippets/$(basename "${2:-}")"
  exit 0
fi
if [[ "${1:-}" == "status" && "${2:-}" == "--storage" ]]; then
  exit 0
fi
if [[ "${1:-}" == "status" && "$*" == *snippets* ]]; then
  echo "Name Status Content Volumes"
  echo "local available snippets 0"
  exit 0
fi
if [[ "${1:-}" == "status" ]]; then
  echo "Name Status Content Volumes"
  echo "local-lvm available rootdir 1"
fi
exit 0
STUB

cat > "$BIN/pveam" <<'STUB'
#!/usr/bin/env bash
case "${1:-}" in
  update) exit 0 ;;
  available) echo "debian-12-standard_12.7-1_amd64.tar.zst" ;;
  list) exit 1 ;;
  download) echo "[MOCK] pveam download $*" ;;
esac
exit 0
STUB

cat > "$BIN/pct" <<'STUB'
#!/usr/bin/env bash
STATE="${MOCK_STATE:?}"
case "${1:-}" in
  config)
    if [[ -f "$STATE/pct-${2:-}" ]]; then
      echo "memory: 2048"
      echo "rootfs: local-lvm:vm-${2:-}-disk-0,size=8G"
      exit 0
    else
      exit 1
    fi
    ;;
  status)
    if [[ -f "$STATE/pct-started-${2:-}" ]]; then
      echo "status: running"; exit 0
    elif [[ -f "$STATE/pct-${2:-}" ]]; then
      echo "status: stopped"; exit 0
    else
      exit 1
    fi
    ;;
  create) echo "created" > "$STATE/pct-${2:-}"; echo "[MOCK] pct create $*" ;;
  start) touch "$STATE/pct-started-${2:-}"; echo "[MOCK] pct start $*" ;;
  push) echo "[MOCK] pct push $*"; [[ -f "${3:-}" ]] && cat "${3:-}" ;;
  reboot) touch "$STATE/pct-started-${2:-}"; echo "[MOCK] pct reboot $*" ;;
  exec)
    shift
    guest="$1"
    shift
    [[ "${1:-}" == "--" ]] && shift
    case "${1:-}" in
      hostname) echo "10.20.30.40" ;;
      grep) echo "mock-sandbox-api-key-1234" ;;
      systemctl) echo "active" ;;
      curl) echo '{"status":"ok","version":"1.0.0"}' ;;
      journalctl) echo "[MOCK] journal" ;;
      *) echo "[MOCK] pct exec $guest -- $*" ;;
    esac
    ;;
  *) echo "[MOCK] pct $*" ;;
esac
exit 0
STUB

cat > "$BIN/qm" <<'STUB'
#!/usr/bin/env bash
STATE="${MOCK_STATE:?}"
case "${1:-}" in
  config)
    if [[ -f "$STATE/vm-${2:-}" ]]; then
      echo "memory: 2048"
      echo "scsi0: local-lvm:vm-${2:-}-disk-0,size=8G"
      exit 0
    else
      exit 1
    fi
    ;;
  status)
    if [[ -f "$STATE/vm-started-${2:-}" ]]; then
      echo "status: running"; exit 0
    elif [[ -f "$STATE/vm-${2:-}" ]]; then
      echo "status: stopped"; exit 0
    else
      exit 1
    fi
    ;;
  create) echo "created" > "$STATE/vm-${2:-}"; echo "[MOCK] qm create $*" ;;
  start) touch "$STATE/vm-started-${2:-}"; echo "[MOCK] qm start $*" ;;
  guest)
    if [[ "${2:-}" == "cmd" ]]; then
      echo '{"result":[{"name":"eth0","ip-addresses":[{"ip-address":"10.20.30.41"}]}]}'
    elif [[ "${2:-}" == "exec" ]]; then
      if [[ "$*" == *systemctl* ]]; then echo '{"exitcode":"0","out-data":"active\n"}'; fi
      if [[ "$*" == *curl* ]]; then echo '{"exitcode":"0","out-data":"{\"status\":\"ok\"}"}'; fi
    fi
    ;;
  importdisk|set|start|reboot|stop|destroy) echo "[MOCK] qm $*" ;;
  *) echo "[MOCK] qm $*" ;;
esac
exit 0
STUB

cat > "$BIN/id" <<'STUB'
#!/usr/bin/env bash
if [[ "${1:-}" == "-u" ]]; then
  echo 0
  exit 0
fi
echo "uid=0(root) gid=0(root) groups=0(root)"
STUB

cat > "$BIN/curl" <<'STUB'
#!/usr/bin/env bash
out=""
prev=""
for arg in "$@"; do
  if [[ "$prev" == "-o" ]]; then out="$arg"; fi
  prev="$arg"
done
if [[ -n "$out" ]]; then
  if [[ "$*" == *n8n-inner.sh* && -f "${MOCK_REPO_INNER:-}" ]]; then
    cat "$MOCK_REPO_INNER" > "$out"
  else
    printf 'mock-cloud-image' > "$out"
  fi
  exit 0
fi
echo '{"status":"ok","version":"1.0.0"}'
STUB

cat > "$BIN/getent" <<'STUB'
#!/usr/bin/env bash
exit 2
STUB

chmod +x "$BIN"/*

run_lxc_one_liner() {
  local log="$1"
  MOCK_STATE="$STATE" MOCK_REPO_INNER="$ROOT/install/n8n-inner.sh" \
    N8N_INNER="$ROOT/install/n8n-inner.sh" PATH="$BIN:$PATH" \
    bash -c "$(cat "$ROOT/install/n8n.sh")" n8n.sh --ctid 900 2>&1 | tee "$log"
}

echo "════ MOCK: Negativtests (Update/Arg-Guards) ════"
if MOCK_STATE="$STATE" PATH="$BIN:$PATH" bash "$ROOT/install/n8n.sh" --ctid 950 --update >"$TMP/neg-update.log" 2>&1; then
  echo "FAIL: --update auf nicht-existenter ID lief erfolgreich durch."
  exit 1
fi
sleep 1
grep -q "braucht einen bestehenden Gast" "$TMP/neg-update.log" || { echo "FAIL: --update-Guard meldet sich nicht."; exit 1; }
if MOCK_STATE="$STATE" PATH="$BIN:$PATH" bash "$ROOT/install/n8n.sh" --ctid >"$TMP/neg-arg.log" 2>&1; then
  echo "FAIL: --ctid ohne Wert lief erfolgreich durch."
  exit 1
fi
sleep 1
grep -q "braucht einen Wert" "$TMP/neg-arg.log" || { echo "FAIL: Arg-Guard meldet fehlenden Wert nicht."; exit 1; }
echo "NEGATIVTESTS_OK"

echo "════ MOCK: Installation (LXC, Einzeiler-Modus) ════"
run_lxc_one_liner "$TMP/install.log"

echo ""
echo "════ MOCK: Idempotenz (zweiter Lauf, gleiche ID) ════"
run_lxc_one_liner "$TMP/install2.log"

echo ""
echo "════ MOCK: Reboot-Simulation ════"
MOCK_STATE="$STATE" PATH="$BIN:$PATH" bash -c 'pct reboot 900'
echo "Docker nach Reboot:"
MOCK_STATE="$STATE" PATH="$BIN:$PATH" bash -c 'pct exec 900 -- systemctl is-active docker'
echo "Web-UI nach Reboot:"
MOCK_STATE="$STATE" PATH="$BIN:$PATH" bash -c 'pct exec 900 -- curl -fs http://localhost:5678/healthz'

echo ""
echo "════ MOCK: VM-Modus (mit expliziten Ressourcen, muss fehlschlagen statt still durchlaufen) ════"
MOCK_STATE="$STATE" VM_IMAGE_PATH="$TMP/vm-image.qcow2" PATH="$BIN:$PATH" \
  bash "$ROOT/install/n8n.sh" --ctid 901 --type vm --cores 4 --memory 4096 --disk 12 2>&1 \
  | tee "$TMP/vm.log" | tail -n 12

echo ""
echo "════ MOCK: Sandbox-Lauf (--with-sandbox, Dialog-Werte in der Ausgabe) ════"
MOCK_STATE="$STATE" MOCK_REPO_INNER="$ROOT/install/n8n-inner.sh" \
  N8N_INNER="$ROOT/install/n8n-inner.sh" PATH="$BIN:$PATH" \
  bash -c "$(cat "$ROOT/install/n8n.sh")" n8n.sh --ctid 900 --with-sandbox 2>&1 \
  | tee "$TMP/sandbox.log" | tail -n 20

echo ""
echo "════ MOCK: Uninstall (darf keine Health-Verifikation erwarten) ════"
MOCK_STATE="$STATE" MOCK_REPO_INNER="$ROOT/install/n8n-inner.sh" \
  N8N_INNER="$ROOT/install/n8n-inner.sh" PATH="$BIN:$PATH" \
  bash -c "$(cat "$ROOT/install/n8n.sh")" n8n.sh --ctid 900 --uninstall 2>&1 \
  | tee "$TMP/uninstall.log" | tail -n 8

# ── Assertions: Lauf 1 (frischer LXC) ──────────────────────────────
LOG="$TMP/install.log"
grep -q "INSTALLATION ERFOLGREICH" "$LOG" || { echo "FAIL: Install nicht erfolgreich."; exit 1; }
grep -q "pct start" "$LOG" || {
  echo "FAIL: LXC wurde nie gestartet (pct start fehlt im Installer)."
  exit 1
}
grep -q "pct push.*n8n-inner.sh" "$LOG" || {
  echo "FAIL: Inner-Script wurde nicht in den LXC übertragen (Einzeiler-Modus)."
  exit 1
}
grep -q "DNS_SERVERS=" "$LOG" || {
  echo "FAIL: DNS_SERVERS wird nicht an den Gast übergeben (DNS-Selbstheilung)."
  exit 1
}
grep -q "DNS_PINS=" "$LOG" || {
  echo "FAIL: DNS_PINS (Host-aufgelöste IPs) werden nicht an den Gast übergeben."
  exit 1
}
grep -q "n8n-pins" "$LOG" || {
  echo "FAIL: Download-Hosts wurden nicht vom Outer-Installer in den Gast gepinnt."
  exit 1
}
grep -qE '^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+[[:space:]]+deb\.debian\.org' "$LOG" || {
  echo "FAIL: Pins liegen nicht im Format 'IP hostname' vor (glibc ignoriert sie sonst)."
  exit 1
}
grep -q "chmod 0644 /etc/hosts" "$LOG" || {
  echo "FAIL: /etc/hosts wird nicht auf 0644 gesetzt (_apt kann es sonst nicht lesen)."
  exit 1
}
grep -qF '# n8n-pin' "$LOG" || {
  echo "FAIL: Pin-Zeilen tragen keinen Cleanup-Marker (# n8n-pin)."
  exit 1
}
grep -qF "/# n8n-pin/d" "$LOG" || {
  echo "FAIL: Alte Pins werden vor dem Anhängen nicht gelöscht."
  exit 1
}
grep -q "DNS-Pins (Fallback)" "$LOG" || {
  echo "FAIL: Fallback-Pins bei IPv4-losem Host-DNS greifen nicht."
  exit 1
}
grep -q 'keyctl=1' "$LOG" || { echo "FAIL: keyctl=1 fehlt in pct create."; exit 1; }
grep -q 'download.docker.com=' "$LOG" || { echo "FAIL: Pin für download.docker.com fehlt."; exit 1; }
grep -q 'docker.n8n.io=' "$LOG" || { echo "FAIL: Pin für docker.n8n.io fehlt."; exit 1; }
grep -qE 'Ressourcen   : 2 vCPU / 2048 MB RAM / 8 GB Disk' "$LOG" || {
  echo "FAIL: n8n-Defaults fehlen."
  exit 1
}
# Inner-Installer (wird per pct push übertragen und im Mock mitgecat't):
for needle in 'systemctl disable --now localdash' 'download.docker.com/linux/debian' \
              'N8N_ENCRYPTION_KEY' 'docker compose pull' 'docker compose up -d' \
              '/healthz' 'APT::Sandbox::User' 'runuser -u _apt' 'INNER_VERSION' \
              'refresh_env_identity' 'docker volume rm n8n_n8n_data' \
              'systemctl restart docker' 'Unbekannte Option' \
              'eigene Konfiguration' 'N8N_SECURE_COOKIE' \
              'ensure_sandbox_env' 'N8N_SANDBOX_SERVICE_API_KEY' \
              'sandbox-runner-1' '--profile sandbox'; do
  grep -qF -- "$needle" "$LOG" || { echo "FAIL: Inner fehlt: $needle"; exit 1; }
done
for forbidden in 'uvicorn' 'npm run build' 'fastapi' 'venv/bin/pip' '/api/health'; do
  grep -qF "$forbidden" "$LOG" && { echo "FAIL: LocalDash-Rest: $forbidden"; exit 1; } || true
done
grep -qF 'Behalte bestehende' "$LOG" || { echo "FAIL: .env-Idempotenz fehlt."; exit 1; }
grep -qF 'Kein n8n-Stack unter' "$LOG" || { echo "FAIL: Uninstall-Guard fehlt."; exit 1; }
# Outer-Verifikation + Modi:
grep -q 'http://localhost:5678/healthz' "$LOG" || { echo "FAIL: Health-Check nicht auf /healthz."; exit 1; }
grep -q 'systemctl is-active docker' "$LOG" || { echo "FAIL: Docker-Status wird nicht geprüft."; exit 1; }
grep -q 'Inner-Script Version:' "$LOG" || { echo "FAIL: Inner-Version wird nicht ausgegeben (Stale-CDN-Guard)."; exit 1; }
grep -q -- '--uninstall' "$LOG" || { echo "FAIL: --uninstall fehlt in Summary/Modi."; exit 1; }
grep -q -- '--update' "$LOG" || { echo "FAIL: --update fehlt in Summary/Modi."; exit 1; }

# ── Assertions: Lauf 2 (Idempotenz) ────────────────────────────────
LOG2="$TMP/install2.log"
grep -q "INSTALLATION ERFOLGREICH" "$LOG2" || { echo "FAIL: Zweiter Lauf nicht erfolgreich."; exit 1; }
if grep -q "pct create" "$LOG2"; then
  echo "FAIL: Zweiter Lauf hat einen neuen CT angelegt (nicht idempotent)."
  exit 1
fi
if grep -q "pveam download" "$LOG2"; then
  echo "FAIL: Zweiter Lauf lädt das Template erneut."
  exit 1
fi

# ── Assertions: VM-Modus ─────────────────────────────────────────────
VMLOG="$TMP/vm.log"
grep -q "INSTALLATION ERFOLGREICH" "$VMLOG" || { echo "FAIL: VM-Lauf nicht erfolgreich."; exit 1; }
grep -qE 'Ressourcen   : 4 vCPU / 4096 MB RAM / 12 GB Disk' "$VMLOG" || {
  echo "FAIL: Explizite VM-Ressourcen (--cores/--memory/--disk) wurden überschrieben."
  exit 1
}
if grep -qE 'importdisk.*--format' "$VMLOG"; then
  echo "FAIL: qm importdisk mit hartem --format (bricht auf local-lvm)."
  exit 1
fi
grep -q 'order=scsi0' "$VMLOG" || { echo "FAIL: VM-Boot-Order fehlt (order=scsi0)."; exit 1; }

# ── Assertions: Sandbox-Lauf ─────────────────────────────────────────
SLOG="$TMP/sandbox.log"
grep -q "Sandbox-Dialog Service-URL: http://sandbox-api:8080" "$SLOG" || {
  echo "FAIL: Service-URL für den Sandbox-Dialog fehlt in der Ausgabe."
  exit 1
}
grep -q "Sandbox-Dialog API-Key    : mock-sandbox-api-key-1234" "$SLOG" || {
  echo "FAIL: API-Key für den Sandbox-Dialog fehlt/falsch in der Ausgabe."
  exit 1
}
grep -qE 'Ressourcen   : 2 vCPU / 4096 MB RAM / 16 GB Disk' "$SLOG" || {
  echo "FAIL: Sandbox-Ressourcen-Bump (4096 MB/16 GB) fehlt."
  exit 1
}
grep -q "pct set 900 --memory 4096" "$SLOG" || {
  echo "FAIL: RAM wurde auf dem Bestandsgast nicht per pct set angehoben."
  exit 1
}
grep -q "pct resize 900 rootfs 16G" "$SLOG" || {
  echo "FAIL: Disk wurde auf dem Bestandsgast nicht per pct resize vergrößert."
  exit 1
}

# ── Assertions: Uninstall ────────────────────────────────────────────
ULOG="$TMP/uninstall.log"
grep -q "n8n ENTFERNT" "$ULOG" || { echo "FAIL: Uninstall-Summary fehlt."; exit 1; }
# Das Log enthält den Inner-Quelltext (pct push cat) – daher auf das
# Outer-spezifische Verifikations-Header prüfen, nicht auf Banner-Text.
if grep -q "Verifiziere Installation" "$ULOG"; then
  echo "FAIL: Uninstall lief in die Erfolgs-/Health-Verifikation."
  exit 1
fi

echo "MOCK_VERIFICATION_OK"

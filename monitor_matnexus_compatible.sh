#!/usr/bin/env bash
set -uo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG_DIR="$BASE_DIR/logs"
STATUS_JSON="$BASE_DIR/status.json"
INTERVAL="${MATNEXUS_MONITOR_INTERVAL:-800}"
RECHECKS="${MATNEXUS_MONITOR_RECHECKS:-2}"
RECHECK_DELAY="${MATNEXUS_MONITOR_RECHECK_DELAY:-30}"
LOG_FILE="$LOG_DIR/compatible_monitor.log"
PID_FILE="$LOG_DIR/compatible_monitor.pid"
LOCK_FILE="$LOG_DIR/compatible_monitor.lock"
mkdir -p "$LOG_DIR"

exec 9>"$LOCK_FILE"
if ! flock -n 9; then
  echo "Another compatible MatNexus monitor is already running."
  exit 1
fi

echo $$ > "$PID_FILE"
trap 'rm -f "$PID_FILE"' EXIT INT TERM

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG_FILE"
}

local_app_ok() {
  curl --noproxy "*" -fsS -I --connect-timeout 5 --max-time 10 \
    http://127.0.0.1:8501 >/dev/null 2>&1
}

tunnel_process_ok() {
  pgrep -f "cloudflared tunnel --url http://127.0.0.1:8501" >/dev/null 2>&1
}

status_ok() {
  [ -s "$STATUS_JSON" ] || return 1
  python - "$STATUS_JSON" <<'PY' >/dev/null 2>&1
import json, re, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    url = json.load(handle).get("current_url", "")
raise SystemExit(0 if re.fullmatch(r"https://[-a-zA-Z0-9.]+[.]trycloudflare[.]com", url) else 1)
PY
}

healthy() {
  local_app_ok && tunnel_process_ok && status_ok
}

repair() {
  log "REPAIR=START"
  systemctl --user stop matnexus-runtime-cloudflared.service \
    matnexus-runtime-streamlit.service >/dev/null 2>&1 || true
  MATNEXUS_KEEP_COMPAT_MONITOR=1 \
    bash "$BASE_DIR/stop_matnexus_public.sh" >>"$LOG_FILE" 2>&1 || true
  if env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY \
    -u http_proxy -u https_proxy -u all_proxy \
    bash "$BASE_DIR/start_and_publish.sh" >>"$LOG_FILE" 2>&1; then
    sleep 15
    if healthy; then
      log "REPAIR=PASS"
      return 0
    fi
  fi
  log "REPAIR=FAIL see=$LOG_FILE"
  return 1
}

check_once() {
  if healthy; then
    log "HEALTH=PASS"
    return 0
  fi

  log "HEALTH=FAIL_INITIAL"
  local attempt
  for attempt in $(seq 1 "$RECHECKS"); do
    sleep "$RECHECK_DELAY"
    if healthy; then
      log "HEALTH=PASS_RECHECK attempt=$attempt"
      return 0
    fi
    log "HEALTH=FAIL_RECHECK attempt=$attempt"
  done
  repair
}

log "MONITOR=START interval=${INTERVAL}s rechecks=$RECHECKS"
if [ "${1:-}" = "--once" ]; then
  check_once
  exit $?
fi

while true; do
  check_once || true
  log "NEXT_CHECK=${INTERVAL}s"
  sleep "$INTERVAL"
done

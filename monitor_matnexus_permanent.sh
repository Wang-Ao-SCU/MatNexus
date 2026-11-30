#!/usr/bin/env bash
set -uo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
LOG_DIR="$BASE_DIR/logs"
PUBLIC_URL="${MATNEXUS_PUBLIC_URL:-https://matnexus.wangaoscu.workers.dev}"
INTERVAL="${MATNEXUS_MONITOR_INTERVAL:-800}"
RECHECKS="${MATNEXUS_MONITOR_RECHECKS:-2}"
RECHECK_DELAY="${MATNEXUS_MONITOR_RECHECK_DELAY:-30}"
PID_FILE="$LOG_DIR/permanent_monitor.pid"
LOG_FILE="$LOG_DIR/permanent_monitor.log"
mkdir -p "$LOG_DIR"

echo $$ > "$PID_FILE"
trap 'rm -f "$PID_FILE"' EXIT INT TERM

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$LOG_FILE"
}

healthy() {
  curl -fsSL \
    --connect-timeout 15 --max-time 60 \
    "$PUBLIC_URL" -o /dev/null
}

repair() {
  log "REPAIR=START"
  MATNEXUS_KEEP_MONITORS=1 bash "$BASE_DIR/stop_matnexus_public.sh" >> "$LOG_FILE" 2>&1 || true
  if MATNEXUS_ENABLE_WATCHDOG=0 bash "$BASE_DIR/start_and_publish.sh" >> "$LOG_FILE" 2>&1; then
    sleep 15
    if healthy; then
      log "REPAIR=PASS url=$PUBLIC_URL"
      return 0
    fi
  fi
  log "REPAIR=FAIL see=$LOG_FILE"
  return 1
}

check_once() {
  if healthy; then
    log "HEALTH=PASS url=$PUBLIC_URL"
    return 0
  fi

  log "HEALTH=FAIL url=$PUBLIC_URL"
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

log "MONITOR=START url=$PUBLIC_URL interval=${INTERVAL}s"
if [ "${1:-}" = "--once" ]; then
  check_once
  exit $?
fi

while true; do
  check_once || true
  log "NEXT_CHECK=${INTERVAL}s"
  sleep "$INTERVAL"
done

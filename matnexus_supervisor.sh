#!/usr/bin/env bash
set -uo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
CHAPTER_DIR="${MATNEXUS_CHAPTER_DIR:-/media/wang/58AFBE741F4D5555/第四章}"
CLOUDFLARED="${CLOUDFLARED:-$CHAPTER_DIR/.local_tools/cloudflared}"
STREAMLIT="${STREAMLIT:-/home/wang/anaconda3/bin/streamlit}"
INTERVAL="${MATNEXUS_SUPERVISOR_INTERVAL:-60}"
LOG_DIR="$BASE_DIR/logs"
SITE_DIR="$BASE_DIR/site"
SUPERVISOR_LOG="$LOG_DIR/supervisor.log"
TUNNEL_LOG="$LOG_DIR/supervisor_cloudflared.log"
STREAMLIT_LOG="$LOG_DIR/supervisor_streamlit.log"
APP_PID=""
TUNNEL_PID=""
CURRENT_URL=""
mkdir -p "$LOG_DIR" "$SITE_DIR"

log() {
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$SUPERVISOR_LOG"
}

alive() {
  [ -n "${1:-}" ] && kill -0 "$1" >/dev/null 2>&1
}

local_ok() {
  curl --noproxy "*" -fsS -I --connect-timeout 5 --max-time 10 \
    http://127.0.0.1:8501 >/dev/null 2>&1
}

cleanup() {
  log "SUPERVISOR=STOP"
  alive "$TUNNEL_PID" && kill "$TUNNEL_PID" >/dev/null 2>&1 || true
  alive "$APP_PID" && kill "$APP_PID" >/dev/null 2>&1 || true
  wait "$TUNNEL_PID" "$APP_PID" 2>/dev/null || true
}
trap 'exit 0' INT TERM
trap cleanup EXIT

start_app() {
  alive "$APP_PID" && kill "$APP_PID" >/dev/null 2>&1 || true
  log "STREAMLIT=START"
  (
    cd "$CHAPTER_DIR" || exit 1
    export PYTHONPATH=".:conditional_formula_diffusion:unsupervised_autocg_formula:auto_pu_mlp"
    exec "$STREAMLIT" run conditional_formula_diffusion/ui_hotpot_app.py \
      --server.address 0.0.0.0 --server.port 8501 --server.headless true \
      --browser.gatherUsageStats false
  ) >>"$STREAMLIT_LOG" 2>&1 &
  APP_PID=$!

  for _ in $(seq 1 60); do
    local_ok && { log "STREAMLIT=READY pid=$APP_PID"; return 0; }
    alive "$APP_PID" || break
    sleep 1
  done
  log "STREAMLIT=FAILED pid=$APP_PID"
  return 1
}

publish_url() {
  local url="$1"
  if env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY \
    -u http_proxy -u https_proxy -u all_proxy \
    /home/wang/anaconda3/bin/python "$BASE_DIR/scripts/update_distribution_page.py" \
      --url "$url" --site-dir "$SITE_DIR" --publish-repo "$BASE_DIR" \
      --publish-subdir . --push >>"$SUPERVISOR_LOG" 2>&1; then
    log "PUBLISH=PASS url=$url"
    return 0
  fi
  log "PUBLISH=FAIL url=$url"
  return 1
}

start_tunnel() {
  alive "$TUNNEL_PID" && kill "$TUNNEL_PID" >/dev/null 2>&1 || true
  : > "$TUNNEL_LOG"
  CURRENT_URL=""
  log "TUNNEL=START"
  env -u HTTP_PROXY -u HTTPS_PROXY -u ALL_PROXY \
    -u http_proxy -u https_proxy -u all_proxy \
    "$CLOUDFLARED" tunnel --url http://127.0.0.1:8501 \
      --protocol http2 --no-autoupdate >"$TUNNEL_LOG" 2>&1 &
  TUNNEL_PID=$!

  for _ in $(seq 1 60); do
    CURRENT_URL="$(grep -Eo 'https://[-a-zA-Z0-9.]+[.]trycloudflare[.]com' \
      "$TUNNEL_LOG" | tail -n 1 || true)"
    if [ -n "$CURRENT_URL" ] && grep -q "Registered tunnel connection" "$TUNNEL_LOG"; then
      log "TUNNEL=READY pid=$TUNNEL_PID url=$CURRENT_URL"
      publish_url "$CURRENT_URL" || true
      return 0
    fi
    alive "$TUNNEL_PID" || break
    sleep 1
  done
  log "TUNNEL=FAILED pid=$TUNNEL_PID"
  return 1
}

status_matches() {
  /home/wang/anaconda3/bin/python - "$BASE_DIR/status.json" "$CURRENT_URL" <<'PY' >/dev/null 2>&1
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    published = json.load(handle).get("current_url", "")
raise SystemExit(0 if published == sys.argv[2] else 1)
PY
}

log "SUPERVISOR=START interval=${INTERVAL}s"
local_ok || start_app || true
start_tunnel || true

while true; do
  if ! local_ok; then
    log "HEALTH=FAIL component=streamlit"
    start_app || true
  fi

  if ! alive "$TUNNEL_PID"; then
    log "HEALTH=FAIL component=tunnel"
    start_tunnel || true
  elif [ -n "$CURRENT_URL" ] && ! status_matches; then
    log "HEALTH=FAIL component=publication"
    publish_url "$CURRENT_URL" || true
  else
    log "HEALTH=PASS url=${CURRENT_URL:-unknown}"
  fi
  sleep "$INTERVAL"
done

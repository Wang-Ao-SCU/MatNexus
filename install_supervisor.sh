#!/usr/bin/env bash
set -euo pipefail
BASE_DIR="$(cd "$(dirname "$0")" && pwd)"

chmod +x "$BASE_DIR/matnexus_supervisor.sh"
systemctl --user stop matnexus-live-cloudflared.service \
  matnexus-live-streamlit.service matnexus-runtime-cloudflared.service \
  matnexus-runtime-streamlit.service matnexus-monitor-cloudflared.service \
  >/dev/null 2>&1 || true
bash "$BASE_DIR/stop_matnexus_public.sh" || true
systemctl --user link "$BASE_DIR/systemd/matnexus-supervisor.service" >/dev/null 2>&1 || true
systemctl --user daemon-reload
systemctl --user enable --now matnexus-supervisor.service
echo "MatNexus supervisor installed and started."
echo "Status: systemctl --user status matnexus-supervisor.service"
echo "Log: tail -f '$BASE_DIR/logs/supervisor.log'"

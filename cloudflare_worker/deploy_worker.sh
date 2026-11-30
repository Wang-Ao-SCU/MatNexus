#!/usr/bin/env bash
set -euo pipefail

BASE_DIR="$(cd "$(dirname "$0")" && pwd)"
ACCOUNT_ID="${CLOUDFLARE_ACCOUNT_ID:-d1d6577f9e1a2a5a54f82f3a16807a30}"
SCRIPT_NAME="${MATNEXUS_WORKER_NAME:-matnexus}"
API_TOKEN="${CLOUDFLARE_API_TOKEN:?Set CLOUDFLARE_API_TOKEN before deployment}"

curl --fail --silent --show-error \
  -X PUT "https://api.cloudflare.com/client/v4/accounts/${ACCOUNT_ID}/workers/scripts/${SCRIPT_NAME}" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -F 'metadata={"main_module":"worker.js","compatibility_date":"2026-11-30","compatibility_flags":["global_fetch_strictly_public"]};type=application/json' \
  -F "worker.js=@${BASE_DIR}/worker.js;type=application/javascript+module"

curl --fail --silent --show-error \
  -X POST "https://api.cloudflare.com/client/v4/accounts/${ACCOUNT_ID}/workers/scripts/${SCRIPT_NAME}/subdomain" \
  -H "Authorization: Bearer ${API_TOKEN}" \
  -H "Content-Type: application/json" \
  --data '{"enabled":true,"previews_enabled":false}'

printf '\nPermanent MatNexus URL: https://%s.wangaoscu.workers.dev\n' "$SCRIPT_NAME"

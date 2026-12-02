#!/usr/bin/env bash
# Puts a backup made by server/backup.sh back. Everything in the database is
# replaced with the backup's contents: invoices, approvals and n8n's workflows
# and credentials. Invoices received after the backup was made are lost.
#
#   sudo ./server/restore.sh backups/automation-20261202-030000.dump
#
# .env must hold the same N8N_ENCRYPTION_KEY as when the backup was made, or
# n8n can't read the saved credentials (Google, Telegram ...).

set -euo pipefail
cd "$(dirname "$0")/.."

file=${1:-}
if [[ -z "$file" || ! -f "$file" ]]; then
  echo "Usage: $0 <backup file>" >&2
  echo "Backups:" >&2
  ls -1t backups/automation-*.dump 2>/dev/null | head -n 10 >&2 || true
  exit 1
fi

echo "This replaces ALL current data with: $file"
if [[ "${RESTORE_YES:-}" != "yes" ]]; then
  read -r -p "Type 'restore' to continue: " answer
  [[ "$answer" == "restore" ]] || { echo "Cancelled."; exit 1; }
fi

echo "Stopping n8n..."
docker compose stop n8n

echo "Restoring the database..."
docker compose exec -T postgres sh -c '
  psql -q -U "$POSTGRES_USER" -d postgres -v ON_ERROR_STOP=1 \
    -c "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '"'"'$POSTGRES_DB'"'"' AND pid <> pg_backend_pid();" \
    -c "DROP DATABASE IF EXISTS \"$POSTGRES_DB\";" \
    -c "CREATE DATABASE \"$POSTGRES_DB\" OWNER \"$POSTGRES_USER\";" >/dev/null
  pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner --exit-on-error
' < "$file"

echo "Starting n8n..."
docker compose start n8n
echo "Restored. Invoices received after the backup was made are not in it; send"
echo "those again."

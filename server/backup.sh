#!/usr/bin/env bash
# Backs up the database: invoices, approvals, suppliers, errors, chat history and
# n8n itself (workflows, saved credentials, executions). setup.sh runs it every
# night from /etc/cron.d/invoice-automation; run it by hand any time:
#
#   sudo ./server/backup.sh
#
# Backups go to backups/ (BACKUP_DIR in .env) and are kept for BACKUP_KEEP_DAYS
# days (14). They are only useful together with N8N_ENCRYPTION_KEY from .env:
# keep a copy of .env somewhere safe, apart from the backups (DEPLOY.md).

set -euo pipefail
cd "$(dirname "$0")/.."

env_get() {  # env_get KEY [default]: a value from .env without running it as shell code
  local value
  value=$(grep -E "^[[:space:]]*$1=" .env 2>/dev/null | tail -n 1 | cut -d= -f2- | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  printf '%s' "${value:-${2:-}}"
}

dir=$(env_get BACKUP_DIR backups)
keep=$(env_get BACKUP_KEEP_DAYS 14)
mkdir -p "$dir"
chmod 700 "$dir"

file="$dir/automation-$(date +%Y%m%d-%H%M%S).dump"
# Custom format (-Fc): compressed, restored with server/restore.sh.
docker compose exec -T postgres sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc' > "$file.part"
mv "$file.part" "$file"
chmod 600 "$file"
echo "$(date '+%F %T') backup written: $file ($(du -h "$file" | cut -f1))"

find "$dir" -name 'automation-*.dump' -type f -mtime "+$keep" -print -delete \
  | sed 's/^/removed old backup: /'

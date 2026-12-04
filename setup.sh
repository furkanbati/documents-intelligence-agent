#!/usr/bin/env bash
# Setup for Linux: a server with a domain (HTTPS), or a Linux PC (localhost).
# Does what setup.ps1 does on Windows, and on a server also: installs Docker,
# puts Caddy (HTTPS) in front of n8n, creates the n8n admin account, opens the
# firewall for SSH and web only, and schedules a nightly backup. The extractor
# and RAG come as ready-built images, so only this repository is needed. Safe to
# run again; that is also how updates are installed (git pull, then ./setup.sh).
# Step by step: DEPLOY.md.
#
#   sudo ./setup.sh                                   asks for the domain
#   sudo DOMAIN=invoices.example.com ./setup.sh       without asking
#   ./setup.sh --local                                no domain: http://localhost:5678
#
# Optional environment variables: DOMAIN, ADMIN_EMAIL, SKIP_FIREWALL=1,
# SKIP_BACKUP_SCHEDULE=1.

set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"
here=$(pwd)

say()  { printf '\n==> %s\n' "$*"; }
warn() { printf 'WARNING: %s\n' "$*" >&2; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

local_mode=false
for arg in "$@"; do
  case $arg in
    --local) local_mode=true ;;
    -h|--help) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) die "Unknown option: $arg (see --help)" ;;
  esac
done

is_root() { [[ $(id -u) -eq 0 ]]; }
interactive() { [[ -t 0 ]]; }

# --- .env helpers: values are read as text, never run as shell code ----------

env_get() {  # env_get KEY [default]
  local value
  value=$(grep -E "^[[:space:]]*$1=" .env 2>/dev/null | tail -n 1 | cut -d= -f2- \
    | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  printf '%s' "${value:-${2:-}}"
}

env_replace() {  # env_replace PATTERN LINE: replaces the first line matching PATTERN
  local tmp
  tmp=$(mktemp)
  PATTERN="$1" LINE="$2" awk 'BEGIN { p = ENVIRON["PATTERN"]; l = ENVIRON["LINE"] }
    !done && $0 ~ p { print l; done = 1; next } { print }' .env > "$tmp"
  cat "$tmp" > .env
  rm -f "$tmp"
}

env_set() {  # env_set KEY VALUE: sets the line, uncomments it, or appends it
  local key=$1 value=$2
  if grep -qE "^[[:space:]]*$key=" .env; then
    env_replace "^[[:space:]]*$key=" "$key=$value"
  elif grep -qE "^[[:space:]]*#[[:space:]]*$key=" .env; then
    env_replace "^[[:space:]]*#[[:space:]]*$key=" "$key=$value"
  else
    printf '%s=%s\n' "$key" "$value" >> .env
  fi
}

new_secret() { head -c 24 /dev/urandom | base64 | tr -d '+/=\n'; }

json_str() {  # a JSON string literal
  local s=${1//\\/\\\\}
  s=${s//\"/\\\"}
  printf '"%s"' "$s"
}

# --- 1. Docker ---------------------------------------------------------------

if ! command -v docker >/dev/null 2>&1; then
  is_root || die "Docker is not installed. Run with sudo to install it, or install Docker first."
  say "Installing Docker (get.docker.com)..."
  curl -fsSL https://get.docker.com | sh
fi
docker compose version >/dev/null 2>&1 || die "The Docker Compose plugin is missing (docker compose)."
docker info >/dev/null 2>&1 || die "Can't reach Docker. Run with sudo, or add this user to the docker group."

# --- 2. .env -----------------------------------------------------------------

if [[ ! -f .env ]]; then
  say "Creating .env (with random secrets)..."
  tr -d '\r' < .env.example > .env
fi
chmod 600 .env

# Empty or missing secrets are generated; values that are set are left alone.
for key in POSTGRES_PASSWORD N8N_ENCRYPTION_KEY INVOICE_API_KEY ASSISTANT_PASSWORD; do
  [[ -n $(env_get "$key") ]] || env_set "$key" "$(new_secret)"
done

domain=${DOMAIN:-$(env_get DOMAIN)}
if ! $local_mode && [[ -z $domain ]] && interactive; then
  echo
  echo "Server address. Point the domain's DNS A record at this server first (DEPLOY.md)."
  read -r -p "Domain (e.g. invoices.example.com), or Enter for a local install: " domain
fi
$local_mode && domain=""
domain=${domain#http://}
domain=${domain#https://}
domain=${domain%%/*}

if [[ -n $domain ]]; then
  server=true
  env_set DOMAIN "$domain"
  env_set PUBLIC_URL "https://$domain"
  env_set COMPOSE_FILE "docker-compose.yml:docker-compose.server.yml"
else
  server=false
  # A local install leaves out the server file, even if .env was a server's.
  if [[ $(env_get COMPOSE_FILE) == *docker-compose.server.yml* ]]; then env_set COMPOSE_FILE "docker-compose.yml"; fi
  if [[ $(env_get PUBLIC_URL) == https://* ]]; then env_set PUBLIC_URL "http://localhost:$(env_get N8N_PORT 5678)"; fi
fi

# The n8n admin account. On a server it is created here, so nobody who finds the
# address first can claim it. The password is kept in .env (N8N_OWNER_PASSWORD).
if $server; then
  admin=${ADMIN_EMAIL:-$(env_get N8N_OWNER_EMAIL)}
  while [[ -z $admin ]]; do
    interactive || die "Set ADMIN_EMAIL (the n8n admin login), e.g. sudo ADMIN_EMAIL=you@example.com ./setup.sh"
    read -r -p "Email for the n8n admin login: " admin
  done
  env_set N8N_OWNER_EMAIL "$admin"
  [[ -n $(env_get N8N_OWNER_PASSWORD) ]] || env_set N8N_OWNER_PASSWORD "$(new_secret)"
  # n8n takes a bcrypt hash; single quotes keep Compose from reading its $ signs.
  hash=$(docker run --rm --entrypoint node -e PW="$(env_get N8N_OWNER_PASSWORD)" \
    "n8nio/n8n:$(env_get N8N_VERSION 2.48.7)" \
    -e "process.stdout.write(require('/usr/local/lib/node_modules/n8n/node_modules/bcryptjs').hashSync(process.env.PW, 10))") \
    || die "Could not prepare the admin password"
  env_set N8N_OWNER_PASSWORD_HASH "'$hash'"
fi

# Telegram (optional): the bot token, then the chat that gets approval requests.
if interactive && [[ -z $(env_get TELEGRAM_BOT_TOKEN) ]]; then
  echo
  echo "Telegram approvals (optional; DEPLOY.md, \"Telegram\"). Press Enter to skip."
  read -r -s -p "Bot token from @BotFather: " token; echo
  if [[ -n $token ]]; then
    env_set TELEGRAM_BOT_TOKEN "$token"
  fi
fi
token=$(env_get TELEGRAM_BOT_TOKEN)
if interactive && [[ -n $token && -z $(env_get TELEGRAM_CHAT_ID) ]]; then
  read -r -p "Send /start to the bot from the approver's Telegram, then press Enter... " _
  chat=$(curl -fsS "https://api.telegram.org/bot$token/getUpdates" 2>/dev/null \
    | grep -oE '"chat":\{"id":-?[0-9]+' | tail -n 1 | grep -oE -- '-?[0-9]+$' || true)
  if [[ -n $chat ]]; then
    echo "Found chat $chat."
  else
    read -r -p "No message found. Chat ID (Enter to skip): " chat
  fi
  if [[ -n $chat ]]; then env_set TELEGRAM_CHAT_ID "$chat"; fi
fi

# --- 3. Server checks: DNS and firewall --------------------------------------

if $server; then
  ip=$(curl -fsS -4 -m 10 https://api.ipify.org 2>/dev/null || true)
  resolved=$(getent ahostsv4 "$domain" 2>/dev/null | awk 'NR == 1 { print $1 }' || true)
  if [[ -n $ip && $resolved != "$ip" ]]; then
    warn "$domain points to ${resolved:-nothing} but this server is $ip. HTTPS needs the"
    warn "domain's A record to point here; Caddy keeps retrying once it does (DEPLOY.md)."
  fi

  if [[ -z ${SKIP_FIREWALL:-} ]] && is_root && command -v ufw >/dev/null 2>&1; then
    say "Firewall: allowing SSH, HTTP and HTTPS only..."
    ssh_ports=$(sshd -T 2>/dev/null | awk '$1 == "port" { print $2 }' || true)
    [[ -n $ssh_ports ]] || ssh_ports=$(awk '{ print $4 }' <<< "${SSH_CONNECTION:-}")
    for port in ${ssh_ports:-22}; do ufw allow "$port/tcp" >/dev/null; done
    ufw allow 80/tcp >/dev/null
    ufw allow 443/tcp >/dev/null
    ufw allow 443/udp >/dev/null
    ufw --force enable >/dev/null
  elif [[ -z ${SKIP_FIREWALL:-} ]]; then
    warn "Firewall not changed (needs sudo and ufw). Only ports 22, 80 and 443 should be open."
  fi
fi

# --- 4. Services -------------------------------------------------------------

say "Downloading the extractor and RAG images (the first run takes a while)..."
# Pulled explicitly so a moving tag (EXTRACTOR_VERSION=main) is refreshed too; the
# other images are pulled by "up" when missing. With docker-compose.dev.yml the
# two are built from source instead (--ignore-buildable skips them here).
docker compose pull --ignore-buildable extractor rag

say "Starting the services..."
docker compose up -d --build

port=$(env_get N8N_PORT 5678)
say "Waiting for n8n..."
n8n_ready() { docker compose exec -T n8n wget -qO- http://localhost:5678/healthz >/dev/null 2>&1; }
for _ in $(seq 1 60); do
  n8n_ready && break
  sleep 2
done
n8n_ready || die "n8n did not start within 2 minutes: docker compose logs n8n"

# --- 5. Credentials and workflows (as in setup.ps1) --------------------------

say "Importing credentials and workflows..."
# Written unencrypted for the import only; n8n encrypts them, then the file is removed.
mkdir -p credentials
creds=credentials/credentials.json
{
  printf '[\n'
  printf '{"id":"pgInvoices000001","name":"Postgres (invoices)","type":"postgres","data":{"host":"postgres","port":5432,"database":%s,"user":%s,"password":%s,"ssl":"disable"}},\n' \
    "$(json_str "$(env_get POSTGRES_DB automation)")" "$(json_str "$(env_get POSTGRES_USER automation)")" \
    "$(json_str "$(env_get POSTGRES_PASSWORD)")"
  printf '{"id":"ollamaLocal00001","name":"Ollama (local)","type":"ollamaApi","data":{"baseUrl":"http://ollama:11434"}},\n'
  printf '{"id":"invoiceApiKey001","name":"Invoice API key","type":"httpHeaderAuth","data":{"name":"X-API-Key","value":%s}},\n' \
    "$(json_str "$(env_get INVOICE_API_KEY)")"
  printf '{"id":"assistantLogin01","name":"Assistant login","type":"httpBasicAuth","data":{"user":%s,"password":%s}}' \
    "$(json_str "$(env_get ASSISTANT_USER accounting)")" "$(json_str "$(env_get ASSISTANT_PASSWORD)")"
  if [[ -n $token ]]; then
    printf ',\n{"id":"telegramBot00001","name":"Telegram bot","type":"telegramApi","data":{"accessToken":%s}}' \
      "$(json_str "$token")"
  fi
  printf '\n]\n'
} > "$creds"
chmod 644 "$creds"  # read by the n8n container's user
trap 'rm -f "$here/$creds"' EXIT
docker compose exec -T n8n n8n import:credentials --input=/import/credentials/credentials.json \
  || die "Could not import the credentials"
rm -f "$creds"

# The workflows are filled in for this installation (scripts/render-workflows.js).
docker compose exec -T n8n sh -c 'n8n export:credentials --all --output=/tmp/credentials.json >/dev/null 2>&1'
render=$(docker compose exec -T \
  -e "TELEGRAM_CHAT_ID=$(env_get TELEGRAM_CHAT_ID)" -e "GOOGLE_SHEET_URL=$(env_get GOOGLE_SHEET_URL)" \
  -e "PUBLIC_URL=$(env_get PUBLIC_URL)" -e "LANGUAGE=$(env_get LANGUAGE)" \
  -e "DOCUMENTS_LANGUAGE=$(env_get DOCUMENTS_LANGUAGE)" n8n \
  sh -c 'rm -rf /tmp/workflows && node /import/scripts/render-workflows.js /import/workflows /tmp/workflows /tmp/credentials.json /import/i18n/messages.json; status=$?; rm -f /tmp/credentials.json; exit $status') \
  || die "Could not prepare the workflows (check LANGUAGE and DOCUMENTS_LANGUAGE in .env)"
grep -v '^READY=' <<< "$render" | sed 's/^/  /' || true
optional=$(grep '^READY=' <<< "$render" | cut -d= -f2 | tr ',' ' ')

docker compose exec -T n8n n8n import:workflow --separate --input=/tmp/workflows \
  || die "Could not import the workflows"
for id in ErrorReport00099 InvoiceProcess01 InvoiceAssist003 $optional; do
  docker compose exec -T n8n n8n publish:workflow --id="$id" >/dev/null || die "Could not publish $id"
done

# --- 6. Local models (as in setup.ps1) ---------------------------------------

# A server's vCPUs are all alike, so every one is used; set OLLAMA_NUM_THREAD to
# change it (README, "Speed").
threads=$(env_get OLLAMA_NUM_THREAD "$(nproc)")
say "Preparing the assistant model (qwen3.5-assistant, $threads threads; ~3 GB the first time)..."
docker compose exec -T ollama sh -c "ollama show qwen3.5:4b >/dev/null 2>&1 || ollama pull qwen3.5:4b; ollama show nomic-embed-text >/dev/null 2>&1 || ollama pull nomic-embed-text; printf 'FROM qwen3.5:4b\nPARAMETER num_thread $threads\n' > /tmp/Modelfile && ollama create qwen3.5-assistant -f /tmp/Modelfile" >/dev/null 2>&1 \
  || die "Could not create the assistant model: docker compose logs ollama"

say "Preparing the vision model (qwen3-vl:2b-instruct; ~2 GB the first time)..."
docker compose exec -T ollama sh -c "ollama show qwen3-vl:2b-instruct >/dev/null 2>&1 || ollama pull qwen3-vl:2b-instruct; printf 'FROM qwen3-vl:2b-instruct\nPARAMETER num_thread $threads\n' > /tmp/Modelfile && ollama create qwen3-vl:2b-instruct -f /tmp/Modelfile" >/dev/null 2>&1 \
  || warn "Could not prepare the vision model; the extractor falls back to OCR and rules."

# --- 7. Sample documents into RAG (as in setup.ps1) --------------------------

network=$(docker inspect -f '{{range $name, $_ := .NetworkSettings.Networks}}{{$name}}{{end}}' \
  "$(docker compose ps -q rag)")
indexed=$(docker compose exec -T n8n wget -qO- http://rag:8000/documents 2>/dev/null || true)
table_structure=$(env_get RAG_TABLE_STRUCTURE false)

# .rag-documents remembers what was loaded (a fingerprint of each file and of
# RAG_TABLE_STRUCTURE), so a document is loaded again when it changes, and
# removed from RAG when its file is deleted. Unchanged ones are skipped.
declare -A loaded=()
if [[ -f .rag-documents ]]; then
  while read -r fingerprint name; do
    [[ -n $name ]] && loaded[$name]=$fingerprint
  done < .rag-documents
fi

urlencode() {  # a URL path segment
  local LC_ALL=C s=$1 out='' c i
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case $c in
      [a-zA-Z0-9.~_-]) out+=$c ;;
      *) out+=$(printf '%%%02X' "'$c") ;;
    esac
  done
  printf '%s' "$out"
}

for name in "${!loaded[@]}"; do
  [[ -f samples/documents/$name ]] && continue
  echo "Removing from RAG: $name (its file is gone)"
  docker run --rm --network "$network" curlimages/curl:8.11.1 \
    -s -m 60 -X DELETE "http://rag:8000/documents/$(urlencode "$name")" >/dev/null || true
  unset "loaded[$name]"
done

for file in samples/documents/*; do
  [[ -f $file ]] || continue
  name=$(basename "$file")
  fingerprint="$(sha256sum "$file" | cut -d' ' -f1)-table=$table_structure"
  [[ $indexed == *"\"$name\""* && ${loaded[$name]:-} == "$fingerprint" ]] && continue
  echo "Loading into RAG: $name (the first time can take a few minutes)"
  if docker run --rm --network "$network" -v "$here/samples/documents:/b:ro" curlimages/curl:8.11.1 \
       -s -m 600 --fail-with-body -F "file=@/b/$name" http://rag:8000/upload >/dev/null; then
    loaded[$name]=$fingerprint
  else
    warn "Could not load $name: docker compose logs rag"
  fi
done

for name in "${!loaded[@]}"; do
  printf '%s %s\n' "${loaded[$name]}" "$name"
done | sort -k2 > .rag-documents

# --- 8. Nightly backup -------------------------------------------------------

if $server && [[ -z ${SKIP_BACKUP_SCHEDULE:-} ]]; then
  if is_root && [[ -d /etc/cron.d ]]; then
    cat > /etc/cron.d/invoice-automation <<EOF
# Nightly database backup of $here (server/backup.sh). Server time.
0 3 * * * root bash $here/server/backup.sh >> /var/log/invoice-automation-backup.log 2>&1
EOF
    chmod 644 /etc/cron.d/invoice-automation
    echo "Nightly backup scheduled at 03:00 server time ($(date +%Z)): $here/backups"
  else
    warn "Nightly backup not scheduled (needs sudo and cron); run server/backup.sh yourself."
  fi
fi

# Published workflows are picked up within a few seconds; until then webhooks return 404.
sleep 10

# --- Done --------------------------------------------------------------------

url=$($server && echo "https://$domain" || echo "http://localhost:$port")
echo
echo "Ready."
echo "  n8n:        $url"
if $server; then
  echo "              login: $(env_get N8N_OWNER_EMAIL), password: N8N_OWNER_PASSWORD in .env"
else
  echo "              create the admin account on the first visit"
fi
echo "  Assistant:  $url/webhook/invoice-assistant/chat"
echo "              user: $(env_get ASSISTANT_USER accounting), password: ASSISTANT_PASSWORD in .env"
echo "  Invoices:   curl -H \"X-API-Key: <INVOICE_API_KEY in .env>\" -F file=@invoice.pdf $url/webhook/invoice"
echo
echo "Next: connect Gmail and Google Sheets in n8n, then run this again (DEPLOY.md)."

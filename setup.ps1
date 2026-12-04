# Setup: starts the services, imports the credentials and workflows into n8n,
# publishes the workflows, prepares the models and loads the sample documents.
# Safe to run again: it overwrites records with the same ids.
#
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1

$ErrorActionPreference = 'Stop'
Set-Location $PSScriptRoot

function New-Secret {
    $bytes = New-Object byte[] 24
    [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return ([Convert]::ToBase64String($bytes) -replace '[+/=]', '')
}

# PowerShell 5.1's utf8 adds a BOM; n8n and docker compose expect none.
function Write-Utf8($path, $text) {
    [System.IO.File]::WriteAllText((Join-Path $PSScriptRoot $path), $text, (New-Object System.Text.UTF8Encoding $false))
}

if (-not (Test-Path .env)) {
    Write-Host 'Creating .env (with random secrets)...'
    Write-Utf8 .env (((Get-Content .env.example -Encoding utf8) -join "`n") + "`n")
}

# Empty or missing secrets are generated; values that are set are left alone.
# This also completes an older .env when new settings are added.
# -cmatch (case-sensitive) on purpose: on Turkish Windows, -match pairs I with
# the dotless i and fails to find names like INVOICE_API_KEY.
$lines = [System.Collections.Generic.List[string]](Get-Content .env -Encoding utf8)
$changed = $false
foreach ($key in 'POSTGRES_PASSWORD', 'N8N_ENCRYPTION_KEY', 'INVOICE_API_KEY', 'ASSISTANT_PASSWORD') {
    $index = $lines.FindIndex([Predicate[string]] { param($l) $l -cmatch "^\s*$key=" })
    if ($index -ge 0 -and $lines[$index] -cmatch "^\s*$key=\s*\S") { continue }
    $entry = "$key=$(New-Secret)"
    if ($index -ge 0) { $lines[$index] = $entry } else { $lines.Add($entry) }
    $changed = $true
}
if ($changed) { Write-Utf8 .env (($lines -join "`n") + "`n") }

$envValues = @{}
foreach ($line in $lines) {
    if ($line -cmatch '^\s*([A-Z0-9_]+)=(.*)$') { $envValues[$Matches[1]] = $Matches[2].Trim() }
}
$chatUser = if ($envValues.ASSISTANT_USER) { $envValues.ASSISTANT_USER } else { 'accounting' }
$pgUser = if ($envValues.POSTGRES_USER) { $envValues.POSTGRES_USER } else { 'automation' }
$pgDb = if ($envValues.POSTGRES_DB) { $envValues.POSTGRES_DB } else { 'automation' }
$port = if ($envValues.N8N_PORT) { $envValues.N8N_PORT } else { '5678' }

Write-Host 'Downloading the extractor and RAG images (the first run takes a while)...'
# Pulled explicitly so a moving tag (EXTRACTOR_VERSION=main) is refreshed too; the
# other images are pulled by "up" when missing. With docker-compose.dev.yml the
# two are built from source instead (--ignore-buildable skips them here).
docker compose pull --ignore-buildable extractor rag
if ($LASTEXITCODE -ne 0) { throw 'docker compose pull failed' }

Write-Host 'Starting the services...'
docker compose up -d --build
if ($LASTEXITCODE -ne 0) { throw 'docker compose up failed' }

Write-Host 'Waiting for n8n...'
$ready = $false
for ($i = 0; $i -lt 60; $i++) {
    try {
        $r = Invoke-WebRequest "http://localhost:$port/healthz" -UseBasicParsing -TimeoutSec 3
        if ($r.StatusCode -eq 200) { $ready = $true; break }
    } catch { }
    Start-Sleep -Seconds 2
}
if (-not $ready) { throw 'n8n did not start within 2 minutes: docker compose logs n8n' }

# Credentials are written unencrypted; n8n encrypts them on import. The file is gitignored.
New-Item -ItemType Directory -Force credentials | Out-Null
$credential = @(@{
    id   = 'pgInvoices000001'
    name = 'Postgres (invoices)'
    type = 'postgres'
    data = @{
        host = 'postgres'; port = 5432; database = $pgDb; user = $pgUser
        password = $envValues.POSTGRES_PASSWORD; ssl = 'disable'
    }
}, @{
    id   = 'ollamaLocal00001'
    name = 'Ollama (local)'
    type = 'ollamaApi'
    data = @{ baseUrl = 'http://ollama:11434' }
}, @{
    # Every system that sends invoices to the webhook sends this header.
    id   = 'invoiceApiKey001'
    name = 'Invoice API key'
    type = 'httpHeaderAuth'
    data = @{ name = 'X-API-Key'; value = $envValues.INVOICE_API_KEY }
}, @{
    id   = 'assistantLogin01'
    name = 'Assistant login'
    type = 'httpBasicAuth'
    data = @{ user = $chatUser; password = $envValues.ASSISTANT_PASSWORD }
})
# The Telegram bot comes from .env (README, "Connecting Telegram, Gmail and
# Google Sheets"); without it, notifications stay off.
if ($envValues.TELEGRAM_BOT_TOKEN) {
    $credential += @{
        id   = 'telegramBot00001'
        name = 'Telegram bot'
        type = 'telegramApi'
        data = @{ accessToken = $envValues.TELEGRAM_BOT_TOKEN }
    }
}
Write-Utf8 credentials/credentials.json (ConvertTo-Json -InputObject $credential -Depth 5)

Write-Host 'Importing credentials and workflows...'
docker compose exec -T n8n n8n import:credentials --input=/import/credentials/credentials.json
if ($LASTEXITCODE -ne 0) { throw 'Could not import the credentials' }

# The workflows are filled in for this installation: Telegram chat, sheet URL,
# and the Google accounts connected in the n8n editor (scripts/render-workflows.js).
docker compose exec -T n8n sh -c 'n8n export:credentials --all --output=/tmp/credentials.json >/dev/null 2>&1'
# LANGUAGE sets the language of everything people read (i18n/messages.json).
$render = docker compose exec -T -e "TELEGRAM_CHAT_ID=$($envValues.TELEGRAM_CHAT_ID)" `
    -e "PUBLIC_URL=$($envValues.PUBLIC_URL)" `
    -e "GOOGLE_SHEET_URL=$($envValues.GOOGLE_SHEET_URL)" `
    -e "LANGUAGE=$($envValues.LANGUAGE)" -e "DOCUMENTS_LANGUAGE=$($envValues.DOCUMENTS_LANGUAGE)" n8n `
    sh -c 'rm -rf /tmp/workflows && node /import/scripts/render-workflows.js /import/workflows /tmp/workflows /tmp/credentials.json /import/i18n/messages.json; status=$?; rm -f /tmp/credentials.json; exit $status'
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the workflows (check LANGUAGE and DOCUMENTS_LANGUAGE in .env)' }
$render | Where-Object { $_ -notlike 'READY=*' } | ForEach-Object { Write-Host "  $_" }
$optional = (($render | Where-Object { $_ -like 'READY=*' }) -replace '^READY=', '') -split ',' | Where-Object { $_ }

docker compose exec -T n8n n8n import:workflow --separate --input=/tmp/workflows
if ($LASTEXITCODE -ne 0) { throw 'Could not import the workflows' }
foreach ($id in @('ErrorReport00099', 'InvoiceProcess01', 'InvoiceAssist003') + $optional) {
    docker compose exec -T n8n n8n publish:workflow --id=$id
    if ($LASTEXITCODE -ne 0) { throw "Could not publish $id" }
}

# Assistant model: qwen3.5:4b with a thread count suited to this machine. Ollama
# starts one thread per core; on CPUs with performance and efficiency cores this
# can slow generation down 40 times (README, "Speed"). Downloaded once if missing (~3 GB).
$threads = if ($envValues.OLLAMA_NUM_THREAD) { $envValues.OLLAMA_NUM_THREAD } else { '8' }
Write-Host "Preparing the assistant model (qwen3.5-assistant, $threads threads)..."
docker compose exec -T ollama sh -c "ollama show qwen3.5:4b >/dev/null 2>&1 || ollama pull qwen3.5:4b; ollama show nomic-embed-text >/dev/null 2>&1 || ollama pull nomic-embed-text; printf 'FROM qwen3.5:4b\nPARAMETER num_thread $threads\n' > /tmp/Modelfile && ollama create qwen3.5-assistant -f /tmp/Modelfile" | Out-Null
if ($LASTEXITCODE -ne 0) { throw 'Could not create the assistant model: docker compose logs ollama' }

# The vision model of the extractor's private mode gets the same thread setting;
# it keeps the name the extractor expects (~2 GB, downloaded once).
Write-Host "Preparing the vision model (qwen3-vl:2b-instruct, $threads threads)..."
docker compose exec -T ollama sh -c "ollama show qwen3-vl:2b-instruct >/dev/null 2>&1 || ollama pull qwen3-vl:2b-instruct; printf 'FROM qwen3-vl:2b-instruct\nPARAMETER num_thread $threads\n' > /tmp/Modelfile && ollama create qwen3-vl:2b-instruct -f /tmp/Modelfile" | Out-Null
if ($LASTEXITCODE -ne 0) { Write-Warning 'Could not prepare the vision model; the extractor falls back to OCR and rules.' }

# The documents in samples/documents are loaded into RAG for the assistant's
# ask_documents tool. .rag-documents remembers what was loaded (a fingerprint of
# each file and of RAG_TABLE_STRUCTURE), so a document is loaded again when it
# changes, and removed from RAG when its file is deleted. Unchanged ones are skipped.
# RAG is not exposed outside Docker; the requests run from a curl container on the compose network.
$network = "$((Split-Path -Leaf $PSScriptRoot).ToLower())_default"
$indexed = docker compose exec -T n8n wget -qO- http://rag:8000/documents 2>$null
$tableStructure = if ($envValues.RAG_TABLE_STRUCTURE) { $envValues.RAG_TABLE_STRUCTURE } else { 'false' }
$loadedFile = Join-Path $PSScriptRoot '.rag-documents'
$loaded = @{}
if (Test-Path $loadedFile) {
    foreach ($line in Get-Content $loadedFile -Encoding UTF8) {
        $parts = $line -split ' ', 2
        if ($parts.Count -eq 2) { $loaded[$parts[1]] = $parts[0] }
    }
}
$files = @(Get-ChildItem samples/documents -File)
foreach ($name in @($loaded.Keys)) {
    if ($files.Name -ccontains $name) { continue }
    Write-Host "Removing from RAG: $name (its file is gone)"
    docker run --rm --network $network curlimages/curl:8.11.1 `
        -s -m 60 -X DELETE "http://rag:8000/documents/$([uri]::EscapeDataString($name))" | Out-Null
    $loaded.Remove($name)
}
foreach ($file in $files) {
    $fingerprint = "$((Get-FileHash $file.FullName -Algorithm SHA256).Hash.ToLower())-table=$tableStructure"
    if ("$indexed" -clike "*`"$($file.Name)`"*" -and $loaded[$file.Name] -ceq $fingerprint) { continue }
    Write-Host "Loading into RAG: $($file.Name) (the first time can take a few minutes)"
    docker run --rm --network $network -v "$($file.DirectoryName):/b:ro" curlimages/curl:8.11.1 `
        -s -m 600 --fail-with-body -F "file=@/b/$($file.Name)" http://rag:8000/upload | Out-Null
    if ($LASTEXITCODE -eq 0) { $loaded[$file.Name] = $fingerprint }
    else { Write-Warning "Could not load $($file.Name): docker compose logs rag" }
}
Write-Utf8 '.rag-documents' (($loaded.Keys | Sort-Object | ForEach-Object { "$($loaded[$_]) $_`n" }) -join '')

# A running n8n picks up the published workflows within a few seconds; until
# then the webhooks return 404.
Start-Sleep -Seconds 10

Write-Host ''
Write-Host "Ready. n8n: http://localhost:$port (create the admin account on first visit)"
Write-Host "To send an invoice (the key is INVOICE_API_KEY in .env):"
Write-Host "  curl.exe -H `"X-API-Key: <key>`" -F file=@invoice.pdf http://localhost:$port/webhook/invoice"
Write-Host "Assistant: http://localhost:$port/webhook/invoice-assistant/chat"
Write-Host "  user: $chatUser, password: ASSISTANT_PASSWORD in .env"

# Running it on a server

How to install the invoice automation on a Linux server for a client, so it
runs around the clock at an address such as `https://invoices.client.com`:

- **HTTPS** with a free certificate that renews itself (Caddy, Let's Encrypt);
- **Approve / Reject buttons** under the Telegram message, which work on a phone;
- the **n8n admin account** created by setup, so the login page is never open
  for a stranger to claim;
- a **firewall** that only lets SSH and web traffic in;
- a **database backup every night**, and a script to restore one.

It takes about 30 minutes plus download time. The Windows setup
(`setup.ps1`, README) is unchanged and still the way to run a demo on a PC.

## 1. Choose a server

Any provider that gives you an **Ubuntu 24.04** server with a public IP address
(Hetzner, DigitalOcean, OVH, a client's own machine ...). The assistant, the
document search and the invoice reader all run on local AI models, on the CPU,
so the size matters:

| | Minimum | Comfortable |
|---|---|---|
| CPU | 4 vCPU | 8 vCPU or more |
| Memory | 8 GB | 16 GB |
| Disk | 40 GB | 80 GB |

With 8 dedicated vCPU and 16 GB, answers take roughly as long as on a recent
laptop (15–80 seconds) and an invoice 5–15 seconds once the models are loaded.
On a shared ("burstable") CPU expect slower and more uneven times. Prices
change; at the time of writing a server like this costs about €25–40 per month.

A smaller server is possible if the client accepts OpenAI: replace the
assistant's model as described in README, "Using OpenAI", and use the
extractor's `accurate` profile. The local models are still downloaded but
never loaded.

Create the server with your **SSH key** (not a password) and note its IP address.

## 2. Point a domain at it

The address needs a domain the client controls, usually a subdomain such as
`invoices.client.com`. At the client's DNS provider, add:

| Type | Name | Value |
|---|---|---|
| A | `invoices` | the server's IPv4 address |

Changes usually apply within minutes. Check from your PC:

```powershell
nslookup invoices.client.com
```

It must show the server's IP. Setup warns when it doesn't, and Caddy keeps
retrying the certificate until it does.

## 3. Install

Log in to the server and run, one block at a time:

```bash
ssh root@SERVER_IP
```

```bash
apt-get update && apt-get install -y git
git clone https://github.com/furkanbati/documents-intelligence-agent.git /opt/invoice-automation/documents-intelligence-agent
cd /opt/invoice-automation/documents-intelligence-agent
```

```bash
sudo ./setup.sh
```

The script asks for:

1. **the domain** (`invoices.client.com`);
2. **the email for the n8n admin login**;
3. optionally the **Telegram bot token** and, after you send `/start` to the
   bot, it finds the chat ID by itself. Press Enter to skip; you can add it
   later (section 5).

To run it without questions, set them in front of the command:

```bash
sudo DOMAIN=invoices.client.com ADMIN_EMAIL=admin@client.com ./setup.sh
```

It then:

- installs Docker if it's missing;
- writes `.env` with random passwords and keys (readable by root only);
- opens the firewall for SSH, HTTP and HTTPS only (`ufw`);
- downloads the ready-built extractor and RAG images (nothing is built on
  the server), starts everything with HTTPS in front, imports and publishes
  the workflows, downloads the models (about 5 GB) and loads the sample documents;
- schedules the nightly backup.

The first run takes 15–30 minutes, mostly downloads. At the end it prints the
addresses:

```
Ready.
  n8n:        https://invoices.client.com
              login: admin@client.com, password: N8N_OWNER_PASSWORD in .env
  Assistant:  https://invoices.client.com/webhook/invoice-assistant/chat
  ...
```

To see a password:

```bash
grep -E '^(N8N_OWNER_PASSWORD|ASSISTANT_PASSWORD|INVOICE_API_KEY)=' .env
```

**Save a copy of `.env` in a password manager now.** It holds the key that
encrypts the saved Google and Telegram logins; without it a backup can't be
fully restored.

## 4. Log in to n8n

Open `https://invoices.client.com`, log in with the admin email and
`N8N_OWNER_PASSWORD`. The admin account is managed by `.env`: to change the
password, change `N8N_OWNER_PASSWORD` in `.env` and run `sudo ./setup.sh` again.
A password changed in the n8n settings page is reset on the next restart.

## 5. Telegram

If you skipped it during setup:

1. Create a bot with **@BotFather** (`/newbot`) and copy the token.
2. From the approver's Telegram, open the bot and send `/start`.
3. Run `sudo ./setup.sh` again; it asks for the token and finds the chat.

Because the address is https, approval requests now have **✅ Approve** and
**❌ Reject** buttons. Tapping one opens the decision page in the phone's
browser and records the decision with the time.

## 6. Gmail and Google Sheets

The steps are the same as for the demo (`demo/DEMO.md`, sections 1.2–1.4), with
two differences.

**The redirect URI** in the Google Cloud OAuth client is the server's address:

```
https://invoices.client.com/rest/oauth2-credential/callback
```

n8n shows the exact value in the credential window; copy it from there.

**Logins must not expire.** A Google Cloud app in *Testing* mode signs n8n out
every 7 days. Choose one:

- **The client has Google Workspace** (recommended): create the OAuth app in the
  client's Workspace with user type **Internal**. No review, no expiry.
- **A regular Gmail account:** set the app to **In production** (*OAuth consent
  screen → Publish app*). Signing in then shows an "unverified app" warning
  that you click through once; Google's verification is only needed for apps
  used by many outside users.

Then, in n8n, create the *Gmail OAuth2* and *Google Sheets OAuth2* credentials,
create the sheet with the header row for `LANGUAGE`, put its URL in `.env`
(`GOOGLE_SHEET_URL=`) and run `sudo ./setup.sh` again. It prints `on` for each
connected part.

## 7. Test it

Send the demo invoice that needs approval through the API (from the server):

```bash
KEY=$(grep '^INVOICE_API_KEY=' .env | cut -d= -f2)
curl -H "X-API-Key: $KEY" -F file=@demo/invoices/2-deniz-ambalaj-needs-approval.pdf \
  https://invoices.client.com/webhook/invoice
```

Within a minute (the first time the model loads, up to two): a Telegram message
with buttons; tap **Approve**; the row appears in the sheet. Or email the PDF
to the connected Gmail inbox.

Before handing over, remove the test invoices and add the client's approved
suppliers (an invoice from anyone else needs approval):

```bash
docker compose exec -T postgres sh -c 'psql -U "$POSTGRES_USER" -d "$POSTGRES_DB"' <<'SQL'
TRUNCATE invoicing.invoices, invoicing.errors RESTART IDENTITY;
-- INSERT INTO invoicing.suppliers (tax_id, name) VALUES ('1234567890', 'Supplier Ltd.');
SQL
```

Delete the test rows in the sheet too. The sample documents in RAG can be
replaced with the client's (README, "The assistant").

## Running it

| Task | Command (in the project folder) |
|---|---|
| Status | `docker compose ps` |
| Logs | `docker compose logs -f n8n` (or `caddy`, `extractor`, `rag`) |
| Restart | `docker compose restart` |
| Update | `git pull`, then `sudo ./setup.sh`. The extractor and RAG versions are pinned in `docker-compose.yml`; to move one ahead on its own, set `EXTRACTOR_VERSION` or `RAG_VERSION` in `.env` |
| Back up now | `sudo ./server/backup.sh` |
| Restore | `sudo ./server/restore.sh backups/automation-YYYYMMDD-HHMMSS.dump` |

`docker compose` picks up the server settings by itself (`COMPOSE_FILE` in `.env`).

### Backups

Every night at 03:00 server time (`timedatectl` shows the zone; many servers
use UTC), `server/backup.sh` writes the whole database to `backups/`: invoices,
approvals, suppliers, error log, chat history, and n8n's workflows, executions
and encrypted credentials. Backups older than 14 days are removed
(`BACKUP_KEEP_DAYS` in `.env`). The log is `/var/log/invoice-automation-backup.log`.

A backup on the same server doesn't survive losing the server. Copy them off
it regularly, for example to the client's cloud storage with `rclone`, or turn
on the provider's server snapshots as well.

Restoring replaces everything with the backup's contents; invoices received
after it was made must be sent again. `.env` must hold the same
`N8N_ENCRYPTION_KEY` as when the backup was made. **Try a restore once** before
the client relies on it.

The document index (RAG) is not in the backup. If it's lost, upload the
documents again; setup reloads the samples on its own.

## Security

| What | How it's protected |
|---|---|
| Open ports | 22 (SSH), 80 and 443 (Caddy) only; n8n listens on `127.0.0.1`, the other services only inside Docker |
| Traffic | HTTPS everywhere; HTTP redirects to HTTPS |
| n8n editor | Admin account from `.env`; no open sign-up page |
| Invoice webhook | `X-API-Key` header (`INVOICE_API_KEY`) |
| Assistant chat | Username and password (`ASSISTANT_USER`, `ASSISTANT_PASSWORD`) |
| Approve / Reject links | Signed by n8n, single use, valid for 7 days |
| Secrets | `.env`, readable by root only; credentials encrypted in the database |

Also: log in with SSH keys only (`PasswordAuthentication no` in
`/etc/ssh/sshd_config`), and keep automatic security updates on
(`unattended-upgrades`, on by default in Ubuntu).

Docker's published ports bypass `ufw`. That's why only Caddy publishes ports to
the outside; don't add `ports:` to other services without a firewall rule.

## If something goes wrong

| Problem | Check |
|---|---|
| Browser shows a certificate error or can't connect | Does the domain point to the server (`nslookup`)? Are ports 80 and 443 open at the provider's firewall too? `docker compose logs caddy` shows certificate errors. |
| `ERROR: Can't reach Docker` | Run with `sudo`. |
| No buttons in Telegram | `PUBLIC_URL` in `.env` must start with `https://`; setup prints `buttons: on`. Run setup again after changing it. |
| Google sign-in fails with `redirect_uri_mismatch` | The redirect URI in Google Cloud must be exactly n8n's (https, the domain, no trailing slash). |
| Gmail or Sheets stopped after a week | The Google app is in *Testing* mode (section 6). |
| Very slow answers | Check the server size (section 1) and try `OLLAMA_NUM_THREAD` in `.env` (README, "Speed"). |
| Anything else | n8n → *Executions* shows the failing node; the `invoicing.errors` table has every error. |

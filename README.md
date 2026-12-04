# Documents Intelligence Agent

An **n8n** automation for accounts payable. Invoices arriving by email or
webhook are read, checked, and either approved automatically or sent to a
person for approval on Telegram. An AI assistant answers questions about the
invoices and the company's contracts and policies. Everything people read
is in **English or Turkish**, set with one setting. Everything runs in Docker
and can run fully on-premises with local models.

**Demo video (2:47):** an invoice arrives by email, clean ones are approved
on their own, suspicious ones go to Telegram, and the assistant answers questions.

[![Demo video](https://img.youtube.com/vi/0yZEO-KfBOU/maxresdefault.jpg)](https://youtu.be/0yZEO-KfBOU)

The reading and searching stay in two existing services; n8n connects them:

| Part | Role |
|---|---|
| **n8n** | Triggers, the flow, approval messages, Google Sheets |
| **[scanned-doc-extractor](https://github.com/furkanbati/scanned-doc-extractor)** | Extracts the fields from a PDF, a photo or a Turkish e-Fatura XML |
| **[enterprise-rag-assistant](https://github.com/furkanbati/enterprise-rag-assistant)** | Answers from contracts and policy documents, with sources |
| **Postgres** | Invoice records, the supplier list, errors, chat memory (and n8n's own data) |
| **Ollama** | Local models: the assistant, RAG, and the extractor's private mode |

## Flow

```
Webhook /invoice ─┐
Gmail attachment ─┤ (workflow 02, once a credential is added)
                  ▼
           Prepare ──► Extract fields (extractor) ──► Check
                                                        │  missing fields, VAT arithmetic,
                                                        │  amount limit, extractor's own gate
                                                        ▼
            Supplier and duplicates (Postgres) ──► Decide ──► Save record ──► Respond
                                                                                 │
                         ┌──────────── Needs approval? ──────────────────────────┘
                         │ yes                                        │ no (auto_approved)
                         ▼                                            ▼
        Approval message ─► Send to Telegram ─► Wait for decision   Sheets row ─► Google Sheets
                                                       │
                      Save decision ─► Decision page ─► if approved ─► Sheets row
```

An invoice is **approved automatically** only if every check passes: all
fields were read, subtotal + VAT = total, the total is under the limit, the
supplier is in the `invoicing.suppliers` table, and no earlier invoice has the
same tax ID and invoice number. If any check fails, the record gets the status
`pending_approval` and the approver receives approve/reject links together
with the reasons. The links are signed by n8n and valid for 7 days.

Invoice statuses: `auto_approved` (approved by the system), `pending_approval`
(waiting), `approved` (approved by a person), `rejected`.

Every error goes to the `99 Error report` workflow, is written to the
`invoicing.errors` table and, once enabled, reported on Telegram.

## Setup

Requirements: Docker Desktop and git. The extractor and RAG services come as
ready-built images from ghcr.io, so this repository is the only one needed:

```powershell
git clone https://github.com/furkanbati/documents-intelligence-agent.git
```

```powershell
cd documents-intelligence-agent
```

```powershell
powershell -ExecutionPolicy Bypass -File .\setup.ps1
```

The first run downloads the images and the models (the assistant model is
about 3 GB), so it can take well over a few minutes.

The setup script:

1. Creates `.env` if it is missing, and generates any empty secret (database
   password, encryption key, invoice API key, assistant password). It never
   changes values that are already set.
2. Downloads the extractor and RAG images and starts the services
   (`docker compose pull`, `docker compose up -d`).
3. Imports the credentials and the workflows into n8n, filled in for this
   installation: language, Telegram chat, Google Sheet, connected accounts.
4. Publishes the invoice, assistant and error workflows.
5. Prepares the models and loads the sample documents into RAG.

Then open http://localhost:5678 and create the n8n admin account. Running the
script again is safe; it reloads the workflows from the files.

### On a Linux server

`setup.sh` does the same on Linux and, given a domain, sets up a server: HTTPS
(Caddy), Approve/Reject buttons in Telegram, the n8n admin account, a firewall
and nightly backups. Step by step, from choosing a server to handing it over:
**[DEPLOY.md](DEPLOY.md)**.

```bash
sudo DOMAIN=invoices.example.com ./setup.sh
```

Without a domain (`./setup.sh --local`) it runs like the Windows setup, at
http://localhost:5678.

## Languages

`LANGUAGE` in `.env` (`en` or `tr`, default `en`) sets the language of
everything a person reads:

- the approval messages on Telegram and the reasons an invoice needs approval
- the decision page behind the approve/reject links
- the error messages
- the Google Sheets tab name and column headers
- the assistant chat page and the assistant's answers
- number formatting (`18,840.00 TL` or `18.840,00 TL`)

The texts are in [`i18n/messages.json`](i18n/messages.json); another language
is another block with the same keys. After changing `LANGUAGE`, run
`setup.ps1` again. Code, workflow and node names, the database and the
statuses are always English.

`DOCUMENTS_LANGUAGE` (default `tr`) is the language of the company documents.
The assistant searches them in that language, which gives the best matches,
and the document service answers in `LANGUAGE`.

The assistant always answers in `LANGUAGE`, whatever language the question is
in. Deciding per question was tried first, but the small local model was not
reliable at it: it repeated Turkish document answers to English questions.

## Access and security

| Entry point | Protection |
|---|---|
| Invoice webhook (`/webhook/invoice`) | `X-API-Key` header required (`.env`: `INVOICE_API_KEY`); otherwise 403 |
| Assistant chat page | Browser asks for username and password (`ASSISTANT_USER`, default `accounting`; `ASSISTANT_PASSWORD`) |
| Approve/reject links | Signed by n8n, valid for 7 days, single use |
| n8n editor | n8n's own admin account |

Every system that sends invoices (the Gmail workflow, an ERP, a form) uses the
same key. To change the key or the password, edit the value in `.env` and run
`setup.ps1` again.

The ports are only open on this machine (`127.0.0.1`). On a server these
protections need an encrypted connection: `setup.sh` puts Caddy with HTTPS in
front (DEPLOY.md, "Security").

> **Note for Turkish Windows:** PowerShell's `-match` operator is
> case-insensitive and follows the system culture, where `I` pairs with the
> dotless `ı`, so it fails to match names like `INVOICE_API_KEY`. `setup.ps1`
> uses `-cmatch` for this reason; keep that in mind when editing it.

## Try it

The `samples/` folder has two made-up Turkish e-Fatura invoices from the same
supplier with different invoice numbers.

First read the API key from `.env` (it stays in this PowerShell window):

```powershell
$key = ((Select-String -Path .env -Pattern '^INVOICE_API_KEY=' -CaseSensitive).Line -split '=', 2)[1]
```

```powershell
curl.exe -H "X-API-Key: $key" -F file=@samples/efatura-153.xml http://localhost:5678/webhook/invoice
```

The supplier isn't registered yet, so the response says `pending_approval` and
contains `links.approve` and `links.reject` URLs. Open one in a browser. Then
register the supplier and send the other invoice; this time it comes back
`auto_approved`:

```powershell
docker compose exec postgres psql -U automation -d automation -c "insert into invoicing.suppliers values ('1234567890', 'ABC Gıda Sanayi ve Ticaret A.Ş.')"
```

```powershell
curl.exe -H "X-API-Key: $key" -F file=@samples/efatura-154.xml http://localhost:5678/webhook/invoice
```

To see the records:

```powershell
docker compose exec postgres psql -U automation -d automation -c "select id, status, supplier, invoice_number, total, reasons from invoicing.invoices order by id"
```

PDFs and images go to the same URL. The reading mode is the `profile` setting
in the *Prepare* node: `accurate` (OpenAI; needs `OPENAI_API_KEY` in `.env`),
`private` (local model), or empty (the extractor chooses).

## The assistant (workflow 03)

Questions and answers about the invoices and the company's documents. Chat
page: http://localhost:5678/webhook/invoice-assistant/chat (the username and
password are in `.env`; once Telegram is connected, the bot reaches the same
assistant).

The assistant is an n8n **AI Agent** node with three tools:

| Tool | What it does |
|---|---|
| `invoice_totals` | Number of invoices and total amount per supplier and status |
| `invoice_list` | Lists invoices one by one (number, date, amount, status, reasons) |
| `ask_documents` | Sends the question to the RAG service: contracts, payment and approval policy |

The database tools run **fixed, parameterised SQL**. The model only fills in
the supplier, date range and status filters. It cannot write SQL, change data,
or run a query of its own. The conversation is kept in Postgres
(`assistant_chats`), so follow-up questions ("who has to approve that one?")
know the previous answer.

Example questions (tested; 15–80 seconds on a laptop CPU):

- "How much did we approve for ABC Gıda in November?"
- "Which invoices are still waiting for approval, and why?"
- "What are the payment terms in our contract with ABC Gıda? Is there an early payment discount?"
- "How much did we pay Migros last month?" (with no records, it says none were found)
- "What is the unit price of sunflower oil in the ABC Gıda contract?" (from a table: 1,900 TL)
- "Who has to approve a 5,353 TL invoice?" (from the approval-authority table in the policy: the system for a registered supplier, otherwise the accounting manager)

Company documents are loaded during setup from `samples/documents/` (the
samples are Turkish). To add, update or remove a client's documents, change
the files in that folder and run `setup.ps1` again (PDF, Word, HTML, Markdown,
plain text), and set `DOCUMENTS_LANGUAGE` to their language. Setup loads new
and changed files, removes the ones whose file was deleted, and skips the rest;
it remembers what it loaded in `.rag-documents`.

**Tables:** Markdown, Word and HTML tables are searchable. For PDF tables, set
`RAG_TABLE_STRUCTURE=true` in `.env` (Docling's TableFormer; downloads about
360 MB on first use and slows down indexing) and run setup again; it loads the
documents again with the new setting. Client documents are usually PDFs, so
consider turning this on.

### Speed

The assistant runs `qwen3.5:4b` on the CPU. By default Ollama starts one
thread per core. On CPUs that mix performance and efficiency cores (here an
Intel Core Ultra 5 225H), generation dropped to **0.35 tokens/s** and one
answer took 7 minutes. With 8 threads it ran at **16 tokens/s** and the same
answer took 18 seconds. Setup therefore creates a thread-tuned model alias,
`qwen3.5-assistant`, used by both the assistant and RAG, and applies the same
setting to the extractor's vision model. On another machine, try different
values of `OLLAMA_NUM_THREAD` in `.env` (usually between the number of
performance cores and the total number of cores) and run setup again.

Pinning the container to cores with `cpuset` did not help (0.2 tokens/s): the
virtual core numbers can map to the slow cores.

### Using OpenAI

For faster answers, and better ones on multi-part questions: in the assistant
workflow in n8n, replace the **Model** node with an *OpenAI Chat Model* node
and add an OpenAI credential. To have RAG use OpenAI as well, set
`OPENAI_API_KEY` and `RAG_LLM_PROVIDER=openai` in `.env` and run
`docker compose up -d`. If documents must not leave the client's server, stay
with the local models.

## Per-client settings

In `.env`: `LANGUAGE`, `DOCUMENTS_LANGUAGE` (see [Languages](#languages)).

At the top of the *Prepare* node in `01 Invoice processing`:

- `auto_approve_limit`: invoices above this amount always need approval
- `telegram_chat_id`: the chat that receives approval requests; setup fills it
  from `TELEGRAM_CHAT_ID` in `.env`
- `profile`, `doc_type`: passed to the extractor (reading mode, document type)

## Connecting Telegram, Gmail and Google Sheets

These nodes ship disabled; while disabled, the flow skips them and carries on.
`setup.ps1` enables each node as soon as everything it needs is in place
(`scripts/render-workflows.js`), and prints `on` or `off` for each one.
Because the settings live in `.env` and in n8n's credentials, running setup
again does not break the connections.

| Integration | Needs |
|---|---|
| Telegram approval and error messages | `.env`: `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` |
| Writing to Google Sheets | A *Google Sheets OAuth2* credential in n8n; `.env`: `GOOGLE_SHEET_URL` |
| Receiving invoices from Gmail (workflow 02) | A *Gmail OAuth2* credential in n8n |

The names of the Google credentials don't matter; setup finds them by type.
The sheet's tab name and header row depend on `LANGUAGE`. Step-by-step
instructions (Google Cloud OAuth client, sheet headers, bot and chat ID):
[demo/DEMO.md](demo/DEMO.md), section 1.

The approval links use `PUBLIC_URL` (default `localhost`), so they open on the
same computer, for example from Telegram Desktop. Telegram doesn't make
`localhost` addresses clickable, so copy them into the browser. With an https
`PUBLIC_URL` (a server, DEPLOY.md; or a Cloudflare Tunnel or ngrok address) the
message gets **Approve** and **Reject** buttons that work on a phone. Running the assistant over Telegram (the *Telegram message*
and *Reply on Telegram* nodes in `03`) also needs an HTTPS address; enable
those two nodes by hand.

## Editing the workflows

The `workflows/*.json` files are generated by `scripts/build_workflows.py`:

```powershell
python scripts/build_workflows.py
```

This keeps the code readable and under version control. The generated files
contain placeholders (`__MESSAGES__`, `__T_<key>__` and others) that setup
fills in, so import them through `setup.ps1`, not by hand. If you change a
workflow in the n8n editor and want to keep the change, export it from n8n
into `workflows/` and stop using the script from then on. A workflow should
not have two sources.

## Editing the services

The extractor and RAG run from images that their own repositories publish to
ghcr.io on every version tag. `docker-compose.yml` pins the versions; to move
to a new one, set `EXTRACTOR_VERSION` or `RAG_VERSION` in `.env` (`main` is
the newest build) and run setup again.

To change those services and try them here, clone them next to this
repository and build them from source:

```powershell
git clone https://github.com/furkanbati/scanned-doc-extractor.git ..\scanned-doc-extractor
```

```powershell
git clone https://github.com/furkanbati/enterprise-rag-assistant.git ..\enterprise-rag-assistant
```

Then add `COMPOSE_FILE=docker-compose.yml;docker-compose.dev.yml` to `.env`
(on Linux with `:` in place of `;`) and run setup again. Remove the line to go
back to the published images.

## Demo

The `demo/` folder has everything for the demo video: three realistic invoice
PDFs (generated by `make_invoices.py`), `reset-demo.ps1`, which puts the
system into the same clean state before every take, and the account setup and
shot-by-shot script ([demo/DEMO.md](demo/DEMO.md)). The finished video:
https://youtu.be/0yZEO-KfBOU

## Licence

[MIT](LICENSE)

## Next steps

- Processing invoice photos sent to the Telegram bot

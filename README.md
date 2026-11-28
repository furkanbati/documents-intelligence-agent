# Documents Intelligence Agent

An **n8n** automation for accounts payable. Invoices arriving by email or
webhook are read, checked, and either approved automatically or sent to a
person for approval on Telegram. An AI assistant answers questions about the
invoices and the company's contracts and policies, in English or Turkish.
Everything runs in Docker and can run fully on-premises with local models.

The reading and searching stay in two existing services; n8n connects them:

| Part | Role |
|---|---|
| **n8n** | Triggers, the flow, approval messages, Google Sheets |
| **[scanned-doc-extractor](https://github.com/furkanbati/scanned-doc-extractor)** | Extracts the fields from a PDF, a photo or a Turkish e-Fatura XML |
| **[enterprise-rag-assistant](https://github.com/furkanbati/enterprise-rag-assistant)** | Answers from contracts and policy documents, with sources |
| **Postgres** | Invoice records, the supplier list, errors, chat memory (and n8n's own data) |
| **Ollama** | Local models: the assistant, RAG, and the extractor's private mode |

The product itself is Turkish (Turkish invoices, e-Fatura, Turkish messages),
so some names below are Turkish: they are the actual node, table and status
names you will see in n8n and the database.

## Flow

```
Webhook /fatura ─┐
Gmail attachment ┤ (workflow 02, once a credential is added)
                 ▼
          Hazırla ──► Alanları çıkar (extractor) ──► Kontrol et
          (prepare)   (extract fields)               (check)
                                                        │  missing fields, VAT arithmetic,
                                                        │  amount limit, extractor's own gate
                                                        ▼
            Tedarikçi ve mükerrer (Postgres) ──► Karar ver ──► Kayıt ekle ──► Yanıtla
            (supplier and duplicate check)        (decide)     (save)         (respond)
                                                                                 │
                         ┌──────────── approval needed? ─────────────────────────┘
                         │ yes                                        │ no (otomatik_onay)
                         ▼                                            ▼
        Approval message ─► Telegram ─► Wait for decision (link)   Sheets row ─► Google Sheets
                                                │
                      Save decision ─► Decision page ─► if approved ─► Sheets row
```

An invoice is **approved automatically** only if every check passes: all
fields were read, subtotal + VAT = total, the total is under the limit, the
supplier is in the `fatura.tedarikciler` (suppliers) table, and no earlier
invoice has the same tax number and invoice number. If any check fails, the
record gets the status `onay_bekliyor` (waiting for approval) and the approver
receives approve/reject links together with the reasons. The links are signed
by n8n and valid for 7 days.

Invoice statuses: `otomatik_onay` (approved by the system), `onay_bekliyor`
(waiting), `onaylandi` (approved by a person), `reddedildi` (rejected).

Every error goes to the `99 Hata bildirimi` (error report) workflow, is written
to the `fatura.hatalar` table and, once enabled, reported on Telegram.

## Setup

Requirements: Docker Desktop and git. The extractor and RAG services are built
from source, so the three repositories must sit side by side in one folder:

```powershell
git clone https://github.com/furkanbati/documents-intelligence-agent.git
```

```powershell
git clone https://github.com/furkanbati/scanned-doc-extractor.git
```

```powershell
git clone https://github.com/furkanbati/enterprise-rag-assistant.git
```

```powershell
cd documents-intelligence-agent
```

```powershell
powershell -ExecutionPolicy Bypass -File .\kurulum.ps1
```

The first run builds the images and downloads the models (the assistant model
is about 3 GB), so it can take well over a few minutes.

The setup script (`kurulum.ps1`):

1. Creates `.env` if it is missing, and generates any empty secret (database
   password, encryption key, invoice API key, assistant password). It never
   changes values that are already set.
2. Starts the services with `docker compose up -d --build`.
3. Imports the credentials and the `workflows/` folder into n8n.
4. Publishes the invoice, assistant and error workflows.
5. Prepares the models and loads the sample documents into RAG.

Then open http://localhost:5678 and create the n8n admin account. Running the
script again is safe; it reloads the workflows from the files.

## Access and security

| Entry point | Protection |
|---|---|
| Invoice webhook (`/webhook/fatura`) | `X-API-Key` header required (`.env`: `FATURA_API_KEY`); otherwise 403 |
| Assistant chat page | Browser asks for username and password (`ASISTAN_KULLANICI`, default `muhasebe`; `ASISTAN_SIFRE`) |
| Approve/reject links | Signed by n8n, valid for 7 days, single use |
| n8n editor | n8n's own admin account |

Every system that sends invoices (the Gmail workflow, an ERP, a form) uses the
same key. To change the key or the password, edit the value in `.env` and run
`kurulum.ps1` again.

The ports are only open on this machine (`127.0.0.1`). On a server, put a
reverse proxy with HTTPS (for example Caddy) in front; these protections are
not enough without an encrypted connection.

> **Note for Turkish Windows:** PowerShell's `-match` operator is
> case-insensitive and follows the system culture, where `I` pairs with `ı`,
> so it fails to match names like `FATURA_API_KEY`. `kurulum.ps1` uses
> `-cmatch` for this reason; keep that in mind when editing it.

## Try it

The `ornekler/` (samples) folder has two made-up e-Fatura invoices from the
same supplier with different invoice numbers.

First read the API key from `.env` (it stays in this PowerShell window):

```powershell
$key = ((Select-String -Path .env -Pattern '^FATURA_API_KEY=' -CaseSensitive).Line -split '=', 2)[1]
```

```powershell
curl.exe -H "X-API-Key: $key" -F file=@ornekler/efatura-153.xml http://localhost:5678/webhook/fatura
```

The supplier isn't registered yet, so the response says `onay_bekliyor` and
contains `linkler.onayla` (approve) and `linkler.reddet` (reject) URLs. Open
one in a browser. Then register the supplier and send the other invoice; this
time it comes back `otomatik_onay`:

```powershell
docker compose exec postgres psql -U otomasyon -d otomasyon -c "insert into fatura.tedarikciler values ('1234567890', 'ABC Gıda Sanayi ve Ticaret A.Ş.')"
```

```powershell
curl.exe -H "X-API-Key: $key" -F file=@ornekler/efatura-154.xml http://localhost:5678/webhook/fatura
```

To see the records:

```powershell
docker compose exec postgres psql -U otomasyon -d otomasyon -c "select id, durum, firma, fatura_no, toplam, nedenler from fatura.belgeler order by id"
```

PDFs and images go to the same URL. The reading mode is the `profil` setting
in the *Hazırla* node: `accurate` (OpenAI; needs `OPENAI_API_KEY` in `.env`),
`private` (local model), or empty (the extractor chooses).

## The assistant (workflow 03)

Questions and answers about the invoices and the company's documents. Chat
page: http://localhost:5678/webhook/fatura-asistani/chat (the username and
password are in `.env`; once Telegram is connected, the bot reaches the same
assistant). It answers in the language of the question.

The assistant is an n8n **AI Agent** node with three tools:

| Tool | What it does |
|---|---|
| `fatura_toplami` | Number of invoices and total amount per supplier and status |
| `fatura_listesi` | Lists invoices one by one (number, date, amount, status, reason) |
| `dokuman_sor` | Sends the question to the RAG service: contracts, payment and approval policy |

The database tools run **fixed, parameterised SQL**. The model only fills in
the supplier, date range and status filters. It cannot write SQL, change data,
or run a query of its own. The conversation is kept in Postgres
(`asistan_sohbetleri`), so follow-up questions ("who has to approve that
one?") know the previous answer.

Example questions (tested; 11–70 seconds on a laptop CPU):

- "How much did we approve for ABC Gıda in November?"
- "Which invoices are still waiting for approval, and why?"
- "What are the payment terms in our contract with ABC Gıda? Is there an early payment discount?"
- "How much did we pay Migros last month?" (with no records, it says none were found)
- "What is the unit price of sunflower oil in the ABC Gıda contract?" (from a table: 1,900 TL)
- "Who has to approve a 5,353 TL invoice?" (from the approval-authority table in the policy)

Company documents are loaded once during setup from `ornekler/belgeler/`. To
add a client's documents, put the files in that folder and run `kurulum.ps1`
again (PDF, Word, HTML, Markdown, plain text).

**Tables:** Markdown, Word and HTML tables are searchable. For PDF tables, set
`RAG_TABLE_STRUCTURE=true` in `.env` (Docling's TableFormer; downloads about
360 MB on first use and slows down indexing) and load the documents again.
Client documents are usually PDFs, so consider turning this on.

### Speed

The assistant runs `qwen3.5:4b` on the CPU. By default Ollama starts one
thread per core. On CPUs that mix performance and efficiency cores (here an
Intel Core Ultra 5 225H), generation dropped to **0.35 tokens/s** and one
answer took 7 minutes. With 8 threads it ran at **16 tokens/s** and the same
answer took 18 seconds. Setup therefore creates a thread-tuned model alias,
`qwen3.5-asistan`, used by both the assistant and RAG, and applies the same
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

At the top of the *Hazırla* node in `01 Fatura işleme` (invoice processing):

- `oto_onay_limiti`: invoices above this amount always need approval
- `telegram_chat_id`: the chat that receives approval messages; setup fills it
  from `TELEGRAM_CHAT_ID` in `.env`
- `profil`, `belge_turu`: passed to the extractor (reading mode, document type)

## Connecting Telegram, Gmail and Google Sheets

These nodes ship disabled; while disabled, the flow skips them and carries on.
`kurulum.ps1` enables each node as soon as everything it needs is in place
(`scripts/render-workflows.js`), and prints `açık` (on) or `kapalı` (off) for
each one. Because the settings live in `.env` and in n8n's credentials,
running setup again does not break the connections.

| Integration | Needs |
|---|---|
| Telegram approval and error messages | `.env`: `TELEGRAM_BOT_TOKEN`, `TELEGRAM_CHAT_ID` |
| Writing to Google Sheets | A *Google Sheets OAuth2* credential in n8n; `.env`: `GOOGLE_SHEET_URL` |
| Receiving invoices from Gmail (workflow 02) | A *Gmail OAuth2* credential in n8n |

The names of the Google credentials don't matter; setup finds them by type.
Step-by-step instructions (Google Cloud OAuth client, sheet headers, bot and
chat ID): [demo/DEMO.md](demo/DEMO.md), section 1.

The approval links use `PUBLIC_URL` (default `localhost`), so they open on the
same computer, for example from Telegram Desktop. To open them on a phone, n8n
must be reachable from the internet (put a Cloudflare Tunnel or ngrok address
in `PUBLIC_URL`). Running the assistant over Telegram (the *Telegram mesajı*
and *Telegram'a yanıt* nodes in `03`) also needs an HTTPS address; enable those
two nodes by hand.

## Editing the workflows

The `workflows/*.json` files are generated by `scripts/build_workflows.py`:

```powershell
python scripts/build_workflows.py
```

This keeps the code readable and under version control. If you change a
workflow in the n8n editor and want to keep the change, export it from n8n
into `workflows/` and stop using the script from then on. A workflow should
not have two sources.

## Demo

The `demo/` folder has everything for the demo video: three realistic invoice
PDFs (generated by `make_invoices.py`), `demo-hazirla.ps1`, which puts the
system into the same clean state before every take, and the account setup and
shot-by-shot script ([demo/DEMO.md](demo/DEMO.md)).

## Licence

[MIT](LICENSE)

## Next steps

- Processing invoice photos sent to the Telegram bot
- Linux server deployment: `kurulum.sh`, HTTPS (Caddy), backups
- Demo video

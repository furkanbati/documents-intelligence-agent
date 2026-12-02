"""Generates workflows/*.json.

n8n stores a Code node's JavaScript as a single escaped string, which is hard
to edit by hand. The flows are kept readable here and regenerated with
`python scripts/build_workflows.py`. If you change a workflow in the n8n
editor and want to keep it, export it from n8n and stop using this script;
a workflow should not have two sources.
"""

import json
from pathlib import Path

OUT = Path(__file__).resolve().parent.parent / "workflows"

# setup.ps1 creates these credentials with the same ids; Google credentials are
# created in the n8n editor and linked by type (scripts/render-workflows.js).
PG = {"postgres": {"id": "pgInvoices000001", "name": "Postgres (invoices)"}}
TG = {"telegramApi": {"id": "telegramBot00001", "name": "Telegram bot"}}
API_KEY = {"httpHeaderAuth": {"id": "invoiceApiKey001", "name": "Invoice API key"}}
SHEETS = {"googleSheetsOAuth2Api": {"id": "googleSheets0001", "name": "Google Sheets"}}
CHAT_LOGIN = {"httpBasicAuth": {"id": "assistantLogin01", "name": "Assistant login"}}
OLLAMA = {"ollamaApi": {"id": "ollamaLocal00001", "name": "Ollama (local)"}}
GMAIL = {"gmailOAuth2": {"id": "gmailAccount0001", "name": "Gmail account"}}

INVOICE_ID = "InvoiceProcess01"
GMAIL_ID = "GmailInvoices002"
ASSISTANT_ID = "InvoiceAssist003"
ERROR_ID = "ErrorReport00099"


def node(name, type_, version, position, parameters, **extra):
    return {"parameters": parameters, "name": name, "type": type_, "typeVersion": version,
            "position": list(position), "id": f"{name}".replace(" ", "-").lower(), **extra}


def code(name, position, js, per_item=True, **extra):
    params = {"jsCode": js.strip() + "\n"}
    if per_item:
        params["mode"] = "runOnceForEachItem"
    return node(name, "n8n-nodes-base.code", 2, position, params, **extra)


def sql(name, position, query, replacements=None, **extra):
    options = {"queryReplacement": replacements} if replacements else {}
    return node(name, "n8n-nodes-base.postgres", 2.5, position,
                {"operation": "executeQuery", "query": query.strip(), "options": options},
                credentials=PG, **extra)


def if_(name, position, left, operation, right=None, type_="string"):
    condition = {"id": name, "leftValue": left, "operator": {"type": type_, "operation": operation}}
    if right is not None:
        condition["rightValue"] = right
    else:
        condition["operator"]["singleValue"] = True
    return node(name, "n8n-nodes-base.if", 2.2, position, {
        "conditions": {"options": {"caseSensitive": True, "leftValue": "", "typeValidation": "loose",
                                   "version": 2},
                       "conditions": [condition], "combinator": "and"},
        "options": {}})


def connect(*pairs):
    """(source, target) or (source, output, target) -> n8n connections."""

    out = {}
    for pair in pairs:
        source, index, target = pair if len(pair) == 3 else (pair[0], 0, pair[1])
        outputs = out.setdefault(source, {"main": []})["main"]
        while len(outputs) <= index:
            outputs.append([])
        outputs[index].append({"node": target, "type": "main", "index": 0})
    return out


def workflow(id_, name, nodes, connections, error_workflow=None, active=False):
    settings = {"executionOrder": "v1", "timezone": "Europe/Istanbul",
                "saveDataSuccessExecution": "all", "saveManualExecutions": True}
    if error_workflow:
        settings["errorWorkflow"] = error_workflow
    return {"id": id_, "name": name, "active": active, "nodes": nodes,
            "connections": connections, "settings": settings, "pinData": {}, "tags": []}


# Texts people read come from i18n/messages.json in the language set in .env
# (LANGUAGE). setup.ps1 fills them in through scripts/render-workflows.js:
# __MESSAGES__ becomes the messages object and __T_<key>__ a single text.
# The generated JSON therefore only works after setup has rendered it.
# t('key', {name: value}) fills {name} in a message; money() formats amounts
# for the language (18,840.00 TL or 18.840,00 TL).
I18N_JS = r"""const T = __MESSAGES__;
const t = (key, values = {}) => (T[key] ?? key).replace(/\{(\w+)\}/g, (_, name) => values[name] ?? '');
const money = v => `${Number(v).toLocaleString(T.locale, { minimumFractionDigits: 2, maximumFractionDigits: 2 })} TL`;"""

# --- 01 Invoice processing ---------------------------------------------------

PREPARE = r"""
// ---- Settings: change these per client ----
const SETTINGS = {
  // '' = the extractor's default; 'accurate' (OpenAI) or 'private' (local)
  profile: '',
  doc_type: 'invoice',
  // Invoices above this amount always need approval.
  auto_approve_limit: 10000,
  // Telegram chat that receives approval requests. setup.ps1 fills it from
  // TELEGRAM_CHAT_ID in .env (scripts/render-workflows.js).
  telegram_chat_id: '__TELEGRAM_CHAT_ID__',
};

const binary = $input.item.binary || {};
const keys = Object.keys(binary);
if (!keys.length) {
  throw new Error("No file in the request: send it as multipart/form-data in the 'file' field.");
}
const file = binary[keys[0]];
const body = $json.body || {};

return {
  json: {
    source: body.source || 'webhook',
    file_name: file.fileName || keys[0],
    settings: SETTINGS,
  },
  binary: { document: file },
};
"""

CHECK = I18N_JS + r"""
// Turns the extractor's result into a record and adds our own checks.
const prepared = $('Prepare').item.json;
const r = $json;
const n = r.normalized || {};
const f = r.fields || {};
const FIELDS = ['company', 'tax_id', 'invoice_number', 'date', 'subtotal', 'tax', 'total'];

const reasons = new Set();
for (const [field, note] of Object.entries(r.review || {})) {
  reasons.add(t('reason_field', { field: t('field_' + field), note: T['note_' + note] ?? note }));
}
// The extractor's own gate (line item totals etc.). Field notes are above.
if (r.gate && !r.gate.accepted) {
  for (const reason of r.gate.reasons || []) {
    if (!FIELDS.some(field => reason.startsWith(field + ' '))) {
      reasons.add(t('reason_extractor', { reason }));
    }
  }
}

const num = v => (v === null || v === undefined || v === '' || isNaN(Number(v))) ? null : Number(v);
const subtotal = num(n.subtotal), vat = num(n.tax), total = num(n.total);
if (subtotal !== null && vat !== null && total !== null && Math.abs(subtotal + vat - total) > 0.05) {
  reasons.add(t('reason_amounts', { subtotal: money(subtotal), vat: money(vat), total: money(total) }));
}
const limit = prepared.settings.auto_approve_limit;
if (total !== null && total > limit) {
  reasons.add(t('reason_limit', { total: money(total), limit: money(limit) }));
}

const clean = v => (v || '').toString().trim() || null;
const tax_id = (f.tax_id || '').replace(/[^0-9A-Za-z]/g, '') || null;
const date = /^\d{4}-\d{2}-\d{2}$/.test(n.date || '') ? n.date : null;

// Line boxes are large and useless in the record.
const { lines, field_lines, ...raw } = r;

return {
  json: {
    record: {
      source: prepared.source,
      file_name: prepared.file_name,
      supplier: clean(f.company),
      tax_id,
      invoice_number: clean(f.invoice_number),
      invoice_date: date,
      subtotal,
      vat,
      total,
      method: r.method || null,
    },
    reasons: [...reasons],
    raw,
  },
};
"""

DECIDE = I18N_JS + r"""
// Adds the supplier and duplicate check results and sets the status.
const c = $('Check').item.json;
const reasons = [...c.reasons];

if (!$json.supplier) {
  reasons.push(c.record.tax_id
    ? t('reason_unknown_supplier', { tax_id: c.record.tax_id })
    : t('reason_no_tax_id'));
}
if (Number($json.duplicates) > 0) {
  reasons.push(t('reason_duplicate', { count: $json.duplicates }));
}

const status = reasons.length ? 'pending_approval' : 'auto_approved';
// This execution waits in the Wait node until this URL is called.
const base = $execution.resumeUrl;
const sep = base.includes('?') ? '&' : '?';

return {
  json: {
    ...c.record,
    status,
    reasons,
    approval_url: status === 'pending_approval' ? base : null,
    links: status === 'pending_approval'
      ? { approve: `${base}${sep}decision=approve`, reject: `${base}${sep}decision=reject` }
      : null,
    raw: c.raw,
  },
};
"""

# The DATE column is returned as text: n8n's Postgres node turns it into local
# midnight, which is the previous day in UTC (26.11 -> 2026-11-25T21:00Z), and
# dates in messages, Sheets and the assistant would shift by one day.
RECORD_COLUMNS = """id, source, file_name, supplier, tax_id, invoice_number,
    to_char(invoice_date, 'YYYY-MM-DD') AS invoice_date, subtotal, vat, total,
    method, status, reasons, approval_url, decided_by, decided_at"""

INSERT_RECORD = f"""
INSERT INTO invoicing.invoices
    (source, file_name, supplier, tax_id, invoice_number, invoice_date,
     subtotal, vat, total, method, status, reasons, approval_url, raw_result)
VALUES ($1, $2, $3, $4, $5, $6::date, $7::numeric, $8::numeric, $9::numeric,
        $10, $11, $12::jsonb, $13, $14::jsonb)
RETURNING {RECORD_COLUMNS};
"""

INSERT_PARAMS = ("={{ [$json.source, $json.file_name, $json.supplier, $json.tax_id, "
                 "$json.invoice_number, $json.invoice_date, $json.subtotal, $json.vat, $json.total, "
                 "$json.method, $json.status, JSON.stringify($json.reasons), $json.approval_url, "
                 "JSON.stringify($json.raw)] }}")

APPROVAL_MESSAGE = I18N_JS + r"""
const b = $json;
const links = $('Decide').item.json.links;
// With an https address (a server, PUBLIC_URL in .env) Telegram shows Approve and
// Reject as buttons under the message. Telegram refuses localhost addresses in
// buttons, so on a local install the links are written into the text instead.
const buttons = links.approve.startsWith('https://');
const text = [
  t('approval_title', { id: b.id }),
  `${t('label_supplier')}: ${b.supplier ?? '-'}`,
  `${t('label_invoice_no')}: ${b.invoice_number ?? '-'}`,
  `${t('label_date')}: ${b.invoice_date ? String(b.invoice_date).slice(0, 10) : '-'}`,
  `${t('label_total')}: ${b.total == null ? '-' : money(b.total)}`,
  '',
  t('approval_why'),
  ...b.reasons.map(r => `• ${r}`),
  ...(buttons ? [] : [
    '',
    `${t('approval_approve')}: ${links.approve}`,
    `${t('approval_reject')}: ${links.reject}`,
  ]),
].join('\n');

return { json: {
  ...b,
  chat_id: $('Prepare').item.json.settings.telegram_chat_id,
  text,
  approve_url: links.approve,
  reject_url: links.reject,
} };
"""

READ_DECISION = r"""
// The decision from the approval link. After a timeout there is no query and
// the record stays pending.
const decision = ($json.query || {}).decision;
const status = decision === 'approve' ? 'approved' : decision === 'reject' ? 'rejected' : '';
return { json: { id: $('Save record').item.json.id, status, decided_by: status ? 'approval link' : null } };
"""

# The column names must match the header row of the sheet (DEMO.md lists both languages).
SHEETS_ROW = I18N_JS + r"""
const b = $json;
return {
  json: {
    [t('col_record')]: b.id,
    [t('col_invoice_date')]: b.invoice_date ? String(b.invoice_date).slice(0, 10) : '',
    [t('col_supplier')]: b.supplier ?? '',
    [t('col_tax_id')]: b.tax_id ?? '',
    [t('col_invoice_no')]: b.invoice_number ?? '',
    [t('col_subtotal')]: b.subtotal ?? '',
    [t('col_vat')]: b.vat ?? '',
    [t('col_total')]: b.total ?? '',
    [t('col_status')]: b.status,
    [t('col_source')]: b.source ?? '',
  },
};
"""

DECISION_PAGE = (
    '=<!doctype html><html lang="__LANGUAGE__"><head><meta charset="utf-8">'
    '<meta name="viewport" content="width=device-width, initial-scale=1">'
    '<title>__T_decision_page_title__</title></head>'
    '<body style="font-family:system-ui,sans-serif;padding:2rem;max-width:32rem;margin:auto">'
    "<h2>__T_decision_invoice__ #{{ $json.id }} "
    "{{ $json.status === 'approved' ? '__T_decision_approved__' : '__T_decision_rejected__' }}</h2>"
    "<p>__T_decision_recorded__</p></body></html>"
)


def invoice_processing():
    nodes = [
        node("Invoice received", "n8n-nodes-base.webhook", 2, (0, 300), {
            "httpMethod": "POST", "path": "invoice", "authentication": "headerAuth",
            "responseMode": "responseNode", "options": {}},
            credentials=API_KEY, webhookId="invoice-processing-webhook",
            notes="Requests without the X-API-Key header are rejected (.env: INVOICE_API_KEY)."),
        code("Prepare", (220, 300), PREPARE),
        node("Extract fields", "n8n-nodes-base.httpRequest", 4.2, (440, 300), {
            "method": "POST",
            "url": "http://extractor:8000/extract",
            "sendBody": True,
            "contentType": "multipart-form-data",
            "bodyParameters": {"parameters": [
                {"parameterType": "formBinaryData", "name": "file", "inputDataFieldName": "document"},
                {"name": "doctype", "value": "={{ $json.settings.doc_type }}"},
                {"name": "profile", "value": "={{ $json.settings.profile }}"},
            ]},
            "options": {"timeout": 300000},
        }, retryOnFail=True, maxTries=2, waitBetweenTries=5000),
        code("Check", (660, 300), CHECK),
        sql("Supplier and duplicates", (880, 300), """
SELECT
    (SELECT name FROM invoicing.suppliers WHERE tax_id = $1::text) AS supplier,
    (SELECT count(*) FROM invoicing.invoices
      WHERE tax_id = $1::text AND invoice_number = $2::text AND status <> 'rejected')::int AS duplicates;
""", "={{ [$json.record.tax_id, $json.record.invoice_number] }}"),
        code("Decide", (1100, 300), DECIDE),
        sql("Save record", (1320, 300), INSERT_RECORD, INSERT_PARAMS),
        node("Respond", "n8n-nodes-base.respondToWebhook", 1.1, (1540, 300), {
            "respondWith": "json",
            "responseBody": "={{ { id: $json.id, status: $json.status, reasons: $json.reasons, "
                            "supplier: $json.supplier, invoice_number: $json.invoice_number, "
                            "total: $json.total, links: $('Decide').item.json.links } }}",
            "options": {}}),
        if_("Needs approval?", (1760, 300), "={{ $json.status }}", "equals", "pending_approval"),
        code("Approval message", (1980, 180), APPROVAL_MESSAGE),
        node("Send to Telegram", "n8n-nodes-base.telegram", 1.2, (2200, 180), {
            "chatId": "={{ $json.chat_id }}", "text": "={{ $json.text }}",
            # Approve / Reject buttons. Setup removes them when PUBLIC_URL is not
            # https (scripts/render-workflows.js); the links are then in the text.
            "replyMarkup": "inlineKeyboard",
            "inlineKeyboard": {"rows": [{"row": {"buttons": [
                {"text": "__T_approval_approve__",
                 "additionalFields": {"url": "={{ $json.approve_url }}"}},
                {"text": "__T_approval_reject__",
                 "additionalFields": {"url": "={{ $json.reject_url }}"}},
            ]}}]},
            "additionalFields": {"appendAttribution": False, "disable_web_page_preview": True}},
            credentials=TG, disabled=True,
            notes="Setup enables it when TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID are in .env."),
        node("Wait for decision", "n8n-nodes-base.wait", 1.1, (2420, 180), {
            "resume": "webhook", "httpMethod": "GET", "responseMode": "responseNode",
            "limitWaitTime": True, "limitType": "afterTimeInterval",
            "resumeAmount": 7, "resumeUnit": "days", "options": {}},
            webhookId="invoice-wait-for-decision"),
        code("Read decision", (2640, 180), READ_DECISION),
        if_("Decision made?", (2860, 180), "={{ $json.status }}", "notEmpty"),
        sql("Save decision", (3080, 100), f"""
UPDATE invoicing.invoices
   SET status = $2::text, decided_by = $3::text, decided_at = now()
 WHERE id = $1::bigint AND status = 'pending_approval'
RETURNING {RECORD_COLUMNS};
""", "={{ [$json.id, $json.status, $json.decided_by] }}"),
        node("Decision page", "n8n-nodes-base.respondToWebhook", 1.1, (3300, 100), {
            "respondWith": "text", "responseBody": DECISION_PAGE,
            "options": {"responseHeaders": {"entries": [
                {"name": "Content-Type", "value": "text/html; charset=utf-8"}]}}}),
        if_("Approved?", (3520, 100), "={{ $json.status }}", "equals", "approved"),
        code("Sheets row", (3740, 400), SHEETS_ROW),
        node("Write to Google Sheets", "n8n-nodes-base.googleSheets", 4.5, (3960, 400), {
            "operation": "append",
            "documentId": {"__rl": True, "mode": "url", "value": "__GOOGLE_SHEET_URL__"},
            "sheetName": {"__rl": True, "mode": "name", "value": "__T_sheet_tab__"},
            "columns": {"mappingMode": "autoMapInputData", "value": {}, "matchingColumns": [],
                        "schema": []},
            "options": {}},
            credentials=SHEETS, disabled=True,
            notes="setup.ps1 enables it when n8n has a Google Sheets credential and .env has "
                  "GOOGLE_SHEET_URL. The spreadsheet needs an 'Invoices' tab with a header row."),
    ]
    connections = connect(
        ("Invoice received", "Prepare"),
        ("Prepare", "Extract fields"),
        ("Extract fields", "Check"),
        ("Check", "Supplier and duplicates"),
        ("Supplier and duplicates", "Decide"),
        ("Decide", "Save record"),
        ("Save record", "Respond"),
        ("Respond", "Needs approval?"),
        ("Needs approval?", 0, "Approval message"),
        ("Needs approval?", 1, "Sheets row"),
        ("Approval message", "Send to Telegram"),
        ("Send to Telegram", "Wait for decision"),
        ("Wait for decision", "Read decision"),
        ("Read decision", "Decision made?"),
        ("Decision made?", 0, "Save decision"),
        ("Save decision", "Decision page"),
        ("Decision page", "Approved?"),
        ("Approved?", 0, "Sheets row"),
        ("Sheets row", "Write to Google Sheets"),
    )
    return workflow(INVOICE_ID, "01 Invoice processing", nodes, connections, error_workflow=ERROR_ID)


# --- 02 Gmail -> invoice processing --------------------------------------------

GMAIL_ATTACHMENTS = r"""
// Each attachment becomes its own document; only PDFs, XML and images.
const EXTENSIONS = /\.(pdf|xml|png|jpe?g|webp|tiff?)$/i;
const out = [];
for (const item of $input.all()) {
  const sender = item.json.from?.text || item.json.from?.value?.[0]?.address || '';
  for (const [key, file] of Object.entries(item.binary || {})) {
    if (!EXTENSIONS.test(file.fileName || '')) continue;
    out.push({ json: { source: 'gmail', sender, subject: item.json.subject || '' },
               binary: { document: file } });
  }
}
return out;
"""


def gmail():
    nodes = [
        node("New email", "n8n-nodes-base.gmailTrigger", 1.2, (0, 300), {
            "pollTimes": {"item": [{"mode": "everyMinute"}]},
            "simple": False,
            "filters": {"q": "has:attachment -in:chats", "readStatus": "unread"},
            "options": {"downloadAttachments": True, "dataPropertyAttachmentsPrefixName": "attachment_"}},
            credentials=GMAIL),
        code("Split attachments", (220, 300), GMAIL_ATTACHMENTS, per_item=False),
        node("Send to invoice processing", "n8n-nodes-base.httpRequest", 4.2, (440, 300), {
            "method": "POST",
            "url": "http://localhost:5678/webhook/invoice",
            "authentication": "genericCredentialType", "genericAuthType": "httpHeaderAuth",
            "sendBody": True,
            "contentType": "multipart-form-data",
            "bodyParameters": {"parameters": [
                {"parameterType": "formBinaryData", "name": "file", "inputDataFieldName": "document"},
                {"name": "source", "value": "gmail"},
            ]},
            "options": {"timeout": 300000}}, credentials=API_KEY),
    ]
    connections = connect(("New email", "Split attachments"),
                          ("Split attachments", "Send to invoice processing"))
    return workflow(GMAIL_ID, "02 Gmail attachments → invoice processing", nodes, connections,
                    error_workflow=ERROR_ID)


# --- 99 Error report -----------------------------------------------------------

ERROR_SUMMARY = I18N_JS + r"""
const e = $json.execution || {};
const message = e.error?.message || t('error_unknown');
const node = e.lastNodeExecuted || e.error?.node?.name || '';
const workflow = $json.workflow?.name || '';
return {
  json: {
    workflow, node, message, url: e.url || null,
    text: `${t('error_failed', { workflow })}\nNode: ${node}\n${message}${e.url ? `\n${e.url}` : ''}`,
    chat_id: '__TELEGRAM_CHAT_ID__',  // setup.ps1 fills it from .env
  },
};
"""


def error_report():
    nodes = [
        node("Error occurred", "n8n-nodes-base.errorTrigger", 1, (0, 300), {}),
        code("Error summary", (220, 300), ERROR_SUMMARY),
        sql("Save error", (440, 300), """
INSERT INTO invoicing.errors (workflow, node, message, execution_url)
VALUES ($1, $2, $3, $4) RETURNING id;
""", "={{ [$json.workflow, $json.node, $json.message, $json.url] }}"),
        node("Report to Telegram", "n8n-nodes-base.telegram", 1.2, (660, 300), {
            "chatId": "={{ $('Error summary').item.json.chat_id }}",
            "text": "={{ $('Error summary').item.json.text }}",
            "additionalFields": {"appendAttribution": False}},
            credentials=TG, disabled=True,
            notes="setup.ps1 enables it when TELEGRAM_BOT_TOKEN and TELEGRAM_CHAT_ID are in .env."),
    ]
    connections = connect(("Error occurred", "Error summary"), ("Error summary", "Save error"),
                          ("Save error", "Report to Telegram"))
    return workflow(ERROR_ID, "99 Error report", nodes, connections)


# --- 03 Invoice assistant (questions and answers) ------------------------------

SYSTEM_MESSAGE = """=You are the invoice assistant of the XYZ Market accounting team. Today's date is {{ $now.toFormat('yyyy-MM-dd') }}.

LANGUAGE (most important): Always answer in __LANGUAGE_NAME__, whatever language the question is in.

Your tools:
- invoice_totals: number of invoices and total amount per supplier and status. Use it for "how much", "total" and "how many invoices" questions.
- invoice_list: lists invoices one by one (number, date, amount, status, reasons). Use it to see specific invoices.
- ask_documents: contracts and company policies (payment terms, prices, approval authority, payment days, returns). Use this tool first for these topics.

Rules:
- Give figures and invoice details only from tool results; never guess or make them up.
- Statuses in the results: auto_approved (approved by the system) and approved (approved by a person) are both approved invoices; pending_approval is waiting, rejected is rejected. When asked about approved invoices, set the status filter to "approved".
- Turn phrases like "last month" or "this year" into a YYYY-MM-DD range based on today's date.
- Amounts are in Turkish lira (TL). Keep answers short. When information comes from a document, name the document.
- The company documents are in __DOCUMENTS_LANGUAGE_NAME__: always ask ask_documents in __DOCUMENTS_LANGUAGE_NAME__.
- If the tools find nothing, say so plainly."""

SUPPLIER = "$fromAI('supplier', 'Supplier name or part of it; empty for all suppliers', 'string', '')"
DATE_FROM = "$fromAI('date_from', 'Invoice date from, YYYY-MM-DD; empty for no limit', 'string', '')"
DATE_TO = "$fromAI('date_to', 'Invoice date to, YYYY-MM-DD; empty for no limit', 'string', '')"
# The model picks in business terms: "approved" covers both kinds of approval.
# With the raw statuses, the model filtered on only one of them.
STATUS = ("$fromAI('status', 'Only invoices in this status: approved (by the system or a person), "
          "pending_approval, rejected; empty for all', 'string', '')")
# An empty string becomes NULL through NULLIF: Postgres may evaluate both sides
# of an OR, and ''::date is an error.
FILTER = """
WHERE (NULLIF($1::text, '') IS NULL OR supplier ILIKE '%' || $1::text || '%')
  AND (NULLIF($2::text, '') IS NULL OR invoice_date >= NULLIF($2::text, '')::date)
  AND (NULLIF($3::text, '') IS NULL OR invoice_date <= NULLIF($3::text, '')::date)
  AND (NULLIF($4::text, '') IS NULL OR status = $4::text
       OR ($4::text = 'approved' AND status IN ('auto_approved', 'approved')))"""
FILTER_PARAMS = f"={{{{ [{SUPPLIER}, {DATE_FROM}, {DATE_TO}, {STATUS}] }}}}"

TELEGRAM_INPUT = r"""
const m = $json.message || {};
return { json: { chatInput: m.text || '', sessionId: `telegram-${m.chat?.id}`, chat_id: m.chat?.id } };
"""


def sql_tool(name, position, description, query):
    return node(name, "n8n-nodes-base.postgresTool", 2.5, position, {
        "descriptionType": "manual", "toolDescription": description,
        "operation": "executeQuery", "query": query.strip(),
        "options": {"queryReplacement": FILTER_PARAMS}}, credentials=PG)


def assistant():
    nodes = [
        node("Chat", "@n8n/n8n-nodes-langchain.chatTrigger", 1.5, (0, 200), {
            "public": True, "mode": "hostedChat", "authentication": "basicAuth",
            "options": {"title": "__T_chat_title__", "subtitle": "__T_chat_subtitle__",
                        "inputPlaceholder": "__T_chat_placeholder__", "responseMode": "lastNode"}},
            credentials=CHAT_LOGIN, webhookId="invoice-assistant",
            notes="The browser asks for a username and password (.env: ASSISTANT_USER, ASSISTANT_PASSWORD)."),
        node("Telegram message", "n8n-nodes-base.telegramTrigger", 1.2, (0, 420), {
            "updates": ["message"], "additionalFields": {}},
            credentials=TG, disabled=True, webhookId="invoice-assistant-telegram",
            notes="Enable by hand; needs an HTTPS PUBLIC_URL. Messages to the bot reach the assistant."),
        code("Telegram input", (220, 420), TELEGRAM_INPUT),
        node("Assistant", "@n8n/n8n-nodes-langchain.agent", 3.1, (480, 300), {
            "promptType": "define", "text": "={{ $json.chatInput }}",
            "options": {"systemMessage": SYSTEM_MESSAGE, "maxIterations": 6, "enableStreaming": False}}),
        node("Model", "@n8n/n8n-nodes-langchain.lmChatOllama", 1, (300, 560), {
            # qwen3.5:4b with a thread count suited to the machine; setup.ps1 creates it.
            "model": "qwen3.5-assistant",
            "options": {"think": False, "temperature": 0.1, "numCtx": 8192, "keepAlive": "30m"}},
            credentials=OLLAMA,
            notes="Can be replaced with an OpenAI Chat Model node for faster, more accurate answers (README)."),
        node("Chat memory", "@n8n/n8n-nodes-langchain.memoryPostgresChat", 1.4, (460, 560), {
            "sessionIdType": "customKey", "sessionKey": "={{ $json.sessionId }}",
            "tableName": "assistant_chats", "contextWindowLength": 6}, credentials=PG),
        sql_tool("invoice_totals", (620, 560),
                 "Number of invoices and total amount (TL) per supplier and status. All filters are optional.",
                 f"""
SELECT supplier, status, count(*)::int AS invoices, sum(total) AS total_tl
  FROM invoicing.invoices{FILTER}
 GROUP BY supplier, status
 ORDER BY supplier, status;"""),
        sql_tool("invoice_list", (780, 560),
                 "Lists invoices one by one (newest 20). All filters are optional.",
                 f"""
SELECT id, supplier, invoice_number, to_char(invoice_date, 'YYYY-MM-DD') AS invoice_date,
       total AS total_tl, status, reasons
  FROM invoicing.invoices{FILTER}
 ORDER BY invoice_date DESC NULLS LAST, id DESC
 LIMIT 20;"""),
        node("ask_documents", "n8n-nodes-base.httpRequestTool", 4.2, (940, 560), {
            "toolDescription": "Asks the company documents (supplier contracts, payment and approval "
                               "policy) a question; returns an answer with sources.",
            "method": "POST", "url": "http://rag:8000/chat",
            "sendBody": True, "contentType": "json", "specifyBody": "json",
            # The question is in the documents' language for the best matches; the
            # RAG service is told the answer language, so the small model never has
            # to translate (it passed document answers through untranslated).
            "jsonBody": "={{ JSON.stringify({ question: $fromAI('question', 'The question for the "
                        "documents, as a full sentence in __DOCUMENTS_LANGUAGE_NAME__', 'string') + "
                        "'__T_rag_answer_instruction__' }) }}",
            "options": {"timeout": 300000}}),
        if_("From Telegram?", (840, 300), "={{ $('Telegram input').isExecuted }}", "true",
            None, type_="boolean"),
        node("Reply on Telegram", "n8n-nodes-base.telegram", 1.2, (1060, 220), {
            "chatId": "={{ $('Telegram input').item.json.chat_id }}", "text": "={{ $json.output }}",
            "additionalFields": {"appendAttribution": False}},
            credentials=TG, disabled=True, notes="Enable together with the Telegram message node."),
    ]
    connections = connect(
        ("Chat", "Assistant"),
        ("Telegram message", "Telegram input"),
        ("Telegram input", "Assistant"),
        ("Assistant", "From Telegram?"),
        ("From Telegram?", 0, "Reply on Telegram"),
    )
    for source, kind in [("Model", "ai_languageModel"), ("Chat memory", "ai_memory"),
                         ("invoice_totals", "ai_tool"), ("invoice_list", "ai_tool"),
                         ("ask_documents", "ai_tool")]:
        connections[source] = {kind: [[{"node": "Assistant", "type": kind, "index": 0}]]}
    return workflow(ASSISTANT_ID, "03 Invoice assistant", nodes, connections, error_workflow=ERROR_ID)


def main():
    OUT.mkdir(exist_ok=True)
    for old in OUT.glob("*.json"):
        old.unlink()
    for name, wf in [("01-invoice-processing", invoice_processing()), ("02-gmail-invoices", gmail()),
                     ("03-invoice-assistant", assistant()), ("99-error-report", error_report())]:
        path = OUT / f"{name}.json"
        path.write_text(json.dumps(wf, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        print(f"written: {path.relative_to(OUT.parent)}")


if __name__ == "__main__":
    main()

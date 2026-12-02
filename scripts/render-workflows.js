// Fills workflows/*.json in for this installation; setup.ps1 runs it inside the n8n container.
//
//   node render-workflows.js <input folder> <output folder> <credentials.json> <messages.json>
//
// - Replaces the __TELEGRAM_CHAT_ID__ and __GOOGLE_SHEET_URL__ placeholders with
//   the TELEGRAM_CHAT_ID and GOOGLE_SHEET_URL environment variables.
// - Fills in the texts people read in the language set by LANGUAGE (en, tr):
//   __MESSAGES__ becomes the whole messages object for Code nodes, __T_<key>__ a
//   single text, and __LANGUAGE_NAME__ / __DOCUMENTS_LANGUAGE_NAME__ the language
//   names the assistant is told (DOCUMENTS_LANGUAGE is the company documents' language).
// - Links nodes to the credentials that exist in n8n: the one with the same id,
//   otherwise the first of the same type. Google accounts are connected in the
//   n8n editor and get random ids; this keeps them linked when setup runs again.
// - Enables the integration nodes that ship disabled once everything they need exists.
// - Keeps the Telegram Approve/Reject buttons only when PUBLIC_URL is https.
// - Prints the optional workflows that can be published on the last line (READY=...).

const fs = require('fs');
const path = require('path');

const [input, output, credentialsFile, messagesFile] = process.argv.slice(2);
const credentials = JSON.parse(fs.readFileSync(credentialsFile, 'utf8'));
const catalogue = JSON.parse(fs.readFileSync(messagesFile, 'utf8'));

function language(variable, fallback) {
  const code = (process.env[variable] || fallback).trim().toLowerCase();
  if (!catalogue[code]) {
    console.error(`${variable}=${code} is not supported; use one of: ${Object.keys(catalogue).join(', ')}`);
    process.exit(2);
  }
  return code;
}
const lang = language('LANGUAGE', 'en');
const documentsLang = language('DOCUMENTS_LANGUAGE', 'tr');
const messages = catalogue[lang];

const values = {
  __TELEGRAM_CHAT_ID__: (process.env.TELEGRAM_CHAT_ID || '').trim(),
  __GOOGLE_SHEET_URL__: (process.env.GOOGLE_SHEET_URL || '').trim(),
  __LANGUAGE__: lang,
  __LANGUAGE_NAME__: messages.language_name,
  __DOCUMENTS_LANGUAGE_NAME__: catalogue[documentsLang].language_name,
  __MESSAGES__: JSON.stringify(messages),
};
for (const [key, text] of Object.entries(messages)) values[`__T_${key}__`] = text;

// Node name -> what it needs to be enabled.
const ENABLE = {
  'Send to Telegram': { credential: 'telegramApi', value: '__TELEGRAM_CHAT_ID__' },
  'Report to Telegram': { credential: 'telegramApi', value: '__TELEGRAM_CHAT_ID__' },
  'Write to Google Sheets': { credential: 'googleSheetsOAuth2Api', value: '__GOOGLE_SHEET_URL__' },
};
// Workflows that are published only when their credential exists.
const OPTIONAL = { GmailInvoices002: 'gmailOAuth2' };
// Telegram only accepts buttons with a public address; on localhost the
// approval links stay in the message text (the Approval message node).
const BUTTONS = /^https:\/\//i.test((process.env.PUBLIC_URL || '').trim());

function link(type, current) {
  const same = credentials.find((c) => c.id === current.id && c.type === type);
  const any = credentials.find((c) => c.type === type);
  const found = same || any;
  return found ? { id: found.id, name: found.name } : null;
}

fs.mkdirSync(output, { recursive: true });
const ready = [];
const report = [];

for (const file of fs.readdirSync(input).filter((f) => f.endsWith('.json'))) {
  let text = fs.readFileSync(path.join(input, file), 'utf8');
  for (const [placeholder, value] of Object.entries(values)) {
    // Part of a JSON string: the value may need escaping.
    text = text.split(placeholder).join(JSON.stringify(value).slice(1, -1));
  }
  const left = text.match(/__(T_[a-z_ ]+|[A-Z_]+)__/);
  if (left) {
    console.error(`${file}: no value for ${left[0]}`);
    process.exit(3);
  }
  const workflow = JSON.parse(text);

  for (const node of workflow.nodes) {
    for (const [type, current] of Object.entries(node.credentials || {})) {
      const found = link(type, current);
      if (found) node.credentials[type] = found;
    }
    const rule = ENABLE[node.name];
    if (rule) {
      const ok = Boolean(link(rule.credential, {}) && values[rule.value]);
      if (ok) delete node.disabled;
      report.push(`${workflow.name} / ${node.name}: ${ok ? 'on' : 'off'}`);
    }
    if (node.parameters && node.parameters.replyMarkup === 'inlineKeyboard') {
      if (!BUTTONS) {
        delete node.parameters.replyMarkup;
        delete node.parameters.inlineKeyboard;
      }
      report.push(`${workflow.name} / ${node.name} buttons: ${BUTTONS ? 'on' : 'off (needs an https PUBLIC_URL)'}`);
    }
  }

  const needs = OPTIONAL[workflow.id];
  if (needs && credentials.some((c) => c.type === needs)) ready.push(workflow.id);

  fs.writeFileSync(path.join(output, file), JSON.stringify(workflow, null, 2));
}

console.log(`Language: ${messages.language_name} (documents: ${catalogue[documentsLang].language_name})`);
for (const line of report) console.log(line);
console.log(`READY=${ready.join(',')}`);

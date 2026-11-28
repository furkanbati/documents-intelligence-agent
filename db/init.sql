-- Invoice records. n8n keeps its own tables in the public schema; these are separate.

CREATE SCHEMA IF NOT EXISTS invoicing;

-- Approved suppliers. An invoice from a tax ID not on this list needs approval.
CREATE TABLE invoicing.suppliers (
    tax_id      TEXT PRIMARY KEY,
    name        TEXT NOT NULL,
    added_at    TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- One row per processed invoice. Statuses:
--   auto_approved     every check passed, nobody looked at it
--   pending_approval  a check failed, an approval link was sent
--   approved / rejected  a person decided
CREATE TABLE invoicing.invoices (
    id              BIGSERIAL PRIMARY KEY,
    received_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    source          TEXT,           -- webhook, gmail, telegram ...
    file_name       TEXT,
    supplier        TEXT,
    tax_id          TEXT,
    invoice_number  TEXT,
    invoice_date    DATE,
    subtotal        NUMERIC(14, 2),
    vat             NUMERIC(14, 2),
    total           NUMERIC(14, 2),
    method          TEXT,           -- the extractor engine that read it (e2, e3, e5, xml ...)
    status          TEXT NOT NULL,
    reasons         JSONB NOT NULL DEFAULT '[]',
    approval_url    TEXT,
    decided_by      TEXT,
    decided_at      TIMESTAMPTZ,
    raw_result      JSONB,
    CONSTRAINT valid_status CHECK (
        status IN ('auto_approved', 'pending_approval', 'approved', 'rejected'))
);

CREATE INDEX invoices_duplicates ON invoicing.invoices (tax_id, invoice_number);
CREATE INDEX invoices_status ON invoicing.invoices (status);

-- Written by the error report workflow.
CREATE TABLE invoicing.errors (
    id             BIGSERIAL PRIMARY KEY,
    occurred_at    TIMESTAMPTZ NOT NULL DEFAULT now(),
    workflow       TEXT,
    node           TEXT,
    message        TEXT,
    execution_url  TEXT
);

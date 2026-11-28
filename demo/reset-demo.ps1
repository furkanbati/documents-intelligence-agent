# Puts the system into the same clean state before a demo recording. Run it before every take.
#
#   powershell -ExecutionPolicy Bypass -File .\demo\reset-demo.ps1
#
# - Deletes the invoice records, errors and the assistant's chat history.
# - Cancels old executions that wait for approval, so old approval links do nothing.
# - Sets up the supplier list: ABC Gida is registered, Deniz Ambalaj is NOT.
# - Adds history for the assistant: 6 invoices approved in October-November 2026.
#
# It does not clear the Google Sheet: delete the old rows by hand and keep the header.
#
# All companies, tax IDs and amounts are made up.

$ErrorActionPreference = 'Stop'
Set-Location (Split-Path $PSScriptRoot)

# Windows PowerShell 5.1 sends text piped to a program as ASCII, so Turkish
# letters in the supplier names would be stored as '?'. Use UTF-8 for the pipe.
$OutputEncoding = New-Object System.Text.UTF8Encoding $false
[Console]::OutputEncoding = $OutputEncoding

# The seeded reason is written in the language set in .env (LANGUAGE, default en),
# like the reasons the workflow writes. -cmatch: see setup.ps1.
$language = 'en'
foreach ($line in Get-Content .env -Encoding utf8) {
    if ($line -cmatch '^\s*LANGUAGE=\s*(\S+)') { $language = $Matches[1].ToLower() }
}
$limitReason = @{
    en = 'Total 15,000.00 TL is over the auto-approval limit (10,000.00 TL)'
    tr = 'Toplam 15.000,00 TL, otomatik onay limitini (10.000,00 TL) aşıyor'
}[$language]
if (-not $limitReason) { throw "LANGUAGE=$language is not supported (en, tr)" }

$sql = @'
BEGIN;

-- Old invoice executions waiting for approval: their links no longer change anything.
UPDATE public.execution_entity
   SET status = 'canceled', "waitTill" = NULL, "stoppedAt" = now()
 WHERE status = 'waiting' AND "workflowId" = 'InvoiceProcess01';

TRUNCATE invoicing.invoices, invoicing.errors, invoicing.suppliers RESTART IDENTITY;

DO $$ BEGIN
  IF to_regclass('public.assistant_chats') IS NOT NULL THEN
    TRUNCATE public.assistant_chats RESTART IDENTITY;
  END IF;
END $$;

INSERT INTO invoicing.suppliers (tax_id, name) VALUES
  ('1234567890', 'ABC Gıda Sanayi ve Ticaret A.Ş.'),
  ('2345678901', 'Ege Temizlik Ürünleri A.Ş.'),
  ('3456789012', 'Anadolu Lojistik Ltd. Şti.');

INSERT INTO invoicing.invoices
  (received_at, source, file_name, supplier, tax_id, invoice_number, invoice_date,
   subtotal, vat, total, method, status, reasons, decided_by, decided_at)
VALUES
  ('2026-10-08 09:14+03', 'gmail', 'ABC2026000297715.pdf', 'ABC Gıda Sanayi ve Ticaret A.Ş.', '1234567890',
   'ABC2026000297715', '2026-10-08', 4250, 850, 5100, 'e5', 'auto_approved', '[]', NULL, NULL),
  ('2026-10-15 11:02+03', 'gmail', 'EGE2026000088412.pdf', 'Ege Temizlik Ürünleri A.Ş.', '2345678901',
   'EGE2026000088412', '2026-10-15', 2150, 430, 2580, 'e5', 'auto_approved', '[]', NULL, NULL),
  ('2026-10-27 16:40+03', 'gmail', 'ABC2026000305248.pdf', 'ABC Gıda Sanayi ve Ticaret A.Ş.', '1234567890',
   'ABC2026000305248', '2026-10-27', 6000, 1200, 7200, 'e5', 'auto_approved', '[]', NULL, NULL),
  ('2026-11-03 10:21+03', 'gmail', 'ANL2026000156390.pdf', 'Anadolu Lojistik Ltd. Şti.', '3456789012',
   'ANL2026000156390', '2026-11-03', 12500, 2500, 15000, 'e5', 'approved',
   jsonb_build_array('__LIMIT_REASON__'), 'approval link', '2026-11-03 14:05+03'),
  ('2026-11-12 08:57+03', 'gmail', 'ABC2026000311907.pdf', 'ABC Gıda Sanayi ve Ticaret A.Ş.', '1234567890',
   'ABC2026000311907', '2026-11-12', 5500, 1100, 6600, 'e5', 'auto_approved', '[]', NULL, NULL),
  ('2026-11-18 13:33+03', 'gmail', 'EGE2026000091276.pdf', 'Ege Temizlik Ürünleri A.Ş.', '2345678901',
   'EGE2026000091276', '2026-11-18', 1875, 375, 2250, 'e5', 'auto_approved', '[]', NULL, NULL);

COMMIT;
'@

$sql = $sql.Replace('__LIMIT_REASON__', $limitReason)
$sql | docker compose exec -T postgres psql -U automation -d automation -v ON_ERROR_STOP=1 -q
if ($LASTEXITCODE -ne 0) { throw 'Could not prepare the demo data (are the services running? docker compose ps)' }

docker compose exec -T postgres psql -U automation -d automation -c "SELECT id, supplier, invoice_number, invoice_date, total, status FROM invoicing.invoices ORDER BY id"

Write-Host ''
Write-Host 'Demo ready. Invoices to send during the recording: demo\invoices\'
Write-Host '  1-abc-gida-auto-approved.pdf       -> approved automatically, row in Sheets'
Write-Host '  2-deniz-ambalaj-needs-approval.pdf -> approval request on Telegram (supplier not registered)'
Write-Host '  3-abc-gida-over-limit.pdf          -> approval request on Telegram (over 10,000 TL)'
Write-Host 'Remember to delete the old rows in the Google Sheet.'

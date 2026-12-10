-- The tax documents of a ledger's owner: CFDI (invoices, payroll, payment receipts) and
-- CFDI de retenciones (interest, dividends, rent). The XML of each is in the bucket, and
-- these rows hold what the pages add up. Money is an integer of millionths of the
-- document's currency.

-- Whose documents a ledger takes: the RFC is the issuer or the receiver of each one.
ALTER TABLE ledgers ADD COLUMN rfc TEXT;

CREATE TABLE cfdis (
  ledger_id TEXT NOT NULL REFERENCES ledgers (id),
  uuid TEXT NOT NULL, -- the folio fiscal, in lower case
  kind TEXT NOT NULL CHECK (kind IN ('cfdi', 'retencion')),
  direction TEXT NOT NULL CHECK (direction IN ('emitido', 'recibido')),
  -- A cfdi: I (ingreso), E (egreso), P (pago), N (nómina), T (traslado).
  -- A retención: its CveRetenc (16 is interest, 14 dividends).
  type TEXT NOT NULL,
  -- The tax year: of the pay date for payroll, the stated one for a retención, else of the issue date.
  year INTEGER NOT NULL,
  issued_at TEXT NOT NULL, -- local time of the issuer, as the document gives it
  paid_on TEXT, -- payroll: FechaPago
  issuer_rfc TEXT NOT NULL,
  issuer_name TEXT,
  receiver_rfc TEXT NOT NULL,
  receiver_name TEXT,
  currency TEXT NOT NULL DEFAULT 'MXN',
  rate TEXT NOT NULL DEFAULT '1', -- pesos for one unit of the currency, a decimal as text
  subtotal INTEGER NOT NULL DEFAULT 0,
  discount INTEGER NOT NULL DEFAULT 0,
  total INTEGER NOT NULL DEFAULT 0, -- a retención: the amount of the operation
  taxed INTEGER, -- payroll and retenciones: the part that pays tax
  exempt INTEGER,
  tax INTEGER NOT NULL DEFAULT 0, -- the taxes charged on top (IVA, IEPS)
  isr_withheld INTEGER NOT NULL DEFAULT 0,
  iva_withheld INTEGER NOT NULL DEFAULT 0,
  payment_form TEXT, -- FormaPago: 01 cash, 03 transfer, 04 credit card, 28 debit card
  payment_method TEXT, -- PUE (paid at once) or PPD (paid later)
  use TEXT, -- UsoCFDI: D01 to D10 are the personal deductions
  status TEXT NOT NULL DEFAULT 'vigente' CHECK (status IN ('vigente', 'cancelado')),
  created_at TEXT NOT NULL,
  PRIMARY KEY (ledger_id, uuid)
);

-- The lines of a document. `kind` says what a line is:
--   concepto     an item of an invoice: code is ClaveProdServ, sku is NoIdentificacion
--   percepcion   payroll income: code is TipoPercepcion, taxed is its taxed part
--   deduccion    a payroll deduction: code is TipoDeduccion (001 IMSS, 002 ISR)
--   otro_pago    another payroll payment: code is TipoOtroPago
--   interes      the interest of a retención: amount is nominal, taxed is real
--   perdida      the loss that the interest of a retención states
CREATE TABLE cfdi_lines (
  ledger_id TEXT NOT NULL,
  uuid TEXT NOT NULL,
  position INTEGER NOT NULL,
  kind TEXT NOT NULL,
  code TEXT,
  description TEXT,
  sku TEXT,
  quantity TEXT,
  amount INTEGER NOT NULL DEFAULT 0,
  discount INTEGER NOT NULL DEFAULT 0,
  taxed INTEGER,
  PRIMARY KEY (ledger_id, uuid, position),
  FOREIGN KEY (ledger_id, uuid) REFERENCES cfdis (ledger_id, uuid) ON DELETE CASCADE
);

---
paths:
  - "lib/converters/cetes_directo.rb"
  - "lib/pipeline.rb"
  - "prompts/cetes/**/*"
  - "test/converters/cetes_directo*_test.rb"
---

# CetesDirecto

The CetesDirecto pipeline keeps lots. Each security has a FIFO sub-account and a commodity of the same name (`<account>:CETES-280412`). The cash is in `<account>:Cash`. Its `counterpart_account` and the BBVA rule for NAFIN transfers both point at `Assets:Transfers` (see Transfers). Each month ends with a price for each holding and a balance on the cash and on each holding, so a wrong row fails the check instead of hiding in a plug.

These behaviors are on purpose:

- A coupon row (PAGINTCU) prints `PESOS PESOS`. The ISR row with the same folio names the bond, so the converter joins the rows of one folio into one transaction.
- A maturity (AMORTIZACION) sells the lots at the amount paid, and the difference with cost goes to `interest_account`. The statement counts it the same way, so the interest of a year equals "Intereses acumulados del ejercicio".
- A BONDDIA sale (VTASI) books its difference with cost to `gains_account`. The income statement shows only realized income. A change in market value shows on the balance sheet, as "Ganancias no realizadas".
- "Total de efectivo" and "Saldo final" can differ by one centavo, and the next statement starts from "Total de efectivo". A "Redondeo" entry closes the gap.
- `validate!` repeats the reconciliation of the statement: each row has a known type, the movements take each security from its opening titles to its closing titles, and they take the cash from "Saldo inicial" to "Saldo final". A failure stops the job while the PDF is still there for a retry.
- The converter writes the Cetes side of a transfer, and the BBVA statement has the other side. Both post to `Assets:Transfers`, so both stay. Before November 2026 the person deleted one, because both sides pointed at each other and the cash balance of that month failed.
- The first statement of an account needs an opening entry with the lots, because the opening table prints no cost. Until December 2025, "Precio ponderado" of a coupon bond included accrued interest. From January 2026, it is the purchase cost.

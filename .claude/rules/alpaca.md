---
paths:
  - "lib/converters/alpaca.rb"
  - "lib/converters/alpaca/**/*"
  - "lib/pipeline.rb"
  - "prompts/alpaca/**/*"
  - "prompts/plata/**/*"
  - "test/converters/alpaca*_test.rb"
  - "test/converters/alpaca/**/*"
---

# Alpaca

The Alpaca pipeline reads the statements of the custodian, never the advisor PDF. `Alpaca::Entry` joins the four tables of the statement into one stream. Its sort keeps the printed order, because a reversal and the rows of a corporate action must stay together. `Alpaca::CorporateAction` handles splits and spinoffs, which keep the cost basis. The removed total wins, because Alpaca rounds the price on the added side. The sign of `quantity` separates removals from additions.

These behaviors are on purpose:

- The pipeline skips `High-Yield Cash Sweep` rows, because they count the cash twice.
- `Journal Entry(Cash)` rows go to `Expenses:FIXME` for a hand edit. Their descriptions are UUIDs, so no rule can match one twice.
- Each statement asserts a closing `balance` for the cash and for each holding. The one gap is a position that is closed during the month.
- The `alpaca` prompt copies `entry_type` as printed. The payee is `payee` from the account block, or Alpaca. So an unknown type gets to the converter and shows as a FIXME.

`Alpaca::Positions` opens the commodity accounts with `"FIFO"` at the start of the period, and closes them from `closing - moved`. Beancount rejects `"AVERAGE"`, and it ignores `booking:` as indented metadata. Do not also declare these accounts in `account_opens`. If a position comes back after a close in an earlier month, `bean-check` finds a collision. To repair it, delete the earlier `close` and the later `open`.

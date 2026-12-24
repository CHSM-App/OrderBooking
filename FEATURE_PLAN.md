# RetailPulse: plan to bring over Billing features, plus distribution features

## Context

RetailPulse (`D:\VengurlaTech\RetailPulse`) is the distribution app. Today it does field order booking, GPS attendance and visits. Its order life is only Pending → Delivered, and it has no GST, invoices, payments, outstanding, returns or stock.

Billing Software (`D:\VengurlaTech\billing_software\current`, "Vittam") already solved these problems for retail on the same stack: Node/Express + MSSQL + Flutter, with the same `MASTER_PROMPT.md`.

This plan brings the 40 features from the earlier list into RetailPulse, followed by the distribution-only features.

**Decisions already taken**
- **GST and stock are optional.** Each is a company switch, **off by default**. Turning a switch off hides that feature everywhere and changes nothing for existing companies.
- **Invoicing is also a switch.** With it off, today's Pending → Delivered flow stays exactly as it is.
- **Paper sizes:** invoices and the other documents print on **A4 and A5**. Thermal paper (58/80 mm) comes later, in Phase 7.
- **Who invoices:** the admin or office converts orders to invoices. **SOs and ASMs can also invoice at the shop (van sale), offline included**, using their own number series.
- **Admins in Field work count as field staff.** An admin working through Field work acts as their role-1 field account (`requireField`, migration 014). Wherever this plan says "SOs and ASMs" for a field action (van sales, collecting payments, returns, targets), it includes them. Their van series uses the field account's `emp_id`.
- **Product units are back.** The app had dropped units (`product_subitems`): a product was a name plus `quantity_per_box`, with the price typed per order. Prices, MRP, barcodes, stock and price lists in this plan all hang on units, so Phase 1 starts by restoring them (Phase 1, part A). A product saved without units still works as one line priced by hand (`sub_item_id` null).
- **Scope:** the distribution-only features (beat plan, targets, schemes, dispatch) are the last phase.

**How reuse works.** The two codebases use different keys (UUID `business_id` vs `company_id` NVARCHAR) and different Flutter structure. So we port **logic modules and migration designs** from Billing, not whole files. These pure helpers can be lifted almost verbatim:
- `billing/backend/src/money.js` (`computeRoundOff`, `netUnitPrice`)
- `vendorBillMath.js` (`gstSplit`, `gstHalves`, `computeTotals`)
- `gstReports.js` (`STATES`, `gstinValid`, `classify`, `buildHsn`, `buildDocs`, `buildPack`)
- `billNumber.js` (`BILL_SEQ_SQL`)
- `stockLedger.js`
- `invoiceHtml.js` (`renderInvoice`, `amountToWords`)
- `frontend/lib/services/gst_split.dart`
- `frontend/lib/services/invoice_pdf.dart`

---

## Ground rules (apply to every phase)

1. **Migrations.** Number them from `015_…` in `RetailPulse/backend/db/migrations/`.
   - Each file has a `_rollback.sql`, is guarded with `IF NOT EXISTS` / `COL_LENGTH`, and holds one change, as `backend/README.md` requires.
   - New tables use UTC `DATETIME2`. Business dates (invoice date, receipt date) use `DATE` in IST.
   - Every table has `company_id` with a foreign key to `order_book.company`, and every query filters on the `company_id` from the token.
2. **One money engine.** It lives in `backend/src/lib/money.js` (extended), with a line-for-line Dart mirror in `frontend/lib/core/money.dart`. Each file has a comment pointing at the other.
   - All arithmetic is in **integer paise**.
   - The server always recomputes and ignores totals sent by the client. This rule already exists in `services/orders.js`.
3. **Offline writes are idempotent.** This covers orders, shops, van-sale invoices, receipts and credit notes.
   - Each carries a client UUID (`v.clientId`) and has a unique index on `(company_id, client_*_id)`.
   - A replay returns 200 with the existing row. This follows the existing pattern in `services/orders.js` `findByClientId` and migration 005/012.
4. **Every id from the client is checked against the caller's company.** Use `services/scope.js` (`assertOwned`, `assertShopFor`) and add new tables to its `TABLES` allowlist.
5. **Audit events.** Add each new event to `src/lib/audit.js` `EVENTS` **and** to the `CK_audit_logs_event_type` check constraint in the same migration.
6. **Old app versions keep working.** New request fields are optional with safe defaults: `loose_qty` = 0, no discount, tax taken from the catalogue. The backend ships first. The app can then be released normally, with no forced update until van sales goes live.
7. **App's offline database.** Each phase that adds cached fields bumps `frontend/lib/data/DB/app_database.dart` `version` (10 before this plan; Phase 0 made it 11) and adds the matching `ALTER TABLE` in `onUpgrade`.
8. **App code layout.** Each app feature follows RetailPulse's existing layers: `domain/models` → `data/repositories` (+ `data/api/api_service.dart` retrofit) → `domain/usecase` → `presentation/viewModels` → `screens/`. Use Riverpod providers in `presentation/providers/*`.
9. **API contract.** Keep `docs/openapi.yaml` in step with every new endpoint.

---

## Company switches (Phase 0 adds them; later phases read them)

| Column on `order_book.company` | Default | Rule |
|---|---|---|
| `gst_enabled` BIT | 0 | Can be turned on only with a valid GSTIN. `state_code` is taken from the GSTIN's first two digits (port `gstinValid`, `STATES`). Turning it off later keeps tax on old invoices, because each invoice stores `gst_applied`. |
| `invoicing_enabled` BIT | 0 | Off means today's flow. On means an order must be invoiced before it can be marked delivered. |
| `van_sales_enabled` BIT | 0 | Needs invoicing on. SOs and ASMs may invoice at the shop. |
| `inventory_enabled` BIT | 0 | Stock moves only for product units whose `stock_qty IS NOT NULL` (the Billing pattern). Turning it off keeps the data but stops stock from moving. |
| `batch_tracking_enabled` BIT | 0 | Needs inventory on. |
| `round_off_enabled` BIT | 0 | Uses `computeRoundOff` from Billing. |
| `staff_can_edit_price` BIT | 1 | Today's behaviour. 0 means the server uses the list price and ignores the SO's typed price and discounts (Billing mig 076). |
| `invoice_prefix` NVARCHAR(6) | 'INV' | GST rule 46 allows **at most 16 characters** in an invoice number. |
| `print_settings` NVARCHAR(MAX) JSON | NULL | Shape defined in one place, `src/lib/printSettings.js`, ported from Billing's `billSettings.js`. NULL means the defaults. |
| `ta_rate_per_km` DECIMAL(6,2) | NULL | Travel-allowance rate for Phase 6. |

---

## Phase 0: Company profile and settings (size S)

**Migrations**
- `015_company_settings`: the switches above, plus:
  - widen `company_name` to NVARCHAR(100) and `address` to NVARCHAR(250)
  - add `state_code CHAR(2)`, `phone`, `email`, `fssai_no`, `logo_url`, `upi_id`
- `016_shop_billing_fields` on `dbo.shop_details`:
  - widen `address` to 250
  - add `gstin NVARCHAR(15)`, `state_code CHAR(2)`, `pincode`
  - add `price_list_id INT NULL` (its foreign key is added in 018)
  - add `credit_limit DECIMAL(12,2) NULL`, `opening_balance DECIMAL(12,2) NOT NULL DEFAULT 0` and `opening_balance_date DATE`

**Backend**
- `src/routes/settings.js` + `src/services/settings.js`:
  - `GET /api/settings`: every role can read it. The app caches it for offline use.
  - `PUT /api/settings`: the company **owner** only (managers can read it), like the company details in `PUT /api/admins/me`. It enforces the dependency rules in the switch table above; they are also CHECK constraints in migration 015.
  - `PUT /api/settings/logo`: uses `lib/uploads.js` with a new `logos` folder.
- `src/lib/gst.js`:
  - `STATES` and `gstinValid` ported from Billing's `gstReports.js`
  - `isInterState(companyState, shopState)`
- `src/lib/printSettings.js`, ported from `billSettings.js`. Its flags:
  - `default_paper: 'a4'|'a5'`, `show_logo`, `show_bank`, `show_upi_qr`, `show_hsn_summary`, `show_mrp`, `show_signature`, `show_terms`
  - `terms_text`, and `bank {account_name, account_no, bank_name, branch, ifsc}`
  - Billing's validation regexes for IFSC, account number and UPI
- `routes/shops.js`: accept the new shop fields. Validate the GSTIN and take `state_code` from it.
- Raise the `max: 50` limits on `company_name` and `address` to match the wider columns, in `routes/auth.js` (register) and `routes/admins.js` (`PUT /me`).
- `PUT /api/shops/:id` (admin): edit a shop's details and billing fields. There was no shop edit before, and existing shops need a GSTIN, credit limit and opening balance added later. Employees still set only GSTIN and pincode, when adding a shop.
- While GST is on, `PUT /api/admins/me` leaves the company GSTIN alone: settings owns it (checksum, state code).
- The app's offline `shops` table gains `gstin` and `pincode` (DB v11), so a shop added offline keeps them until sync. The app checks the GSTIN checksum too (Dart mirror of `gstinValid`), so a typo can't leave a shop stuck in the queue.

**App**
- New `screens/admin_screen/company_settings_screen.dart`, reached from `admin_profilescreen.dart`. Sections:
  - Business details
  - GST
  - Invoicing (prefix, van sales, round-off)
  - Stock (inventory, batches)
  - Pricing (staff can edit price)
  - Print (default A4/A5, flags, terms, bank, UPI, logo)
- The shop add/edit forms (`add_shop_screen.dart`, `admin_shopDetails.dart`) gain GSTIN, state, pincode, credit limit and opening balance. GSTIN is shown only when GST is on.
- A `settingsProvider` caches `GET /api/settings` in shared_preferences. Every screen reads its switches from it.

**Tests:** a unit test for the GSTIN check and state-code extraction; an integration test for `PUT /api/settings` dependency rules (e.g. GST without a GSTIN → 400).

---

## Phase 1: Catalogue, pricing and order form (size L)

**Part A: bring units back**

The backend still has units, but the app ignores them, and the backend can't edit a unit once it exists.
- **Backend:** `services/products.js` `save` only adds units ("never removed here"). A unit sent with `sub_item_id` must **update** that unit (price, size, box size, and the migration 017 fields). `list` also returns each unit's `quantity_per_box` and the new fields.
- **App model:** `Product.subtypes` (`List<ProductSubType>`), parsed from `subtypes`.
- **App offline DB** (`app_database.dart` v12, together with the order-line columns of part B): `product_subtypes` gains `price` and `quantity_per_box` (plus the 017 fields). The server id goes in `server_sub_item_id`; the old commented code wrote it into the local primary key.
- **App storage:** re-enable unit storage and stale-unit deletion in `product_dao.dart` and `product_impl.dart`; `getAllProducts` attaches units.
- **Admin product form** (`admin_addProduct.dart`): a units editor. Removing a unit uses the existing `DELETE /api/products/subtypes`.
- **Catalogues** (admin and employee): show units.
- **Order form:** one choice per product × unit, with the price filled in from the unit (or the shop's price list). A product without units stays a single hand-priced line.

**Part B: tax, price lists and the money engine**

**Migrations**
- `017_product_tax_stock`:
  - on `dbo.products`: `hsn_code NVARCHAR(8)`, `tax_rate DECIMAL(5,2) NULL` and `price_inclusive_tax BIT DEFAULT 0`. All units of a product share these.
  - on `dbo.product_subitems`: `mrp DECIMAL(10,2) NULL`, `barcode NVARCHAR(50) NULL`, `stock_qty DECIMAL(12,3) NULL` and `low_stock_threshold DECIMAL(12,3) NULL`. NULL means not tracked. The stock columns are used from Phase 5.
- `018_price_lists`:
  - `order_book.price_lists` (`price_list_id, company_id, name, adjust_pct, is_active`)
  - `order_book.price_list_items` (`price_list_id, sub_item_id, price`)
  - the foreign key from `shop_details.price_list_id`
  - ported from Billing mig 059 and `routes/price_lists.js`
- `019_order_line_pricing`:
  - on `order_book.order_items`: `loose_qty INT NOT NULL DEFAULT 0`, `qty_per_box INT NULL` (snapshot), `list_price`, `discount_pct`, `discount_amount`, `tax_rate`, `hsn_code`, `taxable_amount` and `tax_amount`. All default to 0 or NULL, so old rows are untouched.
  - on `order_book.orders`: `subtotal`, `discount_amount`, `tax_amount`, `charges_amount`, `notes`, `cancelled_at`, `cancel_reason`, and `invoice_id INT NULL` (its foreign key is added in 020).
  - **Status is derived, not stored**: cancelled → delivered → invoiced → booked. This avoids a status column that could drift from `is_delivered`.

**Money engine** (`lib/money.js` + `core/money.dart`). For each line:
1. `units` = `quantity × qpb + loose_qty` when the unit has `qty_per_box`; otherwise `quantity`. Loose pieces are not allowed when there is no box size.
2. `gross` = `round(price_paise × units / qpb)`, because the price is per box as on today's form. This is exactly today's `price × quantity` when loose = 0.
3. Line discount (% or ₹) gives `net`.
4. Order-level discount is spread across lines in proportion, with paise handed out by largest remainder. This keeps it **before tax**, as GST requires.
5. If GST is on and `tax_rate` is set:
   - tax-inclusive price: `taxable = round(net × 100 / (100 + rate))`
   - otherwise: `tax = round(taxable × rate / 100)`
6. Order totals = Σ lines.

The CGST/SGST vs IGST split happens at invoice time (Phase 2).

**Pricing rules**
- The price filled in for a shop is its price-list fixed price. If there is none, it is `subitem.price × (1 + adjust_pct/100)`. If the shop has no list, it is `subitem.price`.
- When `staff_can_edit_price = 0`, the server **replaces** the price an employee sends with that price and drops their discounts, as Billing's `applyLineOverrides` does. Update the comment at the top of `lib/money.js`, which says the server "cannot look them up": with price lists, it can.

**Backend**
- `services/products.js` and `routes/products.js`: HSN, tax rate (allowlist: 0, 0.25, 3, 5, 12, 18, 28, 40), inclusive flag, MRP and barcode.
- New `routes/priceLists.js` + `services/priceLists.js`: list CRUD, plus assigning a list to a shop.
- `services/orders.js` `create`: run the money engine, write the snapshot columns, and add `cancel` (admin, or the SO who placed it, only before invoicing).
- `GET /api/products` also returns the tax fields. `GET /api/price-lists` lets the app cache lists for offline pricing.
- **Credit-limit warning:** `POST /api/orders` returns `warnings: ['CREDIT_LIMIT']` when outstanding + order > the limit. It never blocks; blocking comes in Phase 9 approvals.

**App**
- `admin_addProduct.dart`: add HSN, GST % and "price includes GST" (shown only when GST is on), plus MRP and barcode for each unit.
- New `price_lists_screen.dart` (admin), and a price-list picker on the shop form.
- `order_form_screen.dart`:
  - a box + pieces quantity input
  - a % / ₹ discount on each line and on the order
  - a GST column and a tax summary when GST is on
  - price fields read-only when `staff_can_edit_price = 0`
  - totals from `core/money.dart`
  - order notes
- `offline_order_dao.dart` and `app_database.dart`: the new line columns (DB v12).
- Order list and detail: the new status set, and a "Cancel order" action.

**Tests**
- `test/unit/money.test.js`: loose pieces, % and ₹ discounts, spreading the order discount (paise add up), inclusive and exclusive tax, GST off.
- A Dart test with the **same cases**, which proves the mirror is exact.
- Integration: a price list applies; staff-can't-edit overrides the price.

---

## Phase 2: Invoicing, with office and van-sale series (size L)

**Migration `020_invoices`**
- `order_book.invoices`:
  - `invoice_id`, `company_id`, `invoice_no` NVARCHAR(16) UNIQUE(company_id, invoice_no), `fy SMALLINT`, `series`, `invoice_date DATE`
  - `shop_id`, `order_id NULL` (filtered unique index: one invoice per order), `employee_id`, `created_by_kind/id`, `client_invoice_id` UNIQUE(company, id)
  - `supply_type` ('B2B'/'B2C'), `place_of_supply CHAR(2)`, `is_interstate`, `gst_applied`
  - buyer snapshot: `buyer_name`, `buyer_gstin`, `buyer_address`, `buyer_state`
  - amounts: `subtotal`, `discount_amount`, `taxable_amount`, `cgst`, `sgst`, `igst`, `charges` JSON, `charges_amount`, `round_off`, `total`
  - `status` ('active'/'cancelled'), `cancelled_at`, `cancel_reason`, `receipt_token CHAR(16)` unique, `printed_at`, `created_at`
- `order_book.invoice_items`: the same line snapshot as `order_items`, plus `order_item_id`.
- The foreign key from `orders.invoice_id`.

**Numbering** (`src/lib/numbering.js`, ported from Billing's `BILL_SEQ_SQL`, which locks the **company** row with UPDLOCK)
- **Office series:** `<prefix>/<yy>/<seq>`, e.g. `INV/26/0001`. `yy` is the year the financial year **starts** (26 for 2026-27). It restarts every financial year (IST, 1 April). With the longest prefix (6 characters), `ABCDEF/26/0001` is 14 characters, within GST's 16.
- **Van-sale series:** one per employee, `V<emp_id>/<yy>/<seq>`, e.g. `V12/26/0001`, at most 15 characters. GST allows several series.
  - The device keeps the next number for the current year.
  - `GET /api/invoices/series` returns the last number the server has for this SO. The app refreshes it at login and after every sync.
  - **One device per series.** The first `GET /api/invoices/series` call binds the SO's van series to that device (`device_id`). Another device gets 403 until the admin releases the binding. This stops two devices from printing the same number offline, which is the only way a duplicate can arise.
  - The server keeps offline numbers exactly as sent (as Billing does), after checking the format, the employee's own prefix and the financial year.
  - A duplicate number is still rejected with 409, as a backstop. The app's offline queue treats any 4xx as permanent (`isPermanentFailure`), and the conflict screen only arrives in Phase 7. So **Phase 2 itself** must show such an invoice in a "Needs attention" list: on the SO's sync status and in the admin's invoices list.
- The same module later numbers receipts (`RCPT` / `R<emp>`) and credit notes (`CN` / `C<emp>`).

**Rules**
- An order becomes an invoice with `POST /api/invoices {order_id, lines?}`. The admin may lower quantities or drop lines (short supply), and change prices only if allowed. `orders.invoice_id` is set in the same transaction.
- A van-sale invoice is `POST /api/invoices {shop_id, lines, invoice_no, client_invoice_id, invoice_date}` with no order. It goes through the offline queue and the order is marked delivered on the spot.
  - The server recomputes the totals with the shared engine, using the line `tax_rate` and HSN **snapshot** the SO printed (checked against the allowlist).
  - If its totals differ from the client's, the server keeps its own figures, flags the difference in the sync result and writes an audit row.
- **IGST vs CGST/SGST:** the place of supply is the shop's `state_code`, falling back to the company's. If it differs from the company's state, the invoice is interstate. Halves are split with the ported `gstSplit` (the odd paisa goes to CGST).
- **B2B/B2C:** B2B when the shop has a GSTIN; the admin can override.
- **Additional charges** (freight, loading): `[{name, amount, tax_rate?}]`. A charge with a rate is taxed like a line; one without a rate is untaxed.
- **No editing an invoice.** Cancelling (admin only, with a reason) keeps the number, reverses stock (Phase 5) and drops out of the ledger. To fix an invoice, the admin re-issues it. This is simpler than edits and matches GST practice.
- **Mark delivered:** when invoicing is on, it needs an invoice. When invoicing is off, it is unchanged.
- **Title on print:** "Tax Invoice" when `gst_applied`, otherwise "Invoice".

**Backend:** `routes/invoices.js` + `services/invoices.js`:
- create (from an order, or direct)
- list (filters: date, shop, region, SO, status)
- get
- cancel
- series
- mark printed

`routes/orders.js` `/deliver` checks the invoicing rule.

**App**
- Admin order detail: "Create invoice". It opens a review sheet with editable quantities, charges and the B2B/B2C flag, then goes to the print preview.
- New `invoices_screen.dart`: list and detail, with the same filters as the orders list.
- SO, when van sales is on: a "Sell now" action on the shop. It reuses the order form in invoice mode, numbers the invoice from the local series, prints at once (Phase 3) and queues it in a new `offline_invoices` table (DB v13).
- Sync: `presentation/controllers/sync_controller.dart` pushes offline invoices **before** receipts, because a receipt may pay that invoice.

**Tests**
- Unit: the numbering format and the financial-year rollover (31 March → 1 April IST); intra vs interstate splitting.
- Integration:
  - two invoices created at the same moment get consecutive numbers
  - a replayed van-sale invoice returns 200
  - a duplicate van number returns 409
  - cancel works
  - deliver is blocked without an invoice

---

## Phase 3: Printing and sharing on A4 / A5 (size M–L)

**Documents.** All of them come in A4 and A5:
1. **Tax Invoice / Invoice**
2. **Order slip**, replacing `employee_screen/order_printPdf.dart`
3. **Payment receipt** (Phase 4)
4. **Credit note** (Phase 4)
5. **Shop statement** (Phase 4)
6. **Load sheet** (Phase 9)

**App, in `frontend/lib/services/print/`**
- `invoice_pdf.dart`: port Billing's `InvoicePdf.buildMany`. It already takes a `PdfPageFormat` and narrows columns for A5 (`invoice_pdf.dart:705, 930, 997`). Credit notes reuse it with a different title, sign and a reference to the invoice.
  - **A4 columns:** Sr, Item, HSN, Qty (box + pcs), MRP, Rate, Disc, Taxable, GST %, Tax, Amount.
  - **A5 columns:** Item, Qty, Rate, Disc, GST %, Amount. HSN moves into the HSN summary.
  - **Header:** logo, name, address, GSTIN, FSSAI, phone, then the invoice number, date, place of supply and Bill-To with GSTIN.
  - **Footer:** HSN-wise tax table (CGST/SGST or IGST), amount in words (port `amountToWords`), bank details, a UPI QR with the amount filled in, terms, and a signature box.
  - `pw.MultiPage` repeats the header and puts totals on the last page.
  - When GST is off, the tax columns and HSN table disappear.
- `docs_pdf.dart`: order slip, receipt, statement and load sheet. They share the header widget from `invoice_pdf.dart`.
- `print_settings.dart`: mirrors `src/lib/printSettings.js`.
- **Choosing the paper size:**
  - the company default comes from `print_settings.default_paper`
  - each device can override it (shared_preferences)
  - the preview screen offers an A4/A5 switch through `printing`'s built-in `PdfPreview(pageFormats: {'A4': PdfPageFormat.a4, 'A5': PdfPageFormat.a5})`
  - `printing` is already a dependency, so this needs no new package
- **Sharing:**
  - `share_plus` (already installed) sends the PDF to WhatsApp or other apps, at no cost.
  - Optionally, the invoice link can be sent through the WhatsApp Cloud API. RetailPulse already has the Meta keys. This needs an approved template and a new per-purpose limiter in `middleware/limits.js` (paid messages).

**Backend**
- `GET /i/:token`: a public HTML invoice, ported from `renderInvoice` with its `PAGES = {a4, a5}` and `?p=a4|a5`.
  - It uses print CSS `@page { size: A4 | A5 }` and a "Download PDF" button that calls the browser's print. The CSP is `script-src 'self'`, so the button's code goes in a script file under `backend/public/`, not an inline handler (as in the superadmin panel, commit `a2c95ee`).
  - The token is the 16-character random `receipt_token`, made with Billing's `receiptToken.js`.
  - The page has no other auth and never lists other documents.
- `GET /r/:token` and `GET /cn/:token` do the same for receipts and credit notes (Phase 4).

**Tests:**
- A Dart test builds each document on A4 and A5 with:
  - 1 line and 45 lines (multi-page)
  - GST on and off
  - IGST and CGST/SGST

  It checks the build doesn't throw and that the printed totals equal `core/money.dart`.
- Check each document by eye once on paper.

---

## Phase 4: Credit, collections, ledger and returns (size L)

**Migrations**
- `021_receipts`:
  - `order_book.shop_receipts` (`receipt_id, company_id, shop_id, receipt_no, receipt_date, total, collected_by_kind/id, client_receipt_id` unique, `receipt_token, status, cancel_reason, notes, created_at`)
  - `order_book.shop_receipt_tenders` (`receipt_id, mode` IN ('cash','upi','cheque','bank','other'), `amount, reference` (UTR / cheque no), `cheque_date`). A split payment is several tender rows, the idea of Billing mig 050.
  - These are named apart from the existing `order_book.payments`, which holds **subscription** payments.
- `022_credit_notes`:
  - `order_book.credit_notes` (`cn_no, invoice_id, shop_id, cn_date, reason` IN ('damaged','expired','unsold','rate_diff','other'), `settle_mode` IN ('adjust','refund'), `refund_mode`, totals, tax split, `client_cn_id`, `receipt_token, status`)
  - `credit_note_items` (`invoice_item_id`, qty in boxes and loose, amounts **at the invoice's own rates and discount**, `restock BIT`)
  - ported from Billing mig 082

**Rules**
- **A shop's balance is never stored.** It is opening balance + active invoices − active receipts − adjusted credit notes, as in Billing's `creditPayments.js` (`DUE`).
- **Invoice-wise outstanding and ageing** (0–30 / 31–60 / 61–90 / 90+ days) is computed **on read**, oldest invoice first. There is no allocations table to keep in step.
  - `ponytail:` this is a limit to note: picking which invoice a payment pays needs a `receipt_allocations` table. Add it only when a customer asks for it.
- A receipt above what is due is accepted. It shows as an advance, i.e. a negative balance.
- **Cheque bounce:** cancel the receipt with reason 'bounced'.
- **Returns:** the returned quantity can't exceed what was invoiced minus what was already returned. A line with `restock = 1` goes back into stock (Phase 5). Damaged or expired goods don't.
- **Who can collect money and raise credit notes:**
  - The admin can always do both.
  - SOs can collect money (offline, idempotent).
  - SOs can create credit notes only when `van_sales_enabled`.

**Backend:** `routes/receipts.js`, `routes/creditNotes.js`, and `services/ledger.js` (the balance and ageing SQL in one place). Endpoints:
- `POST /api/receipts` and `POST /api/receipts/:id/cancel`
- `GET /api/shops/:id/ledger?from&to`: rows with a running balance
- `GET /api/outstanding?region&employee`: per shop, with ageing
- `POST /api/credit-notes` and `POST /api/credit-notes/:id/cancel`

**App**
- On the shop screen: Balance, "Collect payment" (split tenders), Statement (date range, then print A4/A5 or share), Return goods.
- Admin: new `outstanding_screen.dart`, filtered by region and SO, sorted by oldest due, with a WhatsApp reminder that shares the statement.
- The SO home shows "Collected today" by mode.
- Offline tables `offline_receipts` and `offline_credit_notes` (DB v14).

**Tests**
- Unit: the oldest-first ageing; balance with an opening balance, receipts, credit notes and a cancelled invoice.
- Integration:
  - a receipt replayed offline stays one receipt
  - a return over the invoiced quantity → 400
  - cancelling a receipt brings the balance back

---

## Phase 5: Stock (optional), purchases, batches and expiry (size L)

**Migrations**
- `023_stock_movements`: `order_book.stock_movements`
  - columns: `company_id, sub_item_id, batch_id NULL, qty` (signed, in **pieces**), `type` IN ('opening','purchase','sale','cancel','return','adjust','damage'), `ref_type, ref_id, movement_date DATE, created_by, note, created_at`
  - Port `stockLedger.js`. Closing on day D = Σ qty where the date ≤ D.
  - Add `unit_cost DECIMAL(12,4) NULL` to `invoice_items`. It is the weighted-average cost frozen at sale time, for profit (Billing mig 078).
- `024_purchases`:
  - `order_book.purchase_bills` (supplier name, GSTIN, state, number, date, totals, CGST/SGST/IGST, `itc_eligible`, `payment_status`, `amount_paid`)
  - `purchase_bill_items` (`sub_item_id`, qty in boxes and loose, `free_qty`, rate, discount, tax, HSN)
  - Port Billing mig 034 and `vendorBillMath.computeTotals`. Suppliers are a distinct list taken from the bills, as in Billing's `GET /vendors`.
- `025_batches`: port Billing mig 079–081, **plus `mfg_date DATE` and `expiry_date DATE`**. Add `batch_id` to the invoice, credit-note and purchase lines.

**Rules**
- Stock is counted in **pieces**, and shown as "12 box + 3 pcs" (Billing mig 058 idea).
- **When stock goes out**
  - When invoicing is on, stock goes out when the invoice is created. When it is off, it goes out on mark delivered. Both call one `stock.out(tx, lines, ref)`.
  - Billing's guarded `UPDATE … SET stock_qty = stock_qty - @q WHERE … AND stock_qty IS NOT NULL` runs inside the document's transaction.
- **Not enough stock**
  - An office invoice that lacks stock gets **409 with the list of short lines**.
  - An offline van-sale invoice is **always accepted**: it may push stock negative, and it is flagged on the dashboard. (MASTER_PROMPT: never reject an offline sale the user already acted on.)
- **Stock coming back:** cancelling an invoice, returning a line with `restock = 1`, and editing or deleting a purchase all reverse the stock. Port Billing's `batches.unreceive` / `returnBill`.
- **Batches use FEFO** (first expiry, first out). Billing allocates oldest first; we change that. The batch and expiry print on the invoice line.
- **Opening stock:** turning inventory on tracks nothing until the admin enters opening stock (an `opening` movement).
- **Van stock** (stock held on the SO's vehicle) is not in this phase; see Phase 9 dispatch.

**Backend**
- `routes/stock.js`:
  - `GET /api/stock`: summary and value
  - `GET /api/stock/movements?from&to`: day book with opening, in, out and closing, ported from `stock_reports.js` stock-daily
  - `POST /api/stock/adjust`: count, damage or write-off, with a reason
  - `GET /api/stock/low`
  - `GET /api/stock/expiring?days=30|60|90`
- `routes/purchases.js`: CRUD, ported from `vendor_bills.js`.
- Optional AI bill scan: port `purchaseScan.js` (Claude Haiku). It is off for each company, switched on by the superadmin, with a monthly limit and a new `ANTHROPIC_API_KEY` in `config.js` (optional key).

**App**
- The order form shows available stock (from the cached catalogue) and warns when an order is more than the stock.
- Admin screens: Stock, Stock movements, Adjust stock, Purchases (list and entry, entered in boxes), Batches and Expiry.
- The admin home's mock "Low Stock Alert" (`admin_notifications.dart`, `notification_page.dart`) is replaced with real `GET /api/stock/low` data.
- Barcode scanning in purchase entry and the godown: reuse the scanner package that Billing's `barcode_scanner_screen.dart` uses.

**Tests**
- Unit: pieces conversion; FEFO allocation; weighted-average cost.
- Integration:
  - an invoice reduces stock and cancelling restores it
  - an office invoice with too little stock → 409
  - an offline invoice that pushes stock negative is accepted and flagged
  - editing a purchase reverses then reapplies the stock
  - with inventory off, no stock moves

---

## Phase 6: Reports, GST returns, expenses and audit (size M)

- **GST returns** (shown only when GST is on): `routes/gst.js`, reusing the ported `gstReports.js`:
  - `GET /api/gst/gstr1?month`: B2B, B2CL, B2CS, CDNR (credit notes), HSN and document summary
  - `/gstr3b`
  - `/gst-pack`
  - `/gstr2` plus the 2B reconcile, only when purchases exist

  The app exports them to Excel through the **already installed `excel` package**. Port the column layouts from Billing's `gstr1_export.dart` and `gstr3b_export.dart`.
- **Sales reports** (`routes/reports.js`), each with a date range and an Excel export:
  - by day and month, region, SO, shop and product
  - collections by SO and mode
  - the outstanding ageing from Phase 4
  - product profit (when stock is on)
  - ASM distributor view (Phase 9)
- **Admin home dashboard:** today's orders, invoices, collections, total outstanding, low stock and negative stock. Replace the placeholders in `admin_home_screen.dart`.
- **Expenses and travel-allowance claims:**
  - Migration `026_expense_claims`: `employee_id`, `claim_date`, `type` IN ('travel','food','stay','other'), `amount`, a bill photo (via `lib/uploads.js`), `status` (pending/approved/rejected), `approved_by` and `note`.
  - The travel allowance is calculated as `employee_checkin.total_distance_km × company.ta_rate_per_km` for that day.
  - Port the shape of Billing's `routes/expenses.js`. Recurring office expenses (Billing's `recurring_expenses.js`) are optional, behind the same screen.
- **Audit log viewer:** `GET /api/audit?entity&from&to`, admin only. It reads the `dbo.audit_logs` rows RetailPulse already writes. New `audit_log_screen.dart`.

**Tests:** check GSTR-1 against a fixed set of invoices, including B2B, B2CL > ₹1 lakh interstate (`classify`), and credit notes. Integration tests for claim approval.

---

## Phase 7: Platform (size L)

| Item | What to do |
|---|---|
| **Push notifications** | Migration `027_fcm` adds tokens, per-user preferences and `order_book.notifications` (the inbox). Add `firebase_messaging` to the app and `firebase-admin` to the backend. Port `fcm.js` and `routes/fcm.js`. Events: new order (admin), order invoiced or delivered (SO), payment collected (admin), low stock (admin), SO not checked in by 10:00 (admin, a cron job in `src/jobs.js`). Replace both mock notification screens with the inbox. |
| **Live admin feed** | Port `realtime.js`, and its app side `realtime_service.dart`. New orders, invoices and receipts appear on the admin home and lists without a manual refresh. This works because there is **one Node process**, as `web.config` already requires. |
| **Sync conflicts** | Port `conflict_resolution_screen.dart`. `sync_controller.dart` reports synced, failed and conflicted counts. Typical conflicts: a duplicate van number, a shop deleted on the server, or a price list that changed. |
| **Subscriptions** | Migration `028_subscriptions` adds `plan`, `max_field_staff`, `trial_ends_at`, and `allow_van_sales` / `allow_ai_scan` gates. The superadmin panel (`backend/public/dashboard.html`, `routes/superadmin.js`) edits them, and there is a license screen in the app. An expired subscription **blocks writes only**; reads, exports and already-paid offline sales keep working (MASTER_PROMPT). |
| **App update gate** | Firebase is already being added for push, so port Billing's `frontend/lib/core/update/` (remote config) for forced or optional updates. |
| **Account deletion in the app** | Port `routes/account.js` and mig 010 (request → confirm → cancel). It replaces the static `src/pages/deleteAc.html` for the Play Store. |
| **Terms acceptance** | Port mig 072 and `terms_accept_screen.dart`. |
| **Login log, last active, app version** | Port mig 026, 030 and 060. The employee list shows each person's app version and when they were last seen. |
| **Marathi** | Set up `flutter gen-l10n` like Billing (`l10n.yaml`, `app_en.arb`, `app_mr.arb`) and hook it into the existing `locale_provider.dart`. For Marathi text in PDFs, port `devanagari_raster.dart` and the `NotoSansDevanagari` font, because the `pdf` package cannot shape Devanagari. |
| **Thermal printer (58/80 mm)** | Add `print_bluetooth_thermal` and `esc_pos_utils_plus`, and port `printer_service_native.dart` and the raster receipt. Paper options become A4, A5, 58 mm and 80 mm. A van-sale invoice can then print at the shop. |

---

## Phase 8: Retailer self-service (size M)

- **Retailer ordering link**
  - Migration `029_retailer_portal` adds `shop_details.portal_token` and `orders.source` ('field'/'portal'). Port `storeToken.js`, `public_store.js` and `online_orders.js`.
  - Public page `/s/:token`: the shop verifies with WhatsApp OTP (reusing `services/auth.js`'s OTP), sees the catalogue **at its own price list**, and orders.
  - The page also shows the shop its invoices, outstanding and statement.
  - Retailer tokens use a separate key and a `typ` claim, and are rejected where a staff token is needed (MASTER_PROMPT §3).
  - The admin sees "Online orders" and accepts or rejects them. An accepted order is a normal order in the region SO's name.
- **Quotations:** port `routes/quotations.js` (a cart snapshot in JSON that converts to an order).
- **Retailer loyalty:** optional, ported from `loyalty.js` (points on monthly purchase value). Build it only when a customer asks; it overlaps with Phase 9 schemes.

---

## Phase 9: Distribution-only features (new design, size L)

| Feature | Design |
|---|---|
| **Beat / route plan** | Migration `030_beats`: `beats` (name, region, employee, weekdays) and `beat_shops` (with an order). The SO home shows today's beat. Report: planned vs visited (`employee_location`) vs productive (has an order) for each SO and day. |
| **Targets vs achievement** | Migration `031_targets`: for each employee and month, a value target, optional per-product volume and new-outlet count. Achievement comes from invoices (or orders when invoicing is off). Shown as a progress card on the SO home and an admin report. |
| **Trade schemes** | Migration `032_schemes`: buy X get Y free (same or other unit), qty/value slab % discount, ₹ off per box. Each scheme has validity dates and applies to products, regions and outlet types. The **money engine** applies it automatically: a free line has price 0 and the discount goes before tax, so GST stays correct. The server applies it the same way and the SO cannot change it. |
| **Dispatch and load sheet** | Migration `033_dispatch`: `dispatches` (date, vehicle no, delivery employee) and `dispatch_invoices`. The load sheet PDF (A4/A5) lists total boxes per product. Delivery marks each invoice delivered, partly delivered or refused, with optional proof-of-delivery photo and GPS. A partial delivery creates a credit note automatically (Phase 4). This later carries **van stock** too. |
| **ASM distributor sales** | `shop_details.distributor_id` (a type-2 outlet). The ASM report groups shop orders and invoices by distributor in their region. |
| **Order approval** | `company.approval_over_amount`. An order over that amount, or for a shop over its credit limit, waits as `pending_approval` (shown in the derived status). The admin approves or rejects, and the SO gets a push. |

**Later, not in this plan:** e-invoice (IRN) and e-way bill. These are needed by distributors with turnover over ₹5 Cr and for goods movements over ₹50k. Start with a JSON export for upload to the government portal; connect a GST provider's API later.

---

## Order and dependencies

Phase 0 → 1 → 2 → 3 → 4 form the core money flow and must go in order. Phase 5 needs 2. Phase 6 needs 2 and 4, and 5 for the stock reports. Phases 7–9 can follow in any order, except:
- Push notifications (7) must come before approvals (9).
- Dispatch (9) needs 2 and 4.

Release each phase with the backend first (it accepts old app versions), then the app. Van sales (Phase 2) is the only change that needs the app's offline invoice code before the switch is turned on for a company.

## Verification (each phase)

1. `cd RetailPulse/backend && npm run lint && npm test`. Unit tests include the money engine, numbering, GST split, ledger, FEFO and stock.
2. `npm run test:integration` against `retailpulse_test`, a database whose name contains "test", as the runner requires. CI already runs migrations up → down → up.
3. `cd RetailPulse/frontend && flutter analyze && flutter test`. This includes the Dart money mirror run on the same cases as the JS tests, and the A4/A5 PDF build tests.
4. Run the app against the local backend (`npm run dev`, with `DEMO_MOBILES` / `DEMO_OTP` for sign-in) and go through the end-to-end check:
   1. With every switch off, today's flow is unchanged.
   2. Turn GST on: book an order with box + pieces, a discount and a price list.
   3. Invoice it, both intrastate and interstate, and print it on A4 and A5.
   4. Collect a split payment, then return goods.
   5. Check the statement balance and that stock matches.
   6. Repeat the order as an offline van sale, sync it, and confirm there are no duplicates.
5. Print one A4 and one A5 invoice on real paper and check the layout, the HSN table and the totals by eye.

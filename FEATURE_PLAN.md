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
- **Credit-limit warning: moved to Phase 4.** It needs the shop's balance, which only exists once Phase 4 adds receipts and the ledger; before that, every delivered order would add to the balance with nothing to pay it off.
- **Response naming (as built):** an order or line's `discount_amount` in a request is the ₹ discount entered. The total of all discounts comes back as `discount_total`, so one key never means two things (the app sends orders built from the same model). `status` is derived: booked, invoiced, delivered or cancelled.
- **As built:** the price-list price is part of the money engine (`listPrice` in `lib/money.js` and `core/money.dart`, same cases), so the app shows exactly the price the server will use. Both test suites read one case file, `backend/test/unit/money_cases.json`.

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
- **As built:**
  - Every invoice has an order. A van sale is `POST /api/invoices/van` and creates a delivered order with it. Cancelling a van-sale invoice cancels that order; cancelling an office invoice sends the order back to booked.
  - "Sell now" is a second button in the order form's step 2 (shown when van sales is on), not a separate screen. It asks for confirmation, then takes the next number on the phone.
  - A phone told `SERIES_OTHER_DEVICE` forgets its stored series, so it cannot number offline. The admin frees the series from the employee details page ("Release van series").
  - Refused van sales show as a banner on the SO's orders page, opening "Needs attention" with Retry (after the admin fixes the cause) or Discard.
  - With invoicing on, only invoiced orders can be delivered: the SO's mark-delivered skips the others with a message, and the admin's button is hidden. The phone now stores `invoice_id` on orders and `order_item_id` on lines (DB v13). The review sheet invoices a cached order without line ids in full.
  - Printing waits for Phase 3. The detail screen and the success dialog show the number and totals for now.
- Later: a one-screen van sale, with items held for the next visit.
  - The order form is one screen. Every product row has its count box ("Colgate 5": type 5 in its row); "This sale" has pieces, price, discount and **Give now**. Deliver opens the payment sheet (Cash / UPI / Credit in one tap), which replaces the confirmation, then prints and goes back to the shops. The success dialog is a snackbar.
  - What is not given now is booked as an ordinary order, noted "Held for next visit · <invoice no>". The next visit's sale adds it from a banner, and `POST /api/invoices/van` `close_order_ids` closes it (cancelled, "Delivered on invoice …"). One no longer open never refuses the sale; the admin's notification flags a possible double delivery. `GET /api/orders/mine` also returns open orders from earlier months.
  - The phone no longer waits for the upload before printing (`queueVanSale` sends in the background).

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

**As built:**
- One builder, `frontend/lib/services/print/invoice_pdf.dart` (`InvoicePdf.invoice`, `orderSlips`, and the shared `header` / `partyBox` / `grid` for the Phase 4 documents), not separate `docs_pdf.dart` and `print_settings.dart` files. The app's `PrintSettings` model (Phase 0) already mirrors `printSettings.js`.
- It is written for RetailPulse's invoices rather than ported line by line. Invoices store each line's taxable value and tax, so Billing's discount-ratio corrections are not needed.
- Fonts: built-in Helvetica, so printing works offline (the old order slip downloaded Google Fonts), with "Rs." for money. Devanagari falls back to Noto Sans Devanagari (`asset/fonts`) **without shaping**, so conjuncts may print wrong. Port Billing's `ShapedText` if shop names are often in Marathi.
- HSN rows split with `splitTax` / `splitRows` (`core/money.dart`, `lib/gst.js`), which take each row's halves from its rate's running total. The rows always add up to the invoice's CGST/SGST.
- `PrintPreviewScreen` (`screens/print_preview_screen.dart`) is the one preview. It has the A4/A5 switch (the last choice is kept on the phone), print and share, and "Share link" for `/i/:token`. The first print or share calls `POST /api/invoices/:id/printed`.
- A van sale prints from the phone's own figures (`Invoice.fromPriced`) as soon as it is queued. The admin's "Create invoice" opens the invoice detail, which has Print.
- `GET /i/:token` (`routes/publicDocs.js`, `lib/invoiceHtml.js`, `public/invoice.js`) inlines the logo as a data URI, because uploads need sign-in. It is rate-limited per IP (`limits.publicDoc`) and sent `no-store`. The WhatsApp Cloud API send is not built.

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

- **Credit-limit warning** (moved here from Phase 1): `POST /api/orders` returns `warnings: ['CREDIT_LIMIT']` when the shop's balance + the order > its credit limit. It never blocks; blocking comes in Phase 9 approvals.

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

**As built:**
- Numbering: the office series is `RCPT/26/0001` for receipts and `CN/26/0001` for credit notes. Field staff number from their phone with `R<emp>` and `C<emp>`. These ride on the van-series binding: `GET /api/invoices/series` also returns `receipts` and `credit_notes` (`numbering.ownDeviceNo`).
- Ageing is a pure function (`lib/ageing.js`). An opening balance with no date counts as the oldest debit; a negative one is an advance. The SO filter means "the shops in that SO's region".
- A credit note line is its share of the invoice line (`returnedShare`, mirrored in `core/money.dart`). The line's last return takes what is left, so returns add back to the paisa. Credit notes have no round-off.
- The credit-limit warning also shows in the order form when the phone is online. It never blocks.
- The phone keeps one offline queue: `offline_invoices` gained a `kind` column (DB v14) instead of the planned `offline_receipts` / `offline_credit_notes` tables. It syncs invoices first, then receipts, then credit notes.
  - Receipts always go through the queue, so collecting works offline.
  - Return goods needs the server, to know what was invoiced and already returned. It sends the credit note straight away and queues it only if the connection drops mid-save.
- The screens are in `lib/screens/shop_account.dart`, including `OutstandingScreen` (the plan said `outstanding_screen.dart`):
  - the account card on the SO's shop visit and in the admin's shop sheet (shown while invoicing is on);
  - Collect payment, Statement, Return goods, receipt and credit-note details (the admin cancels there);
  - Outstanding: a region filter on the page and an SO filter on the server. "Send reminder" shares the statement PDF with a message.
  - "Collected today" on the SO home: the server's receipts plus the ones still queued.
- Public pages `/r/:token` and `/cn/:token` share the letterhead with `/i`. The PDFs are `InvoicePdf.receipt`, `creditNote` and `statement`.
- Fixed along the way: `forbidden()` dropped its error code, so `SERIES_OTHER_DEVICE` and `VAN_SALES_OFF` never reached the app.
- Later: payment with the order and at delivery (migration `035_order_payments`, after Billing Software's per-bill payment mode and credit part).
  - The order form and the one-tap Deliver sheet (SO, ASM, admin) ask Credit / Paid in full / Part, over cash, UPI, card, cheque, bank or other, split allowed.
  - A payment is a normal receipt, with `client_order_id` naming the order (the app's localOrderId, so it works offline before the order syncs). Orders return `paid_amount`; credit is what is left, on the shop's account.
  - With invoicing off, a delivered order is now a debit in the ledger, so credit, outstanding and the statement work without invoices. With invoicing on, invoices stay the only debit.
  - The phone's receipt series now loads even without van sales, and Collect payment / Statement show with invoicing off.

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

**As built:**
- No allocation table. Every movement row names its document line (`ref_type`, `ref_id`, `ref_line_id`, plus `batch_id`). Reversals read those rows back (`stock.heldOut`), so a return goes back into the batch it came out of (last taken first).
- FEFO takes unbatched (opening) stock first, as Billing does, then batches by expiry (`stock.fefoPlan`, pure and unit-tested).
- Invoice lines get `unit_cost` and a printed `batch_label` (e.g. "SOON exp 01/29") rather than a `batch_id`, because one line may span several batches. Credit-note lines have no `batch_id` either; their movement rows carry it.
- A unit starts being tracked with its opening stock (`POST /api/stock/adjust`, mode `opening`) **or with its first purchase**. Counts and damage can target one batch.
- Purchases:
  - They use the sales money engine (boxes + loose pieces, rate per box), not a port of `vendorBillMath`, so the two can't drift.
  - An edit or delete is **refused (409 `PURCHASE_SOLD`) once goods of its batches were sold**, instead of porting Billing's `unreceive`. Correct the stock with a count then.
  - Deleted bills are kept (`deleted_at`). `purchase_bill_items.batch_id` has no foreign key, because units are hard-deleted.
- Cancelling an invoice that has active credit notes is refused (409 `INVOICE_HAS_RETURNS`), or the returned goods would come back twice.
- A 409 can now carry `details` (the short lines of `STOCK_SHORT`).
- App:
  - `screens/admin_screen/stock_screens.dart` holds the Stock list (adjust and history per unit), Day book, Expiry, Purchases and the purchase entry form, behind a "Stock" card in the profile and a stock-alerts bell in the admin bar.
  - The order form shows the cached stock and warns, without blocking, when a line asks for more.
  - The units editor sets the low-stock threshold.
- Barcode: Billing's "scanner" is a Bluetooth scanner in keyboard mode (no camera package), so purchase entry has a scan box that adds the unit by barcode. No new dependency.
- The notifications pages were all samples. The admin's now lists real low-stock and expiring-batch alerts; the fake low-stock item is gone from the SO's page.
- Not built: the optional AI bill scan (`purchaseScan.js`). It needs an Anthropic key and a superadmin switch; add it when a customer wants it.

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

**As built:**
- GST:
  - One call, `GET /api/gst/pack?month`, returns GSTR-1, the GSTR-3B working, cross-checks, data issues and the portal JSON. The plan's separate `/gstr1`, `/gstr3b` and `/gst-pack` are all in it.
  - `lib/gstReports.js` is adapted rather than copied. Lines carry their own taxable value and tax, so there is no discount ratio. Shops have a state, so **B2CL** and GSTR-3B **3.2** are real. Taxed charges count in the rate tables but not in HSN.
  - GSTR-2 is the purchase side of 3B (4(A)(5), 4(D)(2), 5). The 2B reconcile is `POST /api/gst/gstr2b` with the portal file (its own 5 MB parser; the global one skips that path).
- Reports: `services/reports.js` reads invoices while invoicing is on, else orders. Profit uses the `unit_cost` frozen on invoice lines (Phase 5) and reports sales without a cost separately. The ASM distributor view waits for Phase 9.
- The admin home's stats were already real (computed from loaded lists). A **Today** card (`/api/reports/dashboard`) adds invoices, collections, outstanding, and low and negative stock.
- Expenses: one travel claim per day. Its amount is always worked out on the server; the SO sees a preview from `GET /api/expenses/travel`. Recurring office expenses were not built (optional).
- The audit viewer is `GET /api/audit` (newest 500, filtered by event prefix).
- App:
  - `screens/admin_screen/reports_screens.dart` has Reports (Sales by day, month, region, SO, shop or product; Collections; Profit), GST returns (Excel with Offline-Tool sheets, the GSTR-1 JSON to share, the 2B match), the audit log, expense approvals and the Today card.
  - `employee_screen/expenses_screen.dart` has the SO's claims, with a bill photo.
  - The Excel export is `services/excel_export.dart`.
- The `/api` router for reports checks the admin role on each route. Guarding the whole mount would have blocked employees from every endpoint.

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

**As built:**
- Notifications: an in-app inbox, with no push yet.
  - Migration `027_notifications` holds the inbox only. `lib/notify.js` writes a row and nudges the live feed, and it never fails the action that caused it.
  - Events: new order (admins), order invoiced or delivered (the SO), van invoice and payment collected (admins), and two cron digests in `src/jobs.js`: low stock at 09:00, and SOs not checked in by 10:00 (Mon–Sat).
  - API: `GET /api/notifications` (`?unread=1`) and `POST /api/notifications/read`.
  - App: a bell with an unread badge on the admin and SO bars. The admin page has Inbox and Stock alerts tabs; the SO page is the inbox. Both sample screens are gone.
  - FCM (migration 044): `notify()` also pushes every inbox row to the recipients' phones (`order_book.push_tokens`, registered by the app through `POST /api/notifications/token`), and a 09:00 IST job (`deliveriesToday` in `src/jobs.js`) sends each SO and the admins today's deliveries. Off until the Firebase project's files exist: `frontend/android/app/google-services.json` (the Google services plugin is applied only when it is there) and the service-account key at `FIREBASE_SERVICE_ACCOUNT`. Until then the app keeps its own 9 am reminders.
- Live admin feed: Server-Sent Events (`GET /api/events`, `lib/live.js`) instead of WebSockets, so no new package. `web.config` sets `flushResponse`. While the admin dashboard is open, an event refreshes the badge and, for orders, the orders list. The app reconnects with backoff.
- Sync conflicts: the Phase 2 "Needs attention" list (van sales the server refused) covers the main case. A general conflict screen for orders, shops and visits was not built.
- Subscriptions:
  - Migration `028_subscriptions` adds `[plan]`, `max_field_staff`, `trial_ends_at`, `allow_van_sales` and `allow_ai_scan`.
  - The superadmin panel edits them (`POST /api/superadmin/companies/:id/plan`).
  - Adding or re-activating staff over the limit gets 409 `PLAN_STAFF_LIMIT`. Turning on van sales without the plan gets 403 `PLAN_NO_VAN_SALES`.
  - An ended, unpaid trial blocks writes with `SUBSCRIPTION_INACTIVE`, like `is_paid = 0`. Van sales, receipts, the account routes and marking notifications read stay open.
  - Company settings shows the plan read-only, in place of a separate license screen.
- Update gate: `GET /api/app/version` (public) returns `APP_MIN_VERSION`, `APP_LATEST_VERSION` and `APP_STORE_URL` from the server's environment. It replaces Firebase Remote Config. The splash screen blocks below the minimum and offers the update below the latest. `appVersion` in `core/constant.dart` must match `pubspec.yaml`, and a test fails when they differ.
  - Update push from the Firebase console (Messaging → campaign → app `com.vengurlatech.retail_pulse`, Android channel `inbox`). Custom data: `type` = `app_update`, `mode` = `force` | `optional`, `version`, optional `store_url`. The phone keeps it (`rememberUpdatePush` in `platform.dart`) and shows the same dialog when the push arrives or is tapped, and on every start until it runs that version. A forced push still blocks offline, and after the notification was swiped away. Optional: "Later" asks again at the next start. Only phones signed in at least once get pushes. For a guaranteed force everywhere, also raise `APP_MIN_VERSION`.
- Account deletion: `/api/account/deletion` (owner only: request with a typed DELETE, status, cancel), carried out after 30 days. The superadmin panel lists the requests (`GET /api/superadmin/deletion-requests`) and the deletion is done by hand there. App: "Delete account" in the owner's profile. `src/pages/deleteAc.html` stays for the Play Store listing.
- Terms: `/api/account/terms` and `/terms/accept`, versioned by `TERMS_VERSION`. After sign-in, a screen the user cannot leave until they accept it.
- Login log, last active and app version:
  - The login log is the existing `auth.login` audit rows, shown in the audit viewer.
  - Each request's `X-App-Version` header and time are stored on the employee, at most every 5 minutes. The employee list shows "Seen 3h ago · v1.0.3".
- Not built, needing outside input: Marathi (the `gen-l10n` setup is easy, but the strings need a translator; the PDF already falls back to Noto Devanagari) and the thermal printer (Bluetooth packages and a printer to test with).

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

**As built:**
- Migration `029_retailer_portal` holds the whole phase:
  - `company.portal_enabled`: the "Retailer ordering" switch, off by default.
  - `shop_details.portal_token` and `orders.source` (field, portal or quotation).
  - The tables `portal_orders` and `quotations`.
  - Audit events, plus a `shop` actor kind in the audit log.
- The link (`services/portal.js`, `routes/portal.js`, `routes/portalOrders.js`):
  - Billing's store is a public storefront with a readable slug. Here each shop gets its own random 16-character key instead (`/s/<key>`), because the page shows the shop's balance and invoices.
  - The page never asks for a phone number. The OTP goes to the shop's mobile on record, through `auth.checkOtp` (split out of `verifyOtp`, so no app session is started).
  - The session is a typed `portal` token (4 h, `lib/tokens.js`). It carries the link key, so "New link" or "Turn off" ends every open session. App routes refuse it, and the portal refuses app tokens.
  - Prices always come from the server, at the shop's price list with no discounts. Hand-priced units (no unit price) are not shown.
  - A shop can have at most 5 orders waiting.
  - Accepting places a normal order through `orders.create`, at that day's prices. It goes in the name of the region's only SO (or ASM, for distributors), or the admin picks one. `client_order_id = portal-<id>`, so a retried accept returns the same order. The SO gets an inbox note.
  - The page is `public/portal.html` with `portal.js` (CSP: no inline script; all text set with `textContent`). It has three tabs: Order, My orders (status, cancel while waiting) and Account (balance, a 90-day statement, invoice links).
- Quotations (`services/quotations.js`, `routes/quotations.js`):
  - They take the same body as an order (`lib/orderInput.js`, now shared with `POST /api/orders`) and are priced by the same engine.
  - Numbered QT/yy/nnnn per FY, with a public page at `/q/<key>` (`renderQuotation`).
  - Converting re-prices under that day's rules (an SO who may not edit prices gets the current list price). It refuses after `valid_until`, and a retry returns the same order (`qt-<id>`).
- App:
  - "Retailer ordering" switch in company settings.
  - "Ordering link" card on the admin's shop sheet: create, share, new link, turn off.
  - "Online orders" (accept with an SO picker when needed, reject with a reason) and "Quotations" in the admin profile; "Quotations" in the SO profile.
  - A quotation icon on the order form's review step.
- Not built: retailer loyalty (optional; Phase 9 schemes cover discounts).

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

**As built:**
- Migrations:
  - `030_beats` (which also carries every Phase 9 audit event)
  - `031_targets`
  - `032_schemes` (and `scheme_id` on order and invoice lines)
  - `033_dispatch`
  - `034_distributors_approval`: `shop_details.distributor_id`, `company.approval_over_amount` and the order approval columns
- Beats (`services/beats.js`):
  - Weekdays are a bitmask (bit 0 Monday). An SO's beat holds shops and an ASM's holds distributors.
  - `GET /api/beats/today` marks each shop visited (`employee_location`) and ordered.
  - `GET /api/reports/beats` gives planned, visited, productive and off-plan visits per person and day, for up to 62 days.
  - App: a Beats screen with an editor (weekday chips, shops in drag-to-reorder visiting order), a "Today's beat" card on the SO home, and the beat report.
- Targets (`services/targets.js`):
  - Each target has a value, new shops, and pieces per product. Achievement is computed from invoices while invoicing is on, else from orders.
  - A "new shop" is one whose first order ever falls in the month; it counts for whoever took that order (shops have no created date).
  - App: a Targets screen (month by month, with progress bars) and a target card on the SO home.
- Trade schemes:
  - `lib/schemes.js` is a pure step before `priceOrder`, mirrored in `core/schemes.dart`. The two have the same 8 test cases.
  - Kinds: buy X get Y free (same or another unit, whole sets), a % by quantity slab, ₹ off each full box, and a % by order-value slab.
  - The best line scheme wins and replaces a typed line discount. A value slab replaces a typed order discount. Free goods are price-0 lines.
  - `orders.priceLines` applies schemes on the document's date. It now also returns `cats` (with the free lines), so orders, quotations, online orders and van sales all get them.
  - Quotations store what was asked for, so converting re-applies that day's schemes.
  - The app keeps `GET /api/schemes/active` on the device, so the order form previews schemes offline and a van sale prints its free lines.
  - Deleting a scheme switches it off, so old lines keep their `scheme_id`.
  - Not handled: a partial invoice of an order keeps the order's free line as ordered; reduce it in the invoice sheet when needed.
- Dispatch (`services/dispatch.js`):
  - Only active, undelivered invoices that are not on an open dispatch can be loaded.
  - The load sheet totals boxes and pieces per unit. The app prints it as a PDF with the drops in order.
  - Delivered marks the order delivered.
  - Partial makes a credit note for the returns (office series through the new `creditNotes.create(..., { office: true })`, restocked, `client_cn_id = dispatch-<id>-<invoice>`) and marks the order delivered.
  - Refused cancels the invoice through `invoices.cancel`: stock goes back and the order returns to booked, so it can be invoiced and dispatched again.
  - A proof-of-delivery photo goes to the `pod` upload folder, and the phone's location is saved when it has a fix.
  - Who delivers: any field account. They see the dispatch under "My deliveries".
- Distributor sales:
  - Admins set `distributor_id` on a shop (a type-2 outlet only). App DB v15 caches it, so editing a cached shop does not clear it.
  - `GET /api/reports/distributors` groups shop sales by distributor; an ASM sees their region only.
- Order approval:
  - It is on only while `approval_over_amount` is set. Then a staff order over that amount, or one that takes the shop over its credit limit, waits as `pending_approval`. Without an amount, a credit limit still only warns, as in Phase 4.
  - A waiting order cannot be invoiced or delivered (`APPROVAL_PENDING`). Rejecting cancels it.
  - Admin orders and accepted online orders skip approval, and so do van sales, which are invoiced at the shop.
  - App: "Orders to approve", plus Approve and Reject on the order screen. The SO is told through the inbox. No push (see Phase 7).
- Van stock (migration `039_van_stock`, `services/vanStock.js`, `/api/van-stock`):
  - What is on each field user's vehicle, as an append-only `van_stock_movements` ledger. A van's stock is `SUM(qty)`, so what is left carries into the next day with no closing step; the admin only adds the top-up.
  - Part of the company stock: `stock_qty` stays the total and the godown holds the total less the vans' positive balances. Office invoices and a godown count see only the godown. A van sold below zero (offline) holds nothing.
  - The admin loads (refused with `STOCK_SHORT` when the godown has less), unloads and counts a van. A van count also corrects the company stock, since goods missing from a van are gone.
  - A van is tracked from its first load. After that its van sales take from it, restocked returns at the shop go back on it, and cancelling either reverses its rows. Office credit notes and dispatch short deliveries go to the godown.
  - The SO's catalogue (`GET /api/products`) reports their van's stock as `stock_qty`, so the order form's "In stock" and over-stock warning are about the van.
  - App: a Vans icon on the Stock screen (vans list, a day sheet with Opening / In / Out / Closing, and Load / Unload / Count for many units at once); "My van stock" in the SO profile. Stock rows show what is on vans.
  - Not built: the phone does not lower its cached van stock after each sale (it refreshes with the catalogue), batches are not tracked per van, and there is no vehicle number on the stock.

## Phase 10: Free items, receipt settlement, WhatsApp, thermal printing, price list per order

**As built:**
- **Free items by hand:**
  - Anyone booking an order (admin or field staff) can "Add free item" on the order form. It becomes its own line, with price 0 and no discounts.
  - **A price-0 line is a free line.** There is no `is_free` column. `scheme_id` set means it came from a scheme; null means it was added by hand.
  - The server never re-prices a price-0 line, even when staff can't edit prices, and a free line earns no scheme free goods (`lib/schemes.js`, `core/schemes.dart`).
  - App DB v19 marks old cached price-0 lines as scheme lines (`scheme_id = 0`), so a held line isn't doubled.
- **How free lines print:** every bill (A4/A5, the `/i/:token` page, thermal) shows `FREE` in the Rate column and `Offer: <scheme>` or `Free` under the item.
- **Price list per order:**
  - The order form and van sale have a price-list chip ("Unit price" plus the company's lists). It defaults to the shop's list and also shows when staff can't edit prices.
  - `price_list_id` is sent on orders, quotations and van sales. Absent means the shop's list, 0 means unit prices, and an id must be an active list of the company. A bad id quietly falls back and is never a 4xx.
  - It is stored as `orders.price_list_id` (migration `040_order_price_list`).
- **Receipt settlement:**
  - `lib/settle.js` is mirrored in `core/settle.dart`, and both run `test/unit/settle_cases.json`.
  - It pays the shop's earlier credits oldest first, then this payment. The result is Previous balance, Paid and Balance after, plus a "Settled invoices" table (Invoice, Date, Bill, Paid, Due).
  - It is computed on read for `GET /api/receipts/:id` and `/r/:token` (`ledger.settlement`). A field receipt queued offline works it out from the shop's statement when that has loaded, and prints without the block otherwise.
  - Orders' `created_at` is in India time while the other documents' is UTC, so `ENTRIES_SQL` shifts orders by −330 minutes.
- **WhatsApp:**
  - **Android:** the PDF goes straight into the shop's chat. The `retailpulse/native` channel `sendPdf` uses `ACTION_SEND` to com.whatsapp, then com.whatsapp.w4b, with the `jid` extra, through the existing FileProvider. If WhatsApp ignores the jid, it opens its own chat picker.
  - **Elsewhere, or when that fails:** wa.me with the message and the public link.
  - **Phone:** `whatsapp_no`, else `mobile_no` (`services/whatsapp.dart`). Invoices return `buyer_whatsapp` and receipts `shop_mobile` / `shop_whatsapp` for this.
- **After Collect payment:** the receipt prints (straight to the saved thermal printer, else the preview), then goes to the shop's WhatsApp. A van sale prints the same way.
- **Thermal printing (58 / 80 mm):**
  - The layout is a roll PDF (`services/print/thermal_pdf.dart`, one `pw.Page` with infinite height, after Vittam's bill and settlement layouts). `Printing.raster` renders it at 203 dpi, and it is thresholded to 1-bit and sent as ESC/POS `GS v 0` bands, then feed and cut, never `ESC @` (`services/print/thermal_printer.dart`).
  - **Connections:** Bluetooth classic (`print_bluetooth_thermal`, Android), LAN `host:9100`, Windows USB (RAW spooler through win32), and Android USB OTG (a Kotlin `UsbManager` bridge on the same channel; the printer is saved as `vendorId:productId`).
  - The printer is set per device, under Printer in the SO profile and in company settings. The preview offers 58 mm and 80 mm next to A4/A5, plus "Thermal print" and "WhatsApp".
  - Not built:
    - the logo on thermal (a colour logo thresholds to a black blob; it needs dithering);
    - `flutter_thermal_printer` (it clashes with the pinned `pdf`, `printing` and `excel`);
    - Bluetooth on Windows and iOS.

- **Van stock without the godown** (migration 039 work):
  - Van stock needs van sales, not the Stock switch (now labelled "Godown stock").
  - With the godown off, any unit can go on a van, with no opening stock and no godown check. Loads, unloads, counts, van sales and returns at the shop move only the van. Office invoices, purchases and stock counts move nothing, and `stock_qty` stays as it was.
  - The SO's catalogue shows their loaded van's figure; nobody else sees a stock figure.
  - In the app, the admin opens "Van stock" from the profile, and the SO opens "My van stock".
  - A field user can load, unload and count their own van; another van's is a 404. The same godown rules apply.
    - Their load sheet lists units from their catalogue, because `/api/stock` (costs and values) stays admin-only.
    - It shows no godown figure.
    - The audit log records who made each move.

- **Phone numbering without the dead end:**
  - On Android the phone's id is `android:<ANDROID_ID>`, which outlives a reinstall or cleared data. A phone that already had an id keeps it.
  - When the series is on another phone, the app asks "Use this phone for bill numbers?" at the moment it needs a number. This applies to a van sale, a payment and a return.
  - Accepting calls `POST /api/invoices/series/claim`. It is audited as `invoice.series_release`, and the admins get an inbox note. The admin's "Release phone" still works.
  - `MaterialApp` now gets the global `navigatorKey`. It was never attached, so the interceptor's sign-out on an expired session didn't work either.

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

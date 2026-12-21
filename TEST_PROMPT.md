# Test Prompt — RetailPulse, end to end, with edge cases

> Paste this whole file to an AI coding agent (or hand it to a QA engineer).
> It asks for a full test pass of RetailPulse: backend API, database, Flutter
> app, superadmin panel, landing page, and deployment. Each check names the
> expected result, so a failure is easy to spot.

---

## Your role and the ground rules

You are a senior QA engineer and security tester on **RetailPulse**, a
field-sales app. Admins manage a company's products, regions, shops and staff.
Field staff (Sales Officers and ASMs) punch in, visit outlets, place orders and
are tracked live while on duty. A superadmin web panel manages companies.

Stack: Node 22 + Express 5 API (`backend/`), SQL Server 2019 with numbered
migrations (`backend/db/migrations`), Flutter app with an offline queue
(`frontend/`), React/Vite landing page (`landingPage/`), IIS + iisnode hosting,
and WhatsApp Cloud API for OTP.

Read these before testing: `backend/README.md`, `docs/features/auth.md`,
`docs/openapi.yaml`, `docs/security-review-2026-12.md`, `MASTER_PROMPT.md`,
`backend/src/routes/*`, `backend/src/services/*`, `backend/src/lib/*`,
`backend/src/middleware/*`.

**Rules:**

1. **Never touch the `.env` database or production.** Use a throwaway database
   whose name contains `test` (such as `retailpulse_test`). `npm run
   test:integration` deletes every row and refuses any other name.
2. **Never send real WhatsApp messages, Google Maps calls or Sentry events.**
   Use `DEMO_MOBILES` / `DEMO_OTP`, or the test setup that forces paid services
   off.
3. **For each failure, report:** the endpoint or screen, the exact request
   (method, URL, headers, body), the expected result, the actual result, the
   severity (Critical / High / Medium / Low), and the file:line you believe is
   at fault.
4. **Automate what you can.** Write each backend check as a test in
   `backend/test/integration/` (supertest, real DB) or `backend/test/unit/`
   (no DB). Write each app check under `frontend/test/`. Follow the existing
   style in `helpers.js`, `auth.test.js`, `flows.test.js` and
   `security.test.js`. Do not duplicate a test that already exists: read the
   test files first and only add what is missing.
5. **Don't fix anything while testing.** Report first. Fix only what you are
   asked to fix afterwards.

---

## 0. Baseline: everything that exists must pass

Run these and record the results before writing anything new:

```sh
cd backend
npm ci
npm run lint
npm test                    # unit tests, coverage gate 40%
npm run test:integration    # unit + integration on retailpulse_test, gate 60%
npm run migrate -- status

cd ../frontend
flutter pub get
flutter analyze
flutter test

cd ../landingPage
npm ci && npm run build
```

Also run the migration round trip that CI runs: `up` → `down 000`-style full
rollback → `up` again. Every migration must be safe to re-run (`up` twice in a
row changes nothing).

---

## 1. Setup and configuration (`src/config.js`)

| # | Case | Expected |
|---|---|---|
| 1.1 | Start with several required env vars missing | Startup fails once, listing **every** missing variable in one message |
| 1.2 | `NODE_ENV=staging` (not in the allowed set) | Startup refused |
| 1.3 | `JWT_SECRET_KEY=secret`, `changeme`, or any value under 32 chars | Refused in production |
| 1.4 | Production without `CORS_ORIGINS`, `PUBLIC_BASE_URL` or `TRUST_PROXY` | Refused (fails closed) |
| 1.5 | `DEMO_MOBILES` set but `DEMO_OTP` empty, or the other way round | Clear error, or demo sign-in disabled; never "any OTP works" |
| 1.6 | `GET /api/health` | `200 {"status":"ok"}`, its own rate limit (60/min) |
| 1.7 | DB unreachable at startup, and DB going down mid-request | Clear log line; requests get 5xx with no stack trace or SQL text in the body |
| 1.8 | Every response | Has an `X-Request-Id` header; the logs carry the same `req_id`, plus `user_id`/`company_id` when signed in |
| 1.9 | Error responses | Never leak stack traces, SQL, file paths or secrets |

---

## 2. Authentication (`/api/auth/*`), the highest risk area

Use `docs/features/auth.md` as the spec.

### 2.1 Sending an OTP: `POST /api/auth/otp/send`
- A registered number and an unregistered number get an **identical** response:
  same status, same body, and similar timing. No user enumeration.
- Mobile formats: `9876543210`, `+919876543210`, `+91 98765 43210`,
  `09876543210`, `91-9876543210`. Each one is either normalised to the same
  10 digits or rejected. All of them must share **one** rate-limit bucket.
- Invalid input: empty, `null`, a number type instead of a string, 9 or 11
  digits, a number starting with 0–5, letters, emoji, a 10 KB string, SQL
  (`' OR 1=1--`), an array, an object, or a missing body.
- Limits: the 4th send within 10 min for one number gives 429 with
  `Retry-After`. The 9th send in a day for one number gives 429. The 11th
  send from one IP in 15 min (across different numbers) gives 429.
- While a number is locked: 423 with `Retry-After`.
- A WhatsApp failure (mock Meta returning 190, 131030, 132001 or a timeout)
  gives the user a generic error. The log holds Meta's code. The code is not
  marked as sent.

### 2.2 Verifying an OTP: `POST /api/auth/otp/verify`
- Correct code for a registered user: `{registered:true, accessToken, refreshToken, roleId, user}`.
- Correct code for an unregistered number: `{registered:false, signupToken}` and nothing else.
- Disabled user: 403 `ACCOUNT_DISABLED`, and no tokens.
- Wrong code 5 times: the number is locked for 15 min. After it unlocks, 5
  more wrong codes lock it for 30 min, then 60 min, and so on, capped at 24 h.
  Each lock writes an audit log row.
- A correct code resets the failure counter.
- Expired code (older than 5 min; fake the clock or edit the DB row): rejected.
- Reusing a code that already succeeded: rejected.
- Requesting a new code invalidates the old one (or document which codes stay valid).
- Code formats: `"123456"` vs `123456` (number), `" 123456 "`, `"12345"`,
  `"1234567"`, `"000000"`, `"abcdef"`, `null`.
- Demo number plus `DEMO_OTP`: works, and no WhatsApp call is made. A demo
  number with a wrong code: still counts towards lockout. A **non-demo**
  number with `DEMO_OTP`: rejected.
- Two verify calls with the same correct code at the same moment: only one
  session is created, or the behaviour is documented.

### 2.3 Registering: `POST /api/auth/register`
- With a valid `signupToken`: creates the company (`is_verified = 1`) and its
  owner admin, and returns a full session.
- Rejected tokens: a missing token, an expired signup token (over 15 min),
  an **access token used as a signup token**, a refresh token, a token signed
  with another secret, `alg: none`, a tampered payload.
- Reusing the same signup token a second time: no second company is created.
- Duplicate admin email or mobile: 409 `DUPLICATE`. An empty email is allowed
  more than once (migration 011: nullable unique).
- Field limits: names over the column size, Unicode/Devanagari names,
  HTML/script in the company name (it must be stored as plain text and shown
  escaped everywhere, especially in the superadmin panel).
- 6th sign-up from one IP within an hour: 429.

### 2.4 Sessions: refresh, logout and `/me`
- Refresh returns a new pair, and the old refresh token stops working.
- **Replay:** use a rotated refresh token again after 30 s. The whole token
  family is revoked, so the newest token fails too.
- **Grace window:** two refreshes with the same token within 30 s both
  succeed, and the family is not revoked.
- Logout revokes that login only; the user's other devices stay signed in.
  Logging out twice, or with a garbage token, returns no 500.
- An access token older than 1 h gives 401. A token with `exp` in the future
  but issued before `sessions_valid_after` gives 401.
- **Live account state (60 s cache):** disabling a user, changing their mobile
  or role, or removing an admin ends their sessions within 60 s at most. Test
  each one.
- Header variants: `bearer x`, `Bearer  x` (two spaces), `Bearer` with no
  token, a token in the query string. None of them authenticates wrongly.
- `GET /api/auth/me` returns `is_verified` for display only.

### 2.5 Company flags
- `is_verified = 1`: everything still works; the flag is display only.
- `is_paid = 0`: **every** GET still works. **Every** POST/PUT/PATCH/DELETE
  on **every** router returns 403 `SUBSCRIPTION_INACTIVE`, including uploads,
  check-out, tracking, and offline replays. Auth routes (refresh/logout) must
  still work. List each write route and check each one.

---

## 3. Authorisation and multi-tenancy (`services/scope.js`)

Create **two companies** (A and B). Each has an owner admin, a second admin,
an SO (role 2), an ASM (role 3), regions, shops (type 1), distributors
(type 2), products, and orders.

### 3.1 Cross-tenant access: everything must be 404, never 403 or data
For each id-taking endpoint, call it as company A using company B's ids:
`GET/PUT /api/employees/:id`, `/:id/attendance`, `/:id/visits`,
`/:id/visit-points`, `/:id/visit-orders`, `/:id/toggle-active`,
`/:id/id-proof`, `PUT/DELETE /api/regions/:id`, `DELETE /api/shops/:id`,
`POST /api/shops/:id/image`, `GET /api/products/:id`,
`DELETE /api/products/subtypes`, `PUT/DELETE /api/admins/:id`,
`POST /api/orders` (with B's shop_id, product_id, sub_item_id or
employee_id), `POST /api/orders/deliver` (with B's order_id),
`POST /api/visits` (with B's shop_id), `GET /api/shops/by-region` (with B's
region_id), and `GET /api/files/:folder/<B's companyId>/:name`.
Also check that a mixed list of deliveries (one of A's orders and one of B's)
changes **nothing**, because delivery is all or nothing.

### 3.2 Role boundaries
| Caller | Must be refused (403) |
|---|---|
| Employee | `GET /api/orders`, `/api/shops`, `/api/products/report`, `/api/attendance/live`, `/report`, `/api/employees` (list), `/mobile-check`, `POST /api/employees`, `toggle-active`, `id-proof`, every regions write, products write, every `/api/admins` call |
| Admin | `/api/attendance/check-in`, `/check-out`, `/today`, `/track`, `GET /api/orders/mine`, `GET /api/employees/me`, `POST /api/visits`. Check whether migration 014 (admin field account, `requireField`) is meant to allow some of these, and test that path separately |
| Superadmin cookie | Any `/api/*` app route |
| App token | Any `/api/superadmin/*` route |

### 3.3 Self or admin
- Employee X reads or edits employee Y (same company) through `/api/employees/:id/*`: refused.
- An employee's `PUT /api/employees/:self` that sends `emp_mobile`,
  `role_id`, `region_id`, `active_status` or `company_id`: those fields are
  ignored, and the DB shows no change to them.
- An admin edits an employee's mobile to one already in use: 409 `MOBILE_IN_USE`.
- Admins: a non-owner tries to edit or remove the owner (403); an admin tries
  to remove themselves (403 "You cannot remove yourself"); a removed admin's
  live token stops working within 60 s.

### 3.4 Outlet type by role (SO → shops only, ASM → distributors only)
- An SO creates a type 2 outlet: 403 "Sales Officers work with shops only". An ASM creates type 1: 403.
- An SO calls `GET /api/shops/by-region?type=2`: 403. With no `type`, the SO gets only type 1 outlets.
- An SO places an order, records a visit, deletes a shop or uploads a shop image for a type 2 outlet: 403 in every case.
- A legacy shop with `type = NULL` works for both roles.
- An admin works with both types.
- Changing an employee's role from SO to ASM ends their session, and the new token follows the new rules.

---

## 4. Business flows

### 4.1 Orders (`routes/orders.js`, `services/orders.js`, `lib/money.js`)
- **Server-side totals:** send a fake `total_price` or line `total`. The server ignores it and stores the sum of price × quantity.
- **Money precision:** price `0.1` × qty 3 = `0.30` exactly. `19.99` × 7 = `139.93`. Many lines whose float sum would drift still add up exactly in paise.
- **Validation:** an empty `items` list; 201 items; quantity of 0, -1, 1.5, `"2"`, 1,000,001; a price of -0.01, 0.001, `"abc"`, `NaN`, `Infinity`, `1e9`; a missing `shop_id`; a `product_id` of 0, -1, 2147483648, or `"1; DROP TABLE"`.
- **Overflow:** qty 1,000,000 × price 99,999,999.99 overflows `DECIMAL(10,2)`. The order must get a clear 400, **not a 500 and not a half-written order**. Many large lines whose total overflows: same.
- **Sub-items:** a `sub_item_id` that belongs to a different product of the same company: 404. A null sub-item: allowed.
- **Duplicate lines:** the same product twice in one order. Decide whether this is allowed and check it is consistent.
- **Snapshots (migration 007):** place an order, then rename the product and change its unit. The old order still shows the old name and unit.
- **Idempotency (`localOrderId`):** the same id sent twice gives 201 then 200 with the same `order_id`. 10 copies sent **in parallel** create exactly one order. Also: the same `localOrderId` from a **different employee** in the same company, and from a different company (must not return the other company's order). `localOrderId` values over 64 chars, with spaces, `../`, or Unicode: 400.
- **Transaction:** force a failure on the 3rd line (for example a bad sub-item). No order row and no item rows are left behind.
- **Admin placing an order:** without `employee_id` gives 400 (or the field account from migration 014 is used). Check which, and that it matches the app. With another company's employee: 404.
- **Order date:** missing, ISO with `Z`, `+05:30`, no zone, garbage, far future, 1970. Check how `clientTimeIst` stores each one.
- **`GET /api/orders/mine`:** only the current India calendar month. Test an order at 23:59 IST on the last day of the month and at 00:01 IST on the 1st (UTC is 5:30 behind).
- **Delivery:** an empty list, 501 entries, a bad date, a date with and without a zone, an employee delivering someone else's order (404, nothing changed), delivering an already delivered order (is `delivered_on` overwritten? decide and document), and a batch where the last entry is invalid (the whole batch is rolled back).

### 4.2 Attendance and tracking (`services/attendance.js`, `services/tracking.js`, `jobs.js`)
- Check in twice: the second returns "Already checked in" and no second open row exists. Two check-ins **in parallel** leave exactly one open row (the row lock in `openCheckin`).
- Check out without checking in: `success:0`. Check out twice: the second returns `success:0`.
- Coordinates: lat 90.0000001, -90, lng 180, -180.5, `"12.34"` as a string, missing fields, `0,0` (Null Island: accepted? flag it).
- Google Directions failing or timing out at check-out: the check-out still succeeds with distance 0, and the error is logged.
- 11th check-out in an hour: 429.
- **Tracking:** no open check-in gives `{tracking:false, accepted:0}`. 100 points are accepted and 101 give 400. Points recorded **before** the check-in are dropped. Points with a **future** `recorded_at` (clock skew or tampering): are they accepted? Flag it. `recorded_at` missing, garbage, or in another time zone. Accuracy of -1, 1e7, or `null`. After 120 calls in an hour: 429.
- **Live map** (`/api/attendance/live`): shows only company A's punched-in staff. The position used is the newest of a tracking ping, a visit, or the check-in. Staff who checked out disappear.
- **Auto check-out job** (15:30 IST): run `autoCheckoutAll()` directly. Every open check-in is closed, and one failure does not stop the rest.
- **Clean-up job** (03:15 IST): expired refresh tokens and OTPs older than 1 day are deleted, and tracking rows older than 90 days are deleted. Rows near each boundary (89 and 91 days) behave correctly.
- **Report:** month boundaries, an employee with no check-ins, and a check-in open across midnight.

### 4.3 Visits (`services/visits.js`)
- Idempotent on `client_visit_id`: the same id twice gives one row. Two in parallel also give one row (the duplicate-key retry path). Make sure that path cannot recurse forever.
- `punch_out` earlier than `punch_in`, `punch_out` without `punch_in`, a visit to a shop of the wrong outlet type, a visit with no shop.
- `/:id/visits` groups shops under the right check-in day, including a visit exactly at `checkIn` or `checkOut`, and a visit outside every check-in.

### 4.4 Shops, regions and products
- **Shops:** `shop_name` of 50 and 51 chars, whitespace only; invalid mobile/email; lat without lng; `type` of 0, 3 or `"shop"`; idempotent create via `localId` (the replay returns 200, and the duplicate image file is **deleted from disk**); deleting a shop that has orders or visits (FK from migration 008 → clear 409, not 500).
- **Regions:** deleting a region that still has shops or employees gives 409 `REGION_IN_USE`. Duplicate region names. Renaming to an empty name.
- **Products:** creating with sub-items, deleting sub-items that are used in past orders (the orders keep their snapshot), `GET /api/products/report` totals match the orders.

### 4.5 File uploads (`lib/uploads.js`, `routes/files.js`)
- A real JPG, PNG and PDF (PDF only for `id_proofs`): accepted. The file is stored as `<uuid>.<ext>` under `uploads/<folder>/<company_id>/`.
- **Spoofing:** a `.exe` or HTML file sent with `Content-Type: image/jpeg` fails the magic-byte check, gets 400, and the file is **deleted**. A PDF sent to `shop_images`: 400. An SVG containing a script: 400.
- 5 MB + 1 byte: 413/400 and no file left behind. Two files in one request, or a field name other than `image`, or more than 20 fields: rejected.
- A zero-byte file, and a file whose name contains `../../web.config`: the stored name ignores the client filename.
- **File route:** `GET /api/files/shop_images/<A>/<uuid>.jpg` works for company A and gives 404 for company B. Path traversal attempts (`..%2f`, `%2e%2e`, `....//`, absolute paths, a null byte, backslashes, unknown folders, names that are not UUIDs, uppercase extensions) give 400 or 404 and never serve a file. No token: 401. The `Cache-Control` header is `private`.
- The 31st upload in 15 min: 429.
- A failed DB write after a successful upload leaves no orphaned file.

---

## 5. Superadmin panel (`/api/superadmin/*`)

- Login with the right and wrong credentials from `.env`. The 6th attempt in 15 min: 429. The response must not reveal whether the username or the password was wrong.
- The cookie is `httpOnly`, `Secure` in production, and `SameSite` is set. Logout clears it, and the old cookie value stops working.
- CSRF: a POST to `/companies/:id/paid` from another origin with the cookie must be blocked (check CORS and SameSite).
- The Verify and Paid toggles, and payments: invalid company ids, amounts that are negative, zero, have 3 decimals or are huge, and dates that are invalid or in the future.
- **Stored XSS:** a company or admin name of `<img src=x onerror=alert(1)>` registered through the app must render as text in the panel.
- After `is_paid = 0`, that company's app is read-only at once (within the 60 s cache).

---

## 6. General API hardening

- Every route with: a malformed JSON body (400, not 500), a body over the size limit, the wrong `Content-Type`, an array where an object is expected and the reverse, and extra unknown fields (ignored).
- Prototype pollution: `{"__proto__":{"isAdmin":true}}` and `{"constructor":{"prototype":{...}}}` change nothing.
- SQL injection in every string field and query param. All queries must use parameters; grep `services/` for any query built from strings.
- Ids: `0`, `-1`, `1.5`, `1e3`, `0x10`, `"  7 "`, `2147483648`, and very long digit strings. Each is a clean 400 or 404.
- CORS: an origin not in `CORS_ORIGINS` gets no `Access-Control-Allow-Origin`. Preflight works for allowed origins.
- Security headers on responses; `X-Powered-By` removed.
- Rate limits are keyed per user when signed in, so two employees behind one IP do not share a budget. The global backstop is 600/min.
- Unknown routes give a JSON 404. The old legacy routes (`/users`, `/insert`, `/login`, …) must be gone and return 404.
- `docs/openapi.yaml` matches the real routes: list every endpoint that exists in only one of the two.

---

## 7. Database and migrations

- A fresh DB: `up` applies 000–014 cleanly. Running `up` again does nothing.
- `down` for each migration, then `up` again, leaves the schema identical (compare `INFORMATION_SCHEMA` before and after).
- Migrations 008, 009 and 011 on **dirty data**: insert orphan rows, out-of-range values and duplicate emails first. The migration must stop, name the bad rows, and leave nothing half applied. The 011 rollback must give the clear error when the email constraint cannot be restored.
- `--mark-applied 000` on a DB that already has the production schema.
- Check constraints from migration 009 reject bad data written directly through SQL (negative price, quantity 0, and so on).
- Concurrency: two app requests updating the same employee at once; no deadlock is left unhandled (a 5xx is acceptable only if the client retries cleanly).

---

## 8. Flutter app (`frontend/`)

Run on a real Android device and an emulator, on both a small and a large screen.

### 8.1 Sign-in and session (`test/auth/`, `interceptor.dart`, `token_storage.dart`)
- Login screen: the same mobile number formats as in 2.1. The keyboard is numeric. The button is disabled while a request runs, so a double tap sends one OTP.
- OTP screen: paste a 6-digit code, autofill, wrong code, expired code, the locked state (423) shows the remaining time, the resend cooldown, and the back button.
- An unregistered number goes to sign-up. Sign-up opens the admin home straight away. The signup token expiring mid-form (15 min) gives a clear message, not a crash.
- **Refresh interceptor:** fire 5 requests at once with an expired access token. Exactly **one** refresh call is made, and every request is retried once.
- A refresh during airplane mode or a 5xx does **not** sign the user out. Only a 401/403 from the refresh endpoint does.
- Being disabled or removed by an admin while using the app returns the user to login with a clear message within 60 s.
- Kill the app during a refresh, then reopen it: the user is still signed in and the tokens are not corrupted (the serial write queue).
- Log out, then press back: no protected screen is shown.

### 8.2 Offline queue (`data/local/*_dao.dart`)
- In airplane mode: create a shop with a photo, place 3 orders, record 2 visits, check in. Go back online: everything syncs **exactly once**, the order ids match, and the queue empties.
- Turn the network on and off during sync, at the worst moments: after the server got a request but before the app got the reply. When the app replays, there must be no duplicates (idempotency keys).
- An offline order for a product that an admin deleted in the meantime: the error is shown and the queue is not stuck forever.
- An offline action when the company became `is_paid = 0`: a clear message, and the item is not retried forever.
- Device storage full, app killed mid-sync, and app upgraded while items are queued.

### 8.3 Field work
- Location permission: denied, denied forever, "only while using", and approximate location (Android 12+). Device GPS turned off while punched in.
- Background tracking (`location_tracker.dart`): it starts at check-in and **stops** at check-out, at the 15:30 auto check-out, and when the server answers `tracking:false`. Battery saver and Doze mode. The app swiped away. A phone reboot while punched in.
- The device clock set wrong (hours ahead or behind, or a different time zone): what do check-in times, order dates and tracking points show?
- SO and ASM accounts each see only their outlet type in every list and picker.
- Order form: the total shown matches the server total exactly; very large quantities; a decimal price typed as `1,5` on a device with a comma locale.
- Order PDF and print: long shop names, Devanagari text, 200 lines (spanning pages).

### 8.4 Admin screens
- Live locations map with 0, 1 and 50 staff, someone with no ping yet, and auto refresh.
- Employee visits map with a day that has no polyline, a polyline that fails to decode, and a check-in still open.
- Attendance and product reports with empty data, one row, and many rows, across a month boundary.
- Adding an employee with a mobile already in use shows the 409 message. ID proof upload with a large PDF, a camera photo, and a spoofed file.

### 8.5 General app checks
- Dark mode, the largest system font size, a screen reader (TalkBack labels on icon buttons), and landscape mode.
- Slow 2G (throttle the network): every screen shows loading and error states, and nothing spins forever.
- The in-app update prompt (priority 5 is forced).
- There are no secrets in the APK: decompile the release build and grep it for keys.

---

## 9. Landing page and deployment

- `landingPage`: builds with no warnings; Lighthouse performance, accessibility and SEO scores; every link and form works; layout holds at 320 px wide; no console errors.
- `backend/src/pages/privacy.html` and `deleteAc.html` are reachable and match what the Play Store listing says.
- `.github/workflows/ci.yml`, `landing.yml`, `main.yml`: check that the deploy only runs after CI passes, and that no secret is printed in the logs.
- `deploy/service-account.json` and `backend/.env`: confirm they are in `.gitignore` and **were never committed** (`git log --all -- <path>`). Report any secret found in the git history as Critical.
- IIS: `web.config` sets one Node process. Recycling the app pool mid-request leaves no half-written order. The `uploads/` folder cannot be fetched directly by URL, without signing in.

---

## 10. Load and resilience (light)

- 50 concurrent users placing orders for 5 min against the test DB: no 5xx, no duplicate orders, and p95 latency recorded.
- 200 staff sending tracking points every 5 min: DB growth per day and the speed of the `/live` query.
- The process restarting: rate-limit and account caches reset (they are in memory). Note the impact, since a restart lets someone bypass OTP limits.

---

## Deliverables

1. **Test code:** new integration and unit tests in `backend/test/` and `frontend/test/`, with every new test passing or deliberately marked as a known failure with the bug id.
2. **Bug report** (`docs/test-report-<date>.md`): one table row per finding, with id, severity, area, steps to reproduce, expected vs actual result, and suspected file:line. Sort by severity, Critical first.
3. **Coverage:** before and after numbers for `npm run test:integration` and `flutter test --coverage`.
4. **Untested areas:** a short list of anything you could not test, and why (for example, no real device or no Meta sandbox).

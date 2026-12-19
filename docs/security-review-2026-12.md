# Security review: December 2026

Scope: backend API, superadmin panel, Flutter client, repository.
Method: code review against MASTER_PROMPT.md §3.

Every finding is fixed, and each one has a regression test in `backend/test/integration/security.test.js`. The test block is named after the finding ID.

| ID | Severity | Finding | Fix | Test |
|---|---|---|---|---|
| SR-1 | Critical | `POST /login/Createlogin` issued access and refresh tokens for any mobile number, with no OTP check. Anyone could sign in as anyone. | Tokens are issued only by `POST /api/auth/otp/verify` after a correct code. The endpoint is removed. | `SR-1 account takeover via /login/Createlogin` |
| SR-2 | Critical | `send-otp` returned the OTP in its JSON response. | The code is never returned. | `SR-2 OTP disclosed…` |
| SR-3 | High | OTP guessing was bounded only by the send rate (the per-OTP attempt counter reset with every new code). | Per-number escalating lockout: 5 wrong codes locks for 15 minutes, doubling each time up to 24 hours. Returns 423 with Retry-After. Per-IP and per-phone rate limits. | `SR-3 unlimited OTP guessing` |
| SR-4 | Critical | `/superAdmin/*` accepted any valid JWT. App users could list every company, toggle payments and verify companies. | Separate httpOnly cookie with a typed token signed by an HMAC-derived key. App tokens carrying a `typ` claim are rejected, and vice versa. | `SR-4 app token reaches superadmin APIs` |
| SR-5 | Critical | All of `/users/*` (employees, orders, attendance, admin details by mobile), `/upload/*` and `/login/addAdminDetails` needed no sign-in. | Everything under `/api` requires authentication except auth and health. | `SR-5 unauthenticated data access` |
| SR-6 | Critical | `company_id` and `emp_id` came from the URL, so any user could read or change any company's data. | The tenant always comes from the verified token. Every client-supplied id is checked against the company (`services/scope.js`). Role checks per route. | `SR-6 cross-tenant access` |
| SR-7 | High | `GET /upload/EmployeeIdProof/:id/:file` joined raw parameters into a file path (path traversal), with no auth. | `GET /api/files/:folder/:company/:name`: authenticated, allowlisted folder, strict UUID filename, same-company only. | `SR-7 path traversal in file download` |
| SR-8 | Medium | Uploads kept client filenames, trusted the client MIME type and were publicly served. | Generated names, magic-byte type check, 5 MB limit, per-company folders, served only through SR-7's route. | `SR-8 uploads accept any content` |
| SR-9 | High | Refresh tokens were stored in plaintext. Ids were assigned with `MAX(id)+1` (a race). | SHA-256 hashes only, rotation on every refresh, and reuse of a rotated token revokes the whole login family (`refresh_tokens`, migration 001). | `SR-9 refresh tokens stored and reusable` |
| SR-10 | Medium | Disabled users kept working until their token expired. | Live account check on every request (60 s cache) and `sessions_valid_after` (migration 002). Disabling a user revokes their refresh tokens. | `SR-10 disabled users keep working…` |
| SR-11 | High | Company sign-up needed no phone verification, so anyone could register any mobile as a company owner. | `POST /api/auth/register` requires the signup token issued by a verified OTP. Companies start pending approval. | `SR-11 sign-up without phone verification` |
| SR-12 | Medium | Routes returned `err.message` or the raw error object, leaking SQL and driver details. | Central error handler: only deliberate `HttpError` messages reach clients, everything else is a generic 500 and is logged. | `SR-12 internal errors leaked to clients` |

## Other fixes from the same review (no separate test)

- **Client-side OTP bypass:** the app accepted a hard-coded OTP for four demo numbers and then called SR-1's endpoint. Store-review demo accounts are now server-side (`DEMO_MOBILES`/`DEMO_OTP`).
- **Logging and transport:**
  - The Flutter app logged request and response bodies, including OTPs and tokens, in release builds. Logging is now debug-only and never logs bodies.
  - The Google Maps API key was written to logs on every check-out.
  - Production now validates the DB server certificate (`trustServerCertificate` was always on).
- **Exposed data:** employee ID-proof images were committed to git. They are removed from the index; history was not rewritten, so treat existing clones as containing them. iisnode `devErrorsEnabled` was on, sending stack traces to clients.
- **Browser and proxy hardening:**
  - Security headers and a strict CSP are on every response. The panel no longer uses inline handlers.
  - Without `enableXFF`, every client shared one rate-limit bucket.

## Residual risk / follow-ups

- **Git history** still contains the old ID-proof images. Rewrite it with `git filter-repo` if the repository is ever shared beyond the team.
- **Per-process state:** rate limits and the account cache live in process memory. This is fine with one iisnode process; move them to Redis before scaling out.
- **Employee shop removal:** employees can remove any shop of their own company (kept from the legacy app's behaviour). Restrict this if that is not intended.

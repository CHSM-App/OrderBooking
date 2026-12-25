# RetailPulse backend

Node.js (Express 5) API for the RetailPulse field-sales app and the superadmin
web panel, on Microsoft SQL Server. Hosted on IIS through iisnode.

- `app.js`: process entry (iisnode runs this file)
- `src/app.js`: the Express app. `src/routes` handle HTTP, `src/services` hold the SQL and business rules, `src/lib` holds the domain helpers.
- `db/migrations`: the only source of the schema
- API contract: [`../docs/openapi.yaml`](../docs/openapi.yaml)

## Local setup

1. **Install** Node 22 and SQL Server 2019 or later (Express edition is fine) with TCP enabled and mixed authentication.
2. **Create a database and login.** Keep the files in an uncompressed folder:
   ```sql
   CREATE DATABASE retailpulse_dev;
   CREATE LOGIN retailpulse_dev WITH PASSWORD = '<strong password>';
   USE retailpulse_dev; CREATE USER retailpulse_dev FOR LOGIN retailpulse_dev;
   ALTER ROLE db_owner ADD MEMBER retailpulse_dev;
   ```
3. **Configure.** Copy `.env.example` to `.env` and fill it in. Use `DB_TRUST_SERVER_CERT=true` for a local server. Generate `JWT_SECRET_KEY` as the file shows. To sign in without WhatsApp, set `DEMO_MOBILES=9000000001` and `DEMO_OTP=123456`.
4. **Install and migrate:**
   ```sh
   npm ci
   npm run migrate -- up
   ```
5. **Run:** `npm run dev` serves on http://localhost:8000. `GET /api/health` should return `{"status":"ok"}`.

## Tests

```sh
npm run lint
npm test                 # unit tests, no database (coverage gate: 40% lines)
npm run test:integration # unit + integration against a real database
```

`test:integration` deletes every row in the target database, and refuses to run unless the database name contains `test`. Point the `DB_*` variables in your shell at a throwaway database such as `retailpulse_test`. Never use the `.env` database. Tests never read `.env`, and all paid services (WhatsApp, Google Maps, Sentry) are forced off.

CI (`.github/workflows/ci.yml`) runs the same tests against SQL Server 2019 in a container, plus migrations up → down → up.

## Migrations

```sh
npm run migrate -- status
npm run migrate -- up                  # apply everything pending
npm run migrate -- down                # roll back the last one
npm run migrate -- down 005            # roll back 005 and everything after it
npm run migrate -- create add_thing    # scaffold NNN_add_thing.sql + _rollback.sql
```

Rules (MASTER_PROMPT.md §11.6):

- One change per file, with a header comment saying what, why and which module uses it.
- Every statement is guarded (`IF NOT EXISTS`, `COL_LENGTH`) so a re-run is safe.
- Constraints check existing data first and stop with a clear message.
- Never edit a migration that has run anywhere. Fix forward with a new one.

## Deploying

The host pulls the generated `backend` branch; `landing.yml` writes it only after CI passes. On the server:

1. Back up the database.
2. Run these commands:
   ```sh
   git pull origin backend
   npm ci --omit=dev
   npm run migrate -- up
   ```
   On the first deploy of this version, run `npm run migrate -- up --mark-applied 000` before `up`. Migration 000 is the schema that already exists in production.

   Migrations 008, 009 and 011 check existing data. If one stops, it names the bad rows: fix them and run `up` again. Nothing is half-applied.
3. Move the files uploaded before this version once, so old photos and ID proofs keep working:
   ```sh
   node scripts/move-legacy-uploads.js          # dry run, then:
   node scripts/move-legacy-uploads.js --apply
   ```
4. Make sure `.env` has the new variables: `TRUST_PROXY=1`, `CORS_ORIGINS`, `PUBLIC_BASE_URL`, `DEMO_MOBILES` and `DEMO_OTP` (for store review), and optionally `SENTRY_DSN`. Production refuses to start if anything required is missing or weak.
5. Recycle the app pool (or touch `web.config`).

### Next release: hard cut to /api

The legacy routes (`/users`, `/insert`, `/login`, ...) are gone. Ship the backend and the new app on the same day, and publish the app with in-app update priority 5 (forced): `main.yml` → workflow_dispatch → production, priority 5. Everyone signs in again, because old sessions are not carried over.

## Operating notes

- **Logs:** JSON on stdout, plus daily files in `LOG_DIR` (30 kept). Every line carries `req_id`, and `user_id`/`company_id` when the request is authenticated. Look a request up by its `X-Request-Id` response header.
- **One Node process only** (`web.config`: `nodeProcessCountPerApplication=1`). Rate limits, the account cache and the cron jobs live in memory. Move them to a shared store before scaling out.
- **Timestamps:** business times are stored as India wall-clock time, as before (see `src/lib/dates.js`). The new internal tables use UTC.

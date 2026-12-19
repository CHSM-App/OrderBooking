# Sign-in, sign-up and sessions

## Purpose

People sign in with their mobile number and a 6-digit WhatsApp OTP. A new number can register a company, which stays pending until the RetailPulse team approves it in the superadmin panel.

## Flow

1. **Send.** `POST /api/auth/otp/send {mobile_no}`. The response is the same for every number, so it does not reveal whether one is registered. The code is valid for 5 minutes.
2. **Verify.** `POST /api/auth/otp/verify {mobile_no, otp}` has four outcomes:
   - **Registered user:** `{registered: true, accessToken, refreshToken, roleId, user}`.
   - **Unregistered number:** `{registered: false, signupToken}`. The signup token is valid for 15 minutes.
   - **Company pending approval:** 403 with code `COMPANY_PENDING`.
   - **User or company disabled:** 403 with code `ACCOUNT_DISABLED`.
3. **Sign up.** `POST /api/auth/register` with `Authorization: Bearer <signupToken>` creates the company (status: pending) and its owner admin.
4. **Use the API.** Send `Authorization: Bearer <accessToken>`. The access token lasts 1 hour.
5. **Refresh.** `POST /api/auth/refresh {refreshToken}` returns a new pair. The old refresh token stops working.
6. **Sign out.** `POST /api/auth/logout {refreshToken}` revokes that login on the server.

## Rules

- **Lockout.** Every 5 wrong codes for a number lock it for 15 minutes × 2^n, up to 24 hours, and the lock is audit-logged. While locked, sending and verifying both return 423 with `Retry-After`. A correct code clears the counter.
- **Send limits.** At most 3 OTPs per number per 10 minutes, 8 per number per day, and 10 per IP per 15 minutes.
- **Token families.** Each login is one family. Presenting a refresh token that was already rotated revokes the whole family, because it means a stolen or replayed token. The exception is the 30-second grace window, which covers a client that refreshed twice at once.
- **Live account state.** Every request checks, with a 60-second cache:
  - the user is active and the company verified;
  - the token was issued after `sessions_valid_after`.

  Disabling a user, changing their mobile or role, or removing an admin ends their sessions immediately.
- **Subscription gate.** A company the superadmin disabled (`is_paid = 0`) can still read but cannot write. Writes return 403 with code `SUBSCRIPTION_INACTIVE`.
- **Superadmin panel.** The operator signs in with credentials from `.env` and gets a separate httpOnly cookie. App tokens and panel tokens cannot be used in each other's place.
- **Store-review accounts.** Numbers in `DEMO_MOBILES` accept `DEMO_OTP`, and no WhatsApp message is sent.

## App side

- `TokenInterceptor` refreshes once for all concurrent 401s and retries each request once.
- Only a 401/403 from the refresh endpoint signs the user out. Offline or 5xx never does.
- Tokens are kept in secure storage, written through one serial queue.

## Code

- Backend: `src/services/auth.js`, `src/routes/auth.js`, `src/middleware/auth.js`, `src/lib/tokens.js`.
- Schema: migrations 001–003.
- App: `lib/core/network/interceptor.dart`, `lib/screens/login_screen.dart`, `lib/screens/otp_screen.dart`.

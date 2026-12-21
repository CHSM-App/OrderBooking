# Sign-in, sign-up and sessions

## Purpose

People sign in with their mobile number and a 6-digit WhatsApp OTP. A new number can register a company and is signed in straight away. Approval is not required: the company's `is_verified` flag only tells the superadmin panel whether the RetailPulse team has verified it, and blocks nothing.

## Flow

1. **Send.** `POST /api/auth/otp/send {mobile_no}`. The response is the same for every number, so it does not reveal whether one is registered. The code is valid for 5 minutes.
2. **Verify.** `POST /api/auth/otp/verify {mobile_no, otp}` has three outcomes:
   - **Registered user:** `{registered: true, accessToken, refreshToken, roleId, user}`.
   - **Unregistered number:** `{registered: false, signupToken}`. The signup token is valid for 15 minutes.
   - **User disabled:** 403 with code `ACCOUNT_DISABLED`.
3. **Sign up.** `POST /api/auth/register` with `Authorization: Bearer <signupToken>` creates the company (flagged unverified) and its owner admin, and returns a session in the same shape as a registered verify, so the app opens the admin home at once.
4. **Use the API.** Send `Authorization: Bearer <accessToken>`. The access token lasts 1 hour.
5. **Refresh.** `POST /api/auth/refresh {refreshToken}` returns a new pair. The old refresh token stops working.
6. **Sign out.** `POST /api/auth/logout {refreshToken}` revokes that login on the server.

## Rules

- **Lockout.** Every 5 wrong codes for a number lock it for 15 minutes × 2^n, up to 24 hours, and the lock is audit-logged. While locked, sending and verifying both return 423 with `Retry-After`. A correct code clears the counter.
- **Send limits.** At most 3 OTPs per number per 10 minutes, 8 per number per day, and 10 per IP per 15 minutes.
- **Token families.** Each login is one family. Presenting a refresh token that was already rotated revokes the whole family, because it means a stolen or replayed token. The exception is the 30-second grace window, which covers a client that refreshed twice at once.
- **Live account state.** Every request checks, with a 60-second cache:
  - the user is active;
  - the token was issued after `sessions_valid_after`.

  Disabling a user, changing their mobile or role, or removing an admin ends their sessions immediately.
- **Company verification is a flag, not a gate.** `order_book.company.is_verified` (0 = verified, 1 = not yet; legacy inverted values) is set to 1 at sign-up and to 0 by the superadmin's Verify button. Sign-in, refresh and every API call work the same either way. The profile (`user.is_verified`, `/api/auth/me`) carries it for display.
- **Subscription gate.** A company the superadmin disabled (`is_paid = 0`) can still read but cannot write. Writes return 403 with code `SUBSCRIPTION_INACTIVE`.
- **Superadmin panel.** The operator signs in with credentials from `.env` and gets a separate httpOnly cookie. App tokens and panel tokens cannot be used in each other's place.
- **Store-review accounts.** Numbers in `DEMO_MOBILES` accept `DEMO_OTP`, and no WhatsApp message is sent.

## WhatsApp OTP delivery (Meta Cloud API)

Codes go out through the WhatsApp Cloud API (`POST graph.facebook.com/<version>/<phone-number-id>/messages`) as an approved authentication template.

**One-time setup in Meta Business Manager:**

1. Create an **Authentication** template with a **Copy code** button and wait for it to be approved. Its name goes in `WHATSAPP_OTP_TEMPLATE`, and its language in `WHATSAPP_OTP_TEMPLATE_LANG`, exactly as approved (for example `en_US` or `en`).
2. Copy the sender's **Phone number ID** from WhatsApp → API Setup into `WHATSAPP_PHONE_NUMBER_ID`. This is the long numeric ID, not the phone number itself.
3. Create a **System User** with the `whatsapp_business_messaging` permission and generate a permanent token for `WHATSAPP_ACCESS_TOKEN`. The temporary token shown in API Setup expires within 24 hours.
4. Add a payment method to the WhatsApp Business Account. Authentication messages are paid.

**When a code doesn't arrive,** the server log line `OTP send failed` holds Meta's reason and code. The common ones:

| Code | Meaning | Fix |
|---|---|---|
| 190 | Access token expired or invalid | Use a permanent System User token |
| 131030 | Recipient not in the allowed list | The sender is still the test number; add the recipient in API Setup or register a real number |
| 132001 | Template name or language not found | Match the name and language exactly as approved |
| 132000 | Wrong parameter count | The template needs `{{1}}` in the body and a Copy code button; a second body variable needs `WHATSAPP_OTP_PURPOSE` |
| 132018 | A parameter is invalid | The log names it; authentication template values are capped at 15 characters |
| 131047 / 131026 | Message undeliverable | The number has no WhatsApp, or hasn't accepted the latest terms |

A `200` from Meta means the message was **accepted**, not delivered. Delivery failures only show in WhatsApp Manager insights or in delivery webhooks, and no webhooks are set up.

## App side

- `TokenInterceptor` refreshes once for all concurrent 401s and retries each request once.
- Only a 401/403 from the refresh endpoint signs the user out. Offline or 5xx never does.
- Tokens are kept in secure storage, written through one serial queue.

## Code

- Backend: `src/services/auth.js`, `src/routes/auth.js`, `src/middleware/auth.js`, `src/lib/tokens.js`.
- Schema: migrations 001–003.
- App: `lib/core/network/interceptor.dart`, `lib/screens/login_screen.dart`, `lib/screens/otp_screen.dart`.
- Tests, one group per step above:
  - backend `test/integration/auth.test.js` (real DB) and `test/unit/whatsapp.test.js`;
  - app `test/auth/` (`flutter test test/auth`).

// Loaded before every test file (--import). Forces a safe environment no
// matter what a developer's shell or .env contains: test mode (config never
// reads .env), and every paid/external service off.
process.env.NODE_ENV = 'test';
process.env.WHATSAPP_ACCESS_TOKEN = '';
process.env.WHATSAPP_PHONE_NUMBER_ID = '';
process.env.WHATSAPP_OTP_TEMPLATE = '';
process.env.GOOGLE_MAP_DIRECTIONS_API_KEY = '';
process.env.SENTRY_DSN = '';
process.env.FIREBASE_SERVICE_ACCOUNT = '';
process.env.JWT_SECRET_KEY = 'test-secret-that-is-long-enough-0123456789abcdef';
process.env.SUPERADMIN_ID = 'superadmin';
// bcrypt hash of "test-password" (cost 4, tests only).
process.env.SUPERADMIN_PASSWORD_HASH = '$2b$04$NpBuVP77DpwDn/HDudtFzemgndqDGDlGQ3Np5BXKZH4wwKJaS65RS';
// Seeded test users sign in through the demo path (fixed OTP, no WhatsApp).
process.env.DEMO_MOBILES = '9000000001,9000000002,9000000003,9000000008,9000000009,9222222223'; // 08: Shop A (Phase 8 link); 9222222223: settings.test's manager
process.env.DEMO_OTP = '123456';

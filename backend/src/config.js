// Single source of runtime configuration. Validated once at boot: every
// missing/weak value is listed in one message. Production refuses to start
// (fail closed); development and test only warn so local setup stays easy.
// Tests never read .env: a developer's real secrets/API keys must not leak in.
if (process.env.NODE_ENV !== 'test') {
  require('dotenv').config({ path: require('path').join(__dirname, '..', '.env'), quiet: true });
}

const env = process.env;
const NODE_ENVS = ['development', 'production', 'test'];
// Meta WhatsApp Cloud API (OTP delivery).
const WHATSAPP_KEYS = ['WHATSAPP_ACCESS_TOKEN', 'WHATSAPP_PHONE_NUMBER_ID', 'WHATSAPP_OTP_TEMPLATE'];
const WEAK_SECRETS = ['secret', 'changeme', 'password', 'jwtsecret', 'your-secret', 'test'];

function load() {
  const problems = [];
  const nodeEnv = env.NODE_ENV || 'development';
  if (!NODE_ENVS.includes(nodeEnv)) problems.push(`NODE_ENV must be one of ${NODE_ENVS.join(' | ')}`);
  const isProd = nodeEnv === 'production';

  const required = ['DB_USER', 'DB_PASSWORD', 'DB_SERVER', 'DB_NAME', 'JWT_SECRET_KEY',
    'SUPERADMIN_ID', 'SUPERADMIN_PASSWORD_HASH'];
  // Paid/external services are only mandatory where they are actually called.
  if (isProd) required.push(...WHATSAPP_KEYS, 'GOOGLE_MAP_DIRECTIONS_API_KEY');
  for (const k of required) if (!env[k]) problems.push(`${k} is missing`);

  const secret = env.JWT_SECRET_KEY || '';
  if (secret && (secret.length < 32 || WEAK_SECRETS.includes(secret.toLowerCase()))) {
    problems.push('JWT_SECRET_KEY is weak (needs >= 32 chars, not a known default)');
  }

  const corsOrigins = (env.CORS_ORIGINS || 'https://retailpulse.vengurlatech.com')
    .split(',').map(s => s.trim()).filter(Boolean);
  for (const o of corsOrigins) {
    if (o === '*' || !/^https?:\/\/[^/\s]+$/.test(o)) problems.push(`CORS_ORIGINS entry "${o}" must be a full http(s) origin, not *`);
  }

  // Hop count of trusted proxies in front of Node (IIS/iisnode with enableXFF = 1).
  // Too low: every client shares one rate-limit bucket (req.ip = the proxy).
  // Too high: clients can forge X-Forwarded-For and dodge per-IP limits.
  const trustProxy = Number(env.TRUST_PROXY ?? 1);
  if (!Number.isInteger(trustProxy) || trustProxy < 0) problems.push('TRUST_PROXY must be a non-negative integer');

  if (env.WHATSAPP_PHONE_NUMBER_ID && !/^\d+$/.test(env.WHATSAPP_PHONE_NUMBER_ID)) {
    problems.push('WHATSAPP_PHONE_NUMBER_ID must be the numeric Phone number ID from Meta (not the phone number)');
  }
  // Meta caps every authentication-template parameter at 15 characters (error 132018).
  if ((env.WHATSAPP_OTP_PURPOSE || '').length > 15) problems.push('WHATSAPP_OTP_PURPOSE must be at most 15 characters (Meta limit)');
  if (!isProd && !WHATSAPP_KEYS.every(k => env[k])) {
    problems.push(`OTPs cannot be sent until ${WHATSAPP_KEYS.join(', ')} are set (demo numbers still work)`);
  }

  const demoMobiles = (env.DEMO_MOBILES || '').split(',').map(s => s.trim()).filter(Boolean);
  if (demoMobiles.some(m => !/^\d{10}$/.test(m))) problems.push('DEMO_MOBILES must be 10-digit numbers');
  if (demoMobiles.length && !/^\d{6}$/.test(env.DEMO_OTP || '')) problems.push('DEMO_OTP must be 6 digits when DEMO_MOBILES is set');

  // Firebase service-account key (push): the key's JSON itself, or its file's
  // path. Optional: without it there are no pushes.
  let firebase = null;
  const sa = (env.FIREBASE_SERVICE_ACCOUNT || '').trim();
  if (sa) {
    try {
      firebase = JSON.parse(sa.startsWith('{') ? sa : require('fs').readFileSync(sa, 'utf8'));
      if (!firebase.project_id || !firebase.client_email || !firebase.private_key) throw new Error();
    } catch {
      firebase = null;
      problems.push('FIREBASE_SERVICE_ACCOUNT must be a Firebase service-account key: its JSON on one line, or its file path');
    }
  }

  return {
    problems,
    config: {
      nodeEnv,
      isProd,
      isTest: nodeEnv === 'test',
      port: env.PORT || 8000,
      trustProxy,
      corsOrigins,
      publicBaseUrl: (env.PUBLIC_BASE_URL || 'https://retailpulse.vengurlatech.com').replace(/\/$/, ''),
      // App update gate (GET /api/app/version): below min the app must update; below latest it may.
      app: {
        minVersion: env.APP_MIN_VERSION || null,
        latestVersion: env.APP_LATEST_VERSION || null,
        storeUrl: env.APP_STORE_URL || null,
      },
      // The terms version users must have accepted (bump it to ask everyone again).
      termsVersion: env.TERMS_VERSION || '2026-12',
      db: {
        user: env.DB_USER,
        password: env.DB_PASSWORD,
        server: env.DB_SERVER,
        database: env.DB_NAME,
        port: Number(env.DB_PORT) || 1433,
        options: {
          encrypt: true,
          // Validate the server certificate in production (pitfall: MITM on DB
          // traffic). Local/self-signed servers opt out via DB_TRUST_SERVER_CERT=true.
          trustServerCertificate: env.DB_TRUST_SERVER_CERT ? env.DB_TRUST_SERVER_CERT === 'true' : !isProd,
        },
        // Keep a few connections open: each new one pays a TCP + TLS + login
        // handshake to the database before its first query.
        pool: { max: 10, min: 2, idleTimeoutMillis: 300000 },
      },
      jwtSecret: secret,
      superadmin: { id: env.SUPERADMIN_ID, passwordHash: env.SUPERADMIN_PASSWORD_HASH || '' },
      whatsapp: {
        token: env.WHATSAPP_ACCESS_TOKEN,
        phoneNumberId: env.WHATSAPP_PHONE_NUMBER_ID,
        template: env.WHATSAPP_OTP_TEMPLATE,
        language: env.WHATSAPP_OTP_TEMPLATE_LANG || 'en_US',
        purpose: env.WHATSAPP_OTP_PURPOSE || undefined,
        apiVersion: env.WHATSAPP_API_VERSION || 'v23.0',
      },
      // Store-review demo accounts: fixed OTP, no WhatsApp message sent.
      demo: { mobiles: demoMobiles, otp: env.DEMO_OTP },
      firebase,
      googleMapsKey: env.GOOGLE_MAP_DIRECTIONS_API_KEY,
      sentryDsn: env.SENTRY_DSN,
      logDir: env.LOG_DIR || require('path').join(__dirname, '..', 'logs'),
    },
  };
}

const { problems, config } = load();
if (problems.length) {
  const msg = `Configuration problems (see backend/.env.example):\n  - ${problems.join('\n  - ')}`;
  if (config.isProd) {
    console.error(msg);
    process.exit(1);
  } else if (!config.isTest) {
    console.warn(msg);
  }
}

module.exports = config;
module.exports.load = load; // for tests

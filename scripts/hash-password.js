// Usage: node scripts/hash-password.js 'your-strong-password'
// Prints a bcrypt hash to paste into .env as SUPERADMIN_PASSWORD_HASH.
const bcrypt = require('bcrypt');

const password = process.argv[2];
if (!password) {
  console.error("Usage: node scripts/hash-password.js 'your-strong-password'");
  process.exit(1);
}

bcrypt.hash(password, 12).then((hash) => {
  console.log('\nSUPERADMIN_PASSWORD_HASH=' + hash + '\n');
});

// File uploads: uploads/<folder>/<company_id>/<uuid>.<ext>
// The stored name is generated (never the client's filename), the type is
// checked by magic bytes (the client's mimetype is only a hint), and files
// are served only through the authenticated GET /api/files route.
const crypto = require('crypto');
const fs = require('fs');
const path = require('path');
const multer = require('multer');
const config = require('../config');
const { badRequest } = require('./errors');

const ROOT = path.join(__dirname, '..', '..', 'uploads');
const MAX_BYTES = 5 * 1024 * 1024;

const TYPES = {
  jpg: { mimes: ['image/jpeg', 'image/jpg'], magic: [0xff, 0xd8, 0xff] },
  png: { mimes: ['image/png'], magic: [0x89, 0x50, 0x4e, 0x47] },
  pdf: { mimes: ['application/pdf'], magic: [0x25, 0x50, 0x44, 0x46] },
};
// folder -> allowed extensions. The allowlist also guards the file route.
const FOLDERS = {
  shop_images: ['jpg', 'png'],
  id_proofs: ['jpg', 'png', 'pdf'],
  logos: ['jpg', 'png'],
  expense_bills: ['jpg', 'png', 'pdf'],
  pod: ['jpg', 'png'], // proof of delivery (Phase 9 dispatch)
};
const NAME_RE = /^[0-9a-f-]{36}\.(jpg|png|pdf)$/;

function extFor(folder, mimetype) {
  return FOLDERS[folder].find(ext => TYPES[ext].mimes.includes(mimetype));
}

// multer middleware for one file field named "image" (what the app sends).
function single(folder) {
  return multer({
    limits: { fileSize: MAX_BYTES, files: 1, fields: 20 },
    storage: multer.diskStorage({
      destination(req, file, cb) {
        const dir = path.join(ROOT, folder, req.user.company_id);
        fs.mkdir(dir, { recursive: true }, err => cb(err, dir));
      },
      filename(req, file, cb) {
        cb(null, `${crypto.randomUUID()}.${extFor(folder, file.mimetype)}`);
      },
    }),
    fileFilter(req, file, cb) {
      if (!extFor(folder, file.mimetype)) return cb(badRequest(`Only ${FOLDERS[folder].join(', ').toUpperCase()} files are allowed`));
      cb(null, true);
    },
  }).single('image');
}

// Confirms the bytes match the extension; deletes the file and 400s if not.
async function verifyStored(file) {
  if (!file) return;
  const ext = path.extname(file.filename).slice(1);
  const fh = await fs.promises.open(file.path, 'r');
  const head = Buffer.alloc(4);
  try {
    await fh.read(head, 0, 4, 0);
  } finally {
    await fh.close();
  }
  if (!TYPES[ext].magic.every((b, i) => head[i] === b)) {
    await fs.promises.unlink(file.path).catch(() => {});
    throw badRequest('The file content does not match its type');
  }
}

const discard = file => (file ? fs.promises.unlink(file.path).catch(() => {}) : Promise.resolve());

// Public URL stored in the DB; resolves through GET /api/files.
const urlFor = (folder, companyId, filename) => `${config.publicBaseUrl}/api/files/${folder}/${encodeURIComponent(companyId)}/${filename}`;

// For the file route: absolute path, or null if anything is off.
function resolve(folder, companyId, name) {
  if (!FOLDERS[folder] || !NAME_RE.test(name) || !/^[A-Za-z0-9_-]{1,30}$/.test(companyId)) return null;
  if (!FOLDERS[folder].includes(path.extname(name).slice(1))) return null;
  return path.join(ROOT, folder, companyId, name);
}

module.exports = { ROOT, FOLDERS, single, verifyStored, discard, urlFor, resolve };

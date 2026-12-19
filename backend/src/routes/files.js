// Authenticated file access. Replaces the public express.static('uploads') and
// GET /upload/EmployeeIdProof/:id/:file, which joined raw params into a path
// (path traversal) and needed no sign-in for employee ID proofs.
const express = require('express');
const uploads = require('../lib/uploads');
const { badRequest, notFound } = require('../lib/errors');

const router = express.Router();

router.get('/:folder/:companyId/:name', (req, res, next) => {
  const { folder, companyId, name } = req.params;
  const file = uploads.resolve(folder, companyId, name);
  if (!file) throw badRequest('Invalid file path');
  // Another company's file looks exactly like a missing one.
  if (companyId !== req.user.company_id) throw notFound();
  res.set('Cache-Control', 'private, max-age=86400');
  res.sendFile(file, { dotfiles: 'deny' }, err => {
    if (err) next(err.code === 'ENOENT' || err.status === 404 ? notFound() : err);
  });
});

module.exports = router;

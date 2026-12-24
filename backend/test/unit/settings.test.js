const { test } = require('node:test');
const assert = require('node:assert/strict');
const fs = require('fs');
const path = require('path');
const { gstinValid, stateOfGstin, isInterState, STATES } = require('../../src/lib/gst');
const printSettings = require('../../src/lib/printSettings');
const { EVENTS } = require('../../src/lib/audit');

test('gst: GSTIN format, state and checksum', () => {
  assert.equal(gstinValid('27AAPFU0939F1ZV'), true);
  assert.equal(gstinValid('27AAPFU0939F1ZX'), false, 'wrong checksum');
  assert.equal(gstinValid('25AAPFU0939F1ZV'), false, 'no state 25');
  assert.equal(gstinValid('27aapfu0939f1zv'), false, 'callers upper-case first');
  assert.equal(gstinValid(''), false);
  assert.equal(gstinValid(null), false);
  assert.equal(stateOfGstin('27AAPFU0939F1ZV'), '27');
  assert.equal(STATES['27'], 'Maharashtra');
  assert.equal(isInterState('27', '29'), true);
  assert.equal(isInterState('27', '27'), false);
  assert.equal(isInterState('27', null), false, 'unknown shop state = intrastate');
});

test('printSettings: defaults, validation, bad JSON', () => {
  assert.equal(printSettings.parse(null).default_paper, 'a4');
  assert.equal(printSettings.parse('{not json').show_logo, true);
  assert.deepEqual(printSettings.parse(printSettings.normalize({ default_paper: 'a5' }).value).default_paper, 'a5');
  assert.match(printSettings.normalize({ default_paper: 'a3' }).error, /a4 or a5/);
  assert.match(printSettings.normalize({ show_bank: 'yes' }).error, /true or false/);
  assert.match(printSettings.normalize({ bank: { ifsc: 'bad' } }).error, /IFSC/);
  assert.match(printSettings.normalize({ bank: { account_no: '12' } }).error, /6–20 digits/);
  const ok = printSettings.parse(printSettings.normalize({ bank: { ifsc: 'sbin0001234', account_no: '1234 5678' }, extra: 1 }).value);
  assert.equal(ok.bank.ifsc, 'SBIN0001234');
  assert.equal(ok.bank.account_no, '12345678');
  assert.equal(ok.extra, undefined, 'unknown keys dropped');
});

test('audit: EVENTS matches the latest CK_audit_logs_event_type', () => {
  const dir = path.join(__dirname, '..', '..', 'db', 'migrations');
  const latest = fs.readdirSync(dir)
    .filter(f => !f.includes('rollback') && fs.readFileSync(path.join(dir, f), 'utf8').includes('CK_audit_logs_event_type CHECK'))
    .sort().pop();
  const sqlText = fs.readFileSync(path.join(dir, latest), 'utf8');
  const list = sqlText.slice(sqlText.lastIndexOf('CK_audit_logs_event_type CHECK'));
  const inSql = [...list.slice(0, list.indexOf('))')).matchAll(/'([a-z_.]+)'/g)].map(m => m[1]);
  assert.deepEqual(new Set(inSql), EVENTS, `EVENTS vs ${latest}`);
});

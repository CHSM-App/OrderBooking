// settle() against the shared cases in settle_cases.json; the app's
// frontend/test/core/settle_test.dart runs the SAME file through settle.dart.
const { test } = require('node:test');
const assert = require('node:assert/strict');
const cases = require('./settle_cases.json');
const { settle } = require('../../src/lib/settle');

for (const c of cases) {
  test(`settle: ${c.name}`, () => assert.deepEqual(settle(c.entries, c.paid), c.expect));
}

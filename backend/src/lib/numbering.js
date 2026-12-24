// Invoice numbers (FEATURE_PLAN.md Phase 2): '<series>/<yy>/<seq>'.
// The office series prints the company prefix ('INV/26/0001'); each SO's van
// series is V<emp_id> ('V12/26/0001'). yy is the year the financial year
// starts (FY 2026-27 -> 26); every series restarts at 1 each FY (IST, 1 April).
// GST rule 46 allows at most 16 characters: a 6-character prefix gives
// 'ABCDEF/26/0001' (14). Receipts ('RCPT', R<emp>) and credit notes ('CN',
// C<emp>) number the same way (Phase 4).

const OFFICE = 'OFFICE';

// 'YYYY-MM-DD' (an IST business date) -> the FY's start year, two digits.
function fyOf(isoDate) {
  const [y, m] = String(isoDate).slice(0, 10).split('-').map(Number);
  return (m < 4 ? y - 1 : y) % 100;
}

const pad2 = n => String(n).padStart(2, '0');
const format = (label, fy, seq) => `${label}/${pad2(fy)}/${String(seq).padStart(4, '0')}`;

// Per document kind: the office label and the letter of an SO's phone series
// (V12 invoices, R12 receipts, C12 credit notes; one phone holds all three).
const KINDS = {
  invoice: { letter: 'V' },
  receipt: { letter: 'R', office: 'RCPT' },
  credit_note: { letter: 'C', office: 'CN' },
};

const deviceSeries = (kind, empId) => `${KINDS[kind].letter}${empId}`;
const vanSeries = empId => deviceSeries('invoice', empId);

// 'V12/26/0007' -> { series: 'V12', fy: 26, seq: 7 }, or null for anything
// that is not a well-formed phone number of that kind.
function parseDeviceNo(no, kind = 'invoice') {
  const m = new RegExp(`^(${KINDS[kind].letter}\\d{1,9})/(\\d{2})/(\\d{4,7})$`).exec(String(no ?? ''));
  if (!m || m[0].length > 16) return null;
  return { series: m[1], fy: Number(m[2]), seq: Number(m[3]) };
}
const parseVanNo = no => parseDeviceNo(no, 'invoice');

// A number from this employee's phone series for a document dated `date`,
// parsed; null when the format, the series or the financial year is off.
function ownDeviceNo(no, kind, empId, date) {
  const p = parseDeviceNo(no, kind);
  return p && p.series === deviceSeries(kind, empId) && p.fy === fyOf(date) ? p : null;
}

module.exports = { OFFICE, KINDS, fyOf, format, deviceSeries, vanSeries, parseDeviceNo, parseVanNo, ownDeviceNo };

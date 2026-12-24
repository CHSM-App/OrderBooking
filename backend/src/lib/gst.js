// GSTIN checks and state codes. Ported from Billing Software
// (backend/src/gstReports.js STATES/gstinValid, vendorBillMath.js GSTIN_RE).
// The app mirrors STATES for its state picker.

const GSTIN_RE = /^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][0-9A-Z]Z[0-9A-Z]$/;

const STATES = {
  '01': 'Jammu and Kashmir', '02': 'Himachal Pradesh', '03': 'Punjab', '04': 'Chandigarh',
  '05': 'Uttarakhand', '06': 'Haryana', '07': 'Delhi', '08': 'Rajasthan', '09': 'Uttar Pradesh',
  '10': 'Bihar', '11': 'Sikkim', '12': 'Arunachal Pradesh', '13': 'Nagaland', '14': 'Manipur',
  '15': 'Mizoram', '16': 'Tripura', '17': 'Meghalaya', '18': 'Assam', '19': 'West Bengal',
  '20': 'Jharkhand', '21': 'Odisha', '22': 'Chhattisgarh', '23': 'Madhya Pradesh', '24': 'Gujarat',
  '26': 'Dadra and Nagar Haveli and Daman and Diu', '27': 'Maharashtra', '29': 'Karnataka',
  '30': 'Goa', '31': 'Lakshadweep', '32': 'Kerala', '33': 'Tamil Nadu', '34': 'Puducherry',
  '35': 'Andaman and Nicobar Islands', '36': 'Telangana', '37': 'Andhra Pradesh', '38': 'Ladakh',
  '97': 'Other Territory', '99': 'Centre Jurisdiction',
};

const CH = '0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZ';

// Format, a known state, AND the 15th-character checksum (mod 36, weights 1/2).
function gstinValid(g) {
  if (typeof g !== 'string' || !GSTIN_RE.test(g) || !STATES[g.slice(0, 2)]) return false;
  let sum = 0;
  for (let i = 0; i < 14; i++) {
    const p = CH.indexOf(g[i]) * (i % 2 ? 2 : 1);
    sum += Math.floor(p / 36) + (p % 36);
  }
  return CH[(36 - (sum % 36)) % 36] === g[14];
}

// "27AAPFU0939F1ZV" -> "27". Only call with a valid GSTIN.
const stateOfGstin = g => g.slice(0, 2);

// Interstate when both states are known and differ. Unknown on either side
// counts as intrastate (CGST + SGST), the safe default for a local distributor.
const isInterState = (companyState, shopState) =>
  Boolean(companyState && shopState && companyState !== shopState);

module.exports = { GSTIN_RE, STATES, gstinValid, stateOfGstin, isInterState };

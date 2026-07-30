var express = require('express');
var router = express.Router();
require('dotenv').config();


var db = require('../db');
var sql = require('mssql');  // <--- add this line


router.get('/companies', async (req, res) => {
  try {
      console.log("inside companies")
    const result = await db.request()
      .input('operation', 'getAllCompanies')   // 🔥 IMPORTANT
      .execute('sp_super_admin');
    
    res.json(result.recordset);

  } catch (err) {
    console.log(err)
    res.status(500).json({ error: err.message });
  }
});

router.post('/verifyCompany', async (req, res) => {
  try {
    const { company_id } = req.body;  // ✅ not user_id
    const result = await db.request()
      .input('operation', 'verifyCompany')
      .input('company_id', company_id)  // ✅ matches SP parameter
      .execute('sp_super_admin');
    res.json({ success: true });
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

router.get('/employees/:company_id', async (req, res) => {
  try {
    const { company_id } = req.params;

    const result = await db.request()
      .input('operation', 'getEmployeesByCompany')
      .input('company_id', company_id)
      .execute('sp_super_admin');

    console.log(result);
    res.json(result.recordset);

  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});

// ── POST record payment ──
router.post('/recordPayment', async (req, res) => {
  try {
    const { company_id, payment_amount, payment_date } = req.body;
 
    if (!company_id || !payment_amount || !payment_date) {
      return res.status(400).json({ success: false, message: 'company_id, amount_received and payment_date are required' });
    }
 
    const result = await db.request()
      .input('operation',       'recordPayment')
      .input('company_id',      company_id)
      .input('payment_amount', payment_amount)
      .input('payment_date',    payment_date)
      .execute('sp_super_admin');
 
    console.log(result);
    res.json({ success: true, message: 'Payment recorded successfully' });
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});
 
// ── POST toggle user (enable / disable) ──
router.post('/toggleUser', async (req, res) => {
  try {
    const { company_id, is_paid } = req.body;
 
    if (company_id === undefined || is_paid === undefined) {
      return res.status(400).json({ success: false, message: 'company_id and is_paid are required' });
    }
 
    const result = await db.request()
      .input('operation',  'toggleUser')
      .input('company_id', company_id)
      .input('is_paid',    is_paid)     // 1 = enable, 0 = disable
      .execute('sp_super_admin');
 
    console.log(result);
    res.json({ success: true, message: is_paid == 1 ? 'User enabled successfully' : 'User disabled successfully' });
  } catch (err) {
    res.status(500).json({ success: false, error: err.message });
  }
});

module.exports = router;
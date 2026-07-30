const express = require('express');
const router = express.Router();
const jwt = require('jsonwebtoken');
require('dotenv').config();
const auth = require('./middleware/auth');
const db = require('./db'); // your mssql pool wrapper
const crypto = require('crypto');
const path = require('path');

var bodyParser = require('body-parser');
const axios = require('axios');
const bcrypt = require('bcrypt');

function generateRefreshToken() {
  return crypto.randomBytes(64).toString('hex');
}

// Create tokens helper
function createAccessToken(payload) {
  return jwt.sign(payload, process.env.JWT_SECRET_KEY, { expiresIn: '15m' }); // production: 15m
}
function createRefreshTokenPayload(mobile) {
  const token = generateRefreshToken();
  return token;
}


router.post('/Createlogin', async (req, res) => {
  try {
    const { mobile, deviceDetails } = req.body;

    if (!mobile)
      return res.status(400).json({ error: 'Mobile number required' });

    const refreshToken = createRefreshTokenPayload(mobile);
    const expiresAt = new Date(Date.now() + 7 * 24 * 3600 * 1000);

    const result = await db.request()
      .input('operation', 'insert')
      .input('user_mobile', mobile)
      .input('refresh_token', refreshToken)
      .input('device_info', deviceDetails)
      .input('expires_at', expiresAt)
      .execute('ManageRefreshToken');

    const roleId = result.recordset?.[0]?.role_id;

    const accessToken = createAccessToken({
      mobile
    });

    return res.json({
      accessToken,
      refreshToken,
      roleId,
      mobile
    });

  } catch (err) {
    console.error(err);
    return res.status(500).json({ error: err.message });
  }
});

router.post('/refreshAccessToken', async (req, res) => {
  console.log("inside the refreshAccessToken route");
  try {
    const { refreshToken } = req.body;

    if (!refreshToken)
      return res.status(400).json({ error: 'Refresh token required' });

    const result = await db.request()
      .input('operation', 'get')
      .input('refresh_token', refreshToken)
      .execute('ManageRefreshToken');

    const rows = result.recordset || [];


    if (!rows.length)
      return res.status(403).json({ error: 'Invalid refresh token' });

    const row = rows[0];
    const mobile = row.user_mobile;
    const roleId = row.role_id;

    // revoke old
    await db.request()
      .input('operation', 'revoke')
      .input('refresh_token', refreshToken)
      .execute('ManageRefreshToken');

    // create new
    const newAccessToken = createAccessToken({
      mobile
    });

    const newRefreshToken = createRefreshTokenPayload(mobile);

    const newExpiresAt = new Date(Date.now() + 7 * 24 * 3600 * 1000);

    await db.request()
      .input('operation', 'insert')
      .input('user_mobile', mobile)
      .input('refresh_token', newRefreshToken)
      .input('device_info', row.device_info)
      .input('expires_at', newExpiresAt)
      .execute('ManageRefreshToken');


    return res.json({
      accessToken: newAccessToken,
      refreshToken: newRefreshToken,
      roleId,
      mobile
    });

  } catch (err) {
    return res.status(500).json({ error: err.message });
  }
});
router.post('/logout', async (req, res) => {
  try {
    const { refreshToken } = req.body;

    if (!refreshToken) {
      return res.status(400).json({
        success: false,
        message: 'Refresh token required'
      });
    }

    const result = await db.request()
      .input('operation', 'revoke')
      .input('refresh_token', refreshToken)
      .execute('ManageRefreshToken');

    const revokedCount = result.recordset[0]?.revoked_count || 0;

    if (revokedCount > 0) {
      return res.json({
        success: true,
        message: 'Logout successful'
      });
    } else {
      return res.status(400).json({
        success: false,
        message: 'Invalid refresh token or already revoked'
      });
    }

  } catch (err) {
    console.error(err);
    return res.status(500).json({
      success: false,
      message: 'Logout failed'
    });
  }
});


router.get('/checkPhone', async (req, res) => {
  try {
    const { mobile_no } = req.query;

    const result = await db.request()
      .input('operation', 'check_phone')
      .input('mobile_no', mobile_no)
      .execute('sp_admin_login');

    res.json(result.recordset);
  } catch (err) {
    res.status(500).json({ error: err.message });
  }
});



// Add / Update Admin
router.post('/addAdminDetails', async (req, res) => {
	 
  try {
    const {
      admin_id,
      admin_name,
      company_name,
      mobile_no,
      address,
      email,
      gstin_no,
      role_id
    } = req.body;

    const request = db.request();
    const operation = admin_id && admin_id > 0 ? "Update" : "Insert";

    request.input("operation", operation);
    request.input("admin_name", admin_name);
    request.input("company_name", company_name);
    request.input("mobile_no", mobile_no);
    request.input("address", address);
    request.input("email", email);
    request.input("gstin_no", gstin_no);
    request.input("role_id", role_id);

    // Only for update
    if (operation === "Update") {
      request.input("admin_id", admin_id);
    }

    const result = await request.execute("sp_admin_login");

    // 🔥 Get values returned from SP
    const returnedAdminId  = result.recordset?.[0]?.admin_id;
    const returnedCompanyId = result.recordset?.[0]?.company_id;

    return res.status(200).json({
      success: true,
      admin_id: returnedAdminId,
      company_id: returnedCompanyId, // ✅ C00001
      message:
        operation === "Update"
          ? "Admin Details updated successfully"
          : "Admin Details added successfully"
    });

  } catch (err) {
    console.error("Error in /addAdminDetails API:", err);
    return res.status(500).json({
      success: false,
      error: err.message
    });
  }
});


router.post('/send-otp', async (req, res) => {
  let { mobile_no } = req.body;
	let mobile_no_cc = "";
  try {
    // ✅ Normalize mobile number
    mobile_no = mobile_no.toString().trim();

    // Remove spaces / special chars
    mobile_no = mobile_no.replace(/\D/g, '');

    // ✅ Add 91 if not present
    if (!mobile_no.startsWith('91')) {
      mobile_no_cc = '91' + mobile_no;
    }

    // Optional: validate length (India = 12 digits with 91)
    if (mobile_no_cc.length !== 12) {
      return res.status(400).json({
        status: 0,
        message: 'Invalid mobile number'
      });
    }

    // ✅ Generate OTP
    const otp = Math.floor(100000 + Math.random() * 900000).toString();

    // ✅ Send WhatsApp OTP
    const waResponse = await axios.post(
      "https://api2.smsala.com/whatsapp/SendOtp",
      {
        PhoneNumber: mobile_no_cc,
        OtpCode: otp,
        ApiToken: process.env.WHATSAPP_API_TOKEN,
        TemplateId: 463
      }
    );

    if (!waResponse.data || waResponse.data.IsSuccess !== true) {
      return res.status(400).json({
        status: 0,
        message: 'Failed to send OTP via WhatsApp',
        response: waResponse.data
      });
    }

    // ✅ Hash OTP
    const otp_hash = await bcrypt.hash(otp, 10);

    // ✅ Save in DB
    const dbResult = await db.request()
      .input('operation', 'send_otp')
      .input('mobile_no', mobile_no)
      .input('otp_hash', otp_hash)
      .execute('sp_otp');

    if (dbResult.recordset[0].status === 0) {
      return res.status(400).json(dbResult.recordset[0]);
    }

    res.json({
      status: 1,
      message: 'OTP sent successfully',
      otp: otp // ⚠️ remove in production
    });

  } catch (err) {
    res.status(500).json({
      status: 0,
      message: 'Server error',
      error: err?.response?.data || err.message
    });
  }
});
router.post('/verify-otp', async (req, res) => {
  const { mobile_no, otp } = req.body;

  try {
    const result = await db.request()
      .input('operation', 'verify_otp')
      .input('mobile_no', mobile_no)
      .execute('sp_otp');

    const data = result.recordset[0];

    if (data.status === 0) {
      return res.status(400).json(data);
    }

    const isMatch = await bcrypt.compare(otp, data.otp_hash);

    if (!isMatch) {
      // increase attempt
      await db.request()
        .input('operation', 'update_attempt')
        .input('mobile_no', mobile_no)
        .execute('sp_otp');

      return res.status(400).json({
        status: 0,
        message: 'Invalid OTP'
      });
    }

    // mark verified
    await db.request()
      .input('operation', 'mark_verified')
      .input('mobile_no', mobile_no)
      .execute('sp_otp');

    res.json({
      status: 1,
      message: 'OTP verified successfully'
    });

  } catch (err) {
    console.error(err);
    res.status(500).json({ error: 'Server error' });
  }
});



router.get('/privacy', (req, res) => {
  res.sendFile(path.join(__dirname, 'privacy.html'));
});



router.get('/delete', (req, res) => {
  res.sendFile(path.join(__dirname, 'deleteAc.html'));
});

module.exports = router; 
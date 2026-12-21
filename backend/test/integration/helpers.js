// Integration helpers: a known dataset in a real (disposable!) database.
// Requires DB_* env pointing at a test database with migrations applied
// (npm run test:integration does both). Never point this at production:
// reset() deletes every row.
const request = require('supertest');
const { getPool } = require('../../src/db');

const app = require('../../src/app');

const MOBILES = { adminA: '9000000001', empA: '9000000002', empB: '9000000003', newUser: '9000000009' };

async function reset() {
  const pool = await getPool();
  const db = (await pool.request().query('SELECT DB_NAME() AS name')).recordset[0].name;
  if (!/test/i.test(db)) throw new Error(`Refusing to reset database "${db}": its name must contain "test"`);
  await pool.request().batch(`
    UPDATE dbo.admin_login SET field_emp_id = NULL;
    DELETE FROM dbo.audit_logs; DELETE FROM dbo.refresh_tokens; DELETE FROM order_book.auth_lockouts;
    DELETE FROM order_book.otp_verification; DELETE FROM order_book.order_items; DELETE FROM order_book.orders;
    DELETE FROM order_book.payments; DELETE FROM dbo.employee_location; DELETE FROM dbo.employee_tracking; DELETE FROM dbo.employee_checkin;
    DELETE FROM dbo.product_subitems; DELETE FROM dbo.products; DELETE FROM dbo.shop_details;
    DELETE FROM dbo.employee_login; DELETE FROM dbo.admin_login; DELETE FROM dbo.region; DELETE FROM order_book.company;

    INSERT INTO order_book.company (company_id, company_name, is_verified, active_status) VALUES
      ('C00001', N'Alpha Traders', 0, 0), ('C00002', N'Beta Foods', 0, 0);
    INSERT INTO dbo.admin_login (admin_name, mobile_no, role_id, company_id, active_status, is_superadmin)
      VALUES (N'Asha Admin', '${MOBILES.adminA}', 1, 'C00001', 0, 1);
    INSERT INTO dbo.region (region_name, company_id) VALUES (N'North', 'C00001'), (N'South', 'C00002');
    DECLARE @rA INT = (SELECT region_id FROM dbo.region WHERE company_id = 'C00001');
    DECLARE @rB INT = (SELECT region_id FROM dbo.region WHERE company_id = 'C00002');
    INSERT INTO dbo.employee_login (emp_name, emp_mobile, role_id, region_id, company_id, active_status, joining_date) VALUES
      (N'Esha A', '${MOBILES.empA}', 2, @rA, 'C00001', 0, '2026-01-01'),
      (N'Ehan B', '${MOBILES.empB}', 2, @rB, 'C00002', 0, '2026-01-01');
    INSERT INTO dbo.shop_details (shop_name, region_id, company_id, active_status, type) VALUES
      (N'Shop A', @rA, 'C00001', 0, 1), (N'Shop B', @rB, 'C00002', 0, 1);
    INSERT INTO dbo.products (product_name, company_id, is_active, quantity_per_box) VALUES
      (N'Tea', 'C00001', 1, 12), (N'Coffee', 'C00002', 1, 6);
    INSERT INTO dbo.product_subitems (product_id, measuring_unit, available_unit, price)
      SELECT product_id, N'g', 250, 100 FROM dbo.products;`);
  require('../../src/middleware/auth').forgetAll();
}

async function ids() {
  const pool = await getPool();
  const one = async q => (await pool.request().query(q)).recordset[0];
  return {
    empA: (await one(`SELECT emp_id AS id FROM dbo.employee_login WHERE emp_mobile = '${MOBILES.empA}'`)).id,
    empB: (await one(`SELECT emp_id AS id FROM dbo.employee_login WHERE emp_mobile = '${MOBILES.empB}'`)).id,
    shopA: (await one("SELECT shop_id AS id FROM dbo.shop_details WHERE company_id = 'C00001'")).id,
    shopB: (await one("SELECT shop_id AS id FROM dbo.shop_details WHERE company_id = 'C00002'")).id,
    productA: (await one("SELECT product_id AS id FROM dbo.products WHERE company_id = 'C00001'")).id,
    productB: (await one("SELECT product_id AS id FROM dbo.products WHERE company_id = 'C00002'")).id,
    subA: (await one("SELECT ps.sub_item_id AS id FROM dbo.product_subitems ps JOIN dbo.products p ON p.product_id = ps.product_id WHERE p.company_id = 'C00001'")).id,
  };
}

// Signs in through the real OTP endpoints (demo numbers use DEMO_OTP).
async function login(mobile) {
  await request(app).post('/api/auth/otp/send').send({ mobile_no: mobile }).expect(200);
  const res = await request(app).post('/api/auth/otp/verify').send({ mobile_no: mobile, otp: '123456' });
  return res.body;
}

const bearer = token => ({ Authorization: `Bearer ${token}` });

module.exports = { app, request, reset, ids, login, bearer, MOBILES };

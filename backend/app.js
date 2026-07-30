const express = require('express');
const path = require('path');
const app = express();
const cors = require('cors');
const cookieParser = require('cookie-parser');
const protect = require('./routes/middleware/protect');
const { createBatches, callGoogleDirections,mergePolylines } = require("./routes/distCal");
const cron = require('node-cron');
app.set('view engine', 'pug');

// ✅ Middleware FIRST
// CORS is restricted to known origins and allows credentials so the superadmin
// web panel can send its httpOnly auth cookie. The Flutter mobile app sends no
// Origin header (native HTTP), so it is unaffected by this allowlist.
const ALLOWED_ORIGINS = [
  'https://orderbooking.vengurlatech.com',
  'http://localhost:5173', // Vite dev server
  'http://localhost:8000', // local backend
];
app.use(
  cors({
    origin(origin, callback) {
      // Allow non-browser clients (mobile app, curl) that send no Origin.
      if (!origin || ALLOWED_ORIGINS.includes(origin)) {
        return callback(null, true);
      }
      return callback(new Error('Not allowed by CORS'));
    },
    credentials: true,
  })
);
app.use(cookieParser());
app.use(express.json());
app.use(express.urlencoded({ extended: true }));

// ✅ Routes
const usersRouter = require('./routes/users');
const insertRouter = require('./routes/insert');
const loginRouter = require('./routes/login');
const indexRouter = require('./routes/index');
const uploadRouter = require('./routes/uploadfile');
const superAdminRouter = require('./routes/superAdmin/superAdmin');
const superAdminLoginRouter = require('./routes/superadmin/login');

var db = require('./routes/db');

app.use('/users', usersRouter);
app.use('/insert', protect, insertRouter);
app.use('/login', loginRouter);
app.use('/index', protect, indexRouter);
app.use('/upload', uploadRouter);
app.use('/superAdmin', protect, superAdminRouter);
app.use('/loginSuperAdmin', superAdminLoginRouter);

app.use('/uploads', express.static('uploads'));
// Serves the built landing page (index.html + /assets) AND the superadmin panel
// (superadmin_login.html, dashboard.html, admin.js) from the same folder.
app.use(express.static(path.join(__dirname, 'public')));






async function processActiveEmployeeRoutes() {
  try {

    // 1️⃣ Get route points for all active employees
    const result = await db.request()
      .input('operation', 'get_employee_route')
      .execute('sp_employee_checkin');

    const rows = result.recordset;

    if (!rows || rows.length === 0) {
      return { message: "No active employees found" };
    }

    // 2️⃣ Group coordinates by employee
    const employeeRoutes = {};

    rows.forEach(row => {
      if (!employeeRoutes[row.emp_id]) {
        employeeRoutes[row.emp_id] = [];
      }

      employeeRoutes[row.emp_id].push({
        lat: row.latitude,
        lng: row.longitude
      });
    });

    // 3️⃣ Process each employee
    for (const emp_id in employeeRoutes) {

      const coordinates = employeeRoutes[emp_id];
      const googleCoords = coordinates.map(c => `${c.lat},${c.lng}`);

      let totalDistance = 0;
      let totalTime = 0;
      let totalDistanceKm = 0;
      let batchPolylines = [];

      if (googleCoords.length >= 2) {

        const batches = createBatches(googleCoords);

        for (const batch of batches) {

          const result = await callGoogleDirections(batch);

          totalDistance += result.distance;
          totalTime += result.duration;

          batchPolylines.push(result.polyline);
        }

        totalDistanceKm = totalDistance / 1000;
      }

      const finalPolyline = batchPolylines.length > 0
        ? mergePolylines(batchPolylines)
        : null;

      // 4️⃣ Get last location
      const lastLocation = coordinates[coordinates.length - 1];

      const latitude = lastLocation.lat;
      const longitude = lastLocation.lng;

      // 5️⃣ Save result in DB
      await db.request()
        .input('operation', 'checkOut')
        .input('emp_id', emp_id)
        .input('latitude', latitude)
        .input('longitude', longitude)
        .input('total_distance_km', totalDistanceKm)
        .input('polyline', finalPolyline)
        .execute('sp_employee_checkin');
    }

    return {
      message: "Employee routes processed and saved successfully"
    };

  } catch (error) {
    console.error(error);
    throw new Error("Failed to process employee routes");
  }
}

cron.schedule('30 15 * * *', async () => {
  try {
    console.log("Cron started:", new Date());

    await processActiveEmployeeRoutes();

    console.log("Cron finished:", new Date());
  } catch (error) {
    console.error('processActiveEmployeeRoutes failed:', error);
  }
}, {
  timezone: "Asia/Kolkata"
});


































const PORT = process.env.PORT || 8000;
app.listen(PORT, function () {
  console.log("Listening on :" + PORT);
});

module.exports = app;

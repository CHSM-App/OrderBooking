var express = require('express');
var router = express.Router();
var db = require('./db');
const sql = require("mssql");

const multer = require("multer");
const path = require("path");
const fs = require("fs-extra");

const { createBatches, callGoogleDirections,mergePolylines } = require("./distCal");
// ✅ Multer Storage (Safe Temp Folder Creation)
const storage = multer.diskStorage({
  destination: async (req, file, cb) => {
    try {
      const tempDir = path.join(__dirname, "..", "uploads", "temp");
      await fs.ensureDir(tempDir); // ensures folder exists
      cb(null, tempDir);
    } catch (err) {
      cb(err);
    }
  },
  filename: (req, file, cb) => {
    const ext = path.extname(file.originalname);
    const randomPart = Math.random().toString(36).slice(2, 6);
    const uniqueName = `shop_${Date.now()}_${randomPart}${ext}`;
    cb(null, uniqueName);
  }
});

// ✅ Optional: Add file validation + size limit
const upload = multer({
  storage,
  limits: { fileSize: 5 * 1024 * 1024 }, // 5MB
  fileFilter: (req, file, cb) => {
    const allowedTypes = ["image/jpeg", "image/png", "image/jpg"];
    if (!allowedTypes.includes(file.mimetype)) {
      return cb(new Error("Only JPG and PNG files are allowed"));
    }
    cb(null, true);
  }
});


const toIST = (date) =>
  new Date(date).toLocaleString("sv-SE", { timeZone: "Asia/Kolkata" });

function istString(dateStr) {
  // Expecting: "2026-02-04T10:15:30"
  return dateStr.replace("T", " ");
}


//Add Employee
router.post('/employee', async (req, res) => {
  try {
    const {
      emp_id,
      emp_name,
      emp_mobile,
      role_id,
      emp_address,
      emp_email,
      region_id,
      image_url,
      id_proof,
      admin_id,
      company_id
    } = req.body;

    //  Validation: Mobile number should not be null or empty
    if (!emp_mobile || emp_mobile.trim() === "") {
      return res.status(400).json({
        success: false,
        message: "Mobile number is required and cannot be null"
      });
    }

    const request = db.request();
    const operation =
      emp_id && emp_id > 0 ? "Update" : "Insert";

    request.input("operation", operation);
    request.input("emp_name", emp_name);
    request.input("emp_mobile", emp_mobile);
    request.input("role_id", role_id);
    request.input("emp_address", emp_address);
    request.input("emp_email", emp_email);
    request.input("region_id", region_id);
    request.input("id_proof", id_proof || null);
    request.input("admin_id", admin_id || null);
    request.input("company_id", company_id || null);

    // 🔥 Only for update
    if (operation === "Update") {
      request.input("emp_id", emp_id);
    }

    const result = await request.execute("sp_employee_login");
    const returnedEmpId = result.recordset?.[0]?.emp_id;

    return res.status(200).json({
      success: true,
      emp_id: returnedEmpId,
      message:
        operation === "Update"
          ? "Employee updated successfully"
          : "Employee added successfully"
    });

  } catch (err) {
    console.error("Error in /employee API:", err);
    return res.status(500).json({
      success: false,
      error: err
    });
  }
});



//add multiple admins
router.post("/addMultipleAdmins", async (req, res) => {
  try {

    const {
      admin_id,
      admin_name,
      mobile_no,
      email,
      company_id,
      role_id,
      is_superadmin
    } = req.body;

    const request = db.request();

    const operation =
      admin_id && admin_id > 0 ? "UpdateAdmin" : "InsertMultipleAdmins";

    request.input("operation", sql.NVarChar, operation);
    request.input("admin_id", sql.Int, admin_id || 0);
    request.input("admin_name", sql.NVarChar, admin_name);
    request.input("mobile_no", sql.NVarChar, mobile_no);
    request.input("email", sql.NVarChar, email);
    request.input("company_id", sql.NVarChar, company_id);
    request.input("role_id", sql.Int, role_id);
    request.input("is_superadmin", sql.Bit, is_superadmin);

    const result = await request.execute("sp_admin_login");

    const response = result.recordset[0];

    res.status(200).json({
      success: response.success,
      message: response.message,
      admin_id: response.admin_id
    });

  } catch (error) {

    console.error("Save Admin Error:", error);

    res.status(500).json({
      success: 0,
      message: "Server error",
      error: error.message
    });
  }
});


router.post('/deleteAdmin/:admin_id', async (req, res) => {
  const { admin_id } = req.params;

  try {
    const request = db.request();

    request.input('operation', sql.NVarChar, 'DeleteAdmin'); // SP operation
    request.input('admin_id', sql.Int, admin_id);

    // Execute your stored procedure
    const result = await request.execute('sp_admin_login');

    res.status(200).json({
      success: 1,
      message: 'Admin deleted successfully',
      data: result.recordset,
    });

  } catch (error) {
    console.error('Delete Admin Error:', error);
    res.status(500).json({
      success: 0,
      message: 'Failed to delete admin',
    });
  }
});

router.post("/addRegion", async (req, res) => {
  try {
    const { region_id, region_name, pincode, district, state, created_by, company_id } = req.body;

    if (!region_name || !company_id) {
      return res.status(400).json({ success: false, message: "region_name and company_id are required" });
    }

    const request = db.request();
    const operation = region_id && region_id > 0 ? "Update" : "Insert";

    request.input("operation", operation);
    request.input("region_name", region_name);
    request.input("pincode", pincode || null);
    request.input("district", district || null);
    request.input("state", state || null);
    request.input("created_by", created_by || null);
    request.input("company_id", company_id);

    if (operation === "Update") request.input("region_id", region_id);

    const result = await request.execute("sp_region");
    const spResult = result.recordset?.[0];

    if (!spResult) {
      return res.status(500).json({ success: false, message: "No response from stored procedure" });
    }

    // Return success or failure based on SP status
    // SP status = 0 -> failure
    // SP status = 1 -> success (even if region used in tables, message includes table names)
    const isSuccess = spResult.status === 1;

    return res.status(200).json({
      success: isSuccess,
      region_id: spResult.region_id || region_id,
      message: spResult.message || (isSuccess ? "Operation completed" : "Something went wrong"),
    });

  } catch (err) {
    console.error("Error in /addRegion API:", err);
    return res.status(500).json({ success: false, message: err.message });
  }
});


// ✅ API
router.post("/addShopDetails", upload.single("image"), async (req, res) => {
  try {

    const {
      shop_name,
      owner_name,
      address,
      mobile_no,
      email,
      region_id,
      created_by,
      company_id,
	latitude,
		longitude,
		type
    } = req.body;

    if (!shop_name || !company_id) {
      console.log("errro")
      return res.status(400).json({ error: "Required fields missing" });
    }

    // =========================
    // 1️⃣ INSERT SHOP FIRST
    // =========================

    const insertRequest = db.request();

    insertRequest.input("operation", "Insert");
    insertRequest.input("shop_name", shop_name);
    insertRequest.input("owner_name", owner_name);
    insertRequest.input("address", address);
    insertRequest.input("mobile_no", mobile_no);
    insertRequest.input("email", email);
    insertRequest.input("latitude", latitude);
	insertRequest.input("longitude", longitude);
    insertRequest.input("region_id", region_id);
    insertRequest.input("created_by", created_by);
    insertRequest.input("company_id", company_id);
    insertRequest.input("shop_image", null);
	      insertRequest.input("type", type);

    const insertResult = await insertRequest.execute("sp_shop_details");

    const shopId = insertResult.recordset?.[0]?.shop_id;

    if (!shopId) {
      return res.status(500).json({ error: "Shop creation failed" });
    }

    let imageUrl = null;

    // =========================
    // 2️⃣ HANDLE IMAGE IF EXISTS
    // =========================

    if (req.file) {

      const shopDir = path.join(
        __dirname,
        "..",
        "uploads",
        "shop_images",
        shopId.toString()
      );

      await fs.ensureDir(shopDir);

      const sourcePath = req.file.path; // safest way
      const destinationPath = path.join(shopDir, req.file.filename);

      await fs.move(sourcePath, destinationPath, { overwrite: true });

      imageUrl = `https://orderbooking.vengurlatech.com/uploads/shop_images/${shopId}/${req.file.filename}`;

      // =========================
      // 3️⃣ UPDATE IMAGE URL
      // =========================

      const updateRequest = db.request();

      updateRequest.input("operation", "UpdateImage");
      updateRequest.input("shop_id", shopId);
      updateRequest.input("shop_image", imageUrl);

      await updateRequest.execute("sp_shop_details");
    }

    return res.status(200).json({
      success: true,
      shop_id: shopId,
      image_url: imageUrl,
      message: "Shop created successfully"
    });

  } catch (err) {

    console.error("Error in /addShopDetails:", err);

    return res.status(500).json({
      success: false,
      error: err.message
    });
  }

});
// Add / Update Product with Sub Types
router.post("/addProduct", async (req, res) => {
  try {
    const {
      product_id,
      product_name,
      created_by,
	quantity_per_box,
      company_id,   // NEW: company_id required
      subtypes // array [{ measuring_unit, available_unit, price }]
    } = req.body;

    // Validation
    if (!product_name ||  !created_by || !company_id) {
      return res.status(400).json({
        success: false,
        error: "product_name,  created_by, and company_id are required"
      });
    }

    // Validate subtypes array
/*    if (!Array.isArray(subtypes) || subtypes.length === 0) {
      return res.status(400).json({
        success: false,
        error: "subtypes must be a non-empty array"
      });
    }*/

    // Validate each subtype has required fields
  /*  for (let i = 0; i < subtypes.length; i++) {
      const subtype = subtypes[i];
      if (!subtype.measuring_unit || subtype.available_unit == null ) {
        return res.status(400).json({
          success: false,
          error: `Invalid subtype at index ${i}: measuring_unit, available_unit are required`
        });
      }
    }*/

    const request = db.request();

    // Determine operation
   // const operation = product_id && product_id > 0 ? "Update" : "InsertWithSubTypes";
const operation = "InsertWithSubTypes";

    request.input("operation", operation);
    request.input("product_id", product_id || null);
    request.input("product_name", product_name);
   request.input("quantity_per_box", quantity_per_box);
    request.input("created_by", created_by);
    request.input("company_id", company_id);  // NEW: pass company_id

    // Convert subtypes array to JSON string
   /* const subtypesJson = JSON.stringify(subtypes);
    request.input("subtypes_json", subtypesJson);*/

    const result = await request.execute("sp_product");

    const returnedProductId = result.recordset?.[0]?.product_id;

    if (!returnedProductId) {
      return res.status(500).json({
        success: false,
        error: "Failed to get product_id from stored procedure"
      });
    }

    return res.status(200).json({
      success: true,
      product_id: returnedProductId,
      message: operation === "Update" ? "Product updated successfully" : "Product added successfully"
    });

  } catch (err) {
    console.error("Error in /addProduct API:", err);
    return res.status(500).json({
      success: false,
      error: err.message ||err || "An error occurred while processing the request"
    });
  }
});



router.post("/addLocation", async (req, res) => {
  try {
    const {
      lat,
      lng,
      punch_out,   // datetime
	  punch_in,
      employee_id,
      accuracy,
      shop_id,
    } = req.body;
	  

    const request = db.request();
    request.input("operation", "INSERT");
    request.input("latitude", lat);
    request.input("longitude", lng);
request.input("punchIn", punch_in);
request.input("punchOut", punch_out);
    request.input("emp_id", employee_id);
    request.input("accuracy", accuracy);
    request.input("shop_id", shop_id);

    const result = await request.execute("sp_employee_location");
    const location_id = result.recordset?.[0]?.location_id;

    return res.status(200).json({
      success: true,
      location_id,
      message: "Location added successfully",
    });

  } catch (err) {
    console.error("Error in /addLocation:", err);
    return res.status(500).json({
      success: false,
      error: err.message,
    });
  }
});


router.post('/addOrder', async (req, res) => {
  try {
    const {
      employee_id,
      shop_id,
      order_date,
      total_price,
	company_id,
      items
    } = req.body;

    // Basic validation (don’t skip this)
    if (!items || !Array.isArray(items) || items.length === 0) {
      return res.status(400).json({
        success: false,
        message: "Order items are required"
      });
    }

    /* -----------------------------
       STEP 1: INSERT ORDER
       ----------------------------- */
    const orderRequest = db.request();
    orderRequest.input("operation", "INSERT_ORDER");
    orderRequest.input("employee_id", employee_id);
    orderRequest.input("shop_id", shop_id);
    orderRequest.input("order_date",  order_date);
    orderRequest.input("order_total_price", total_price);
	orderRequest.input("company_id",company_id); 

    const orderResult = await orderRequest.execute("sp_orders");
    const order_id = orderResult.recordset?.[0]?.order_id;

    if (!order_id) {
      throw new Error("Failed to create order");
    }

    /* -----------------------------
       STEP 2: INSERT ORDER ITEMS
       ----------------------------- */
    for (const item of items) {
      const itemRequest = db.request();

      itemRequest.input("operation", "INSERT_ORDER_ITEM");
      itemRequest.input("order_id", order_id);
      itemRequest.input("product_id", item.product_id);
      itemRequest.input("sub_item_id", item.sub_item_id);
      itemRequest.input("quantity", item.quantity);
      itemRequest.input("price", item.price);
      itemRequest.input("item_total_price", item.total_price);

      await itemRequest.execute("sp_orders");
    }

    return res.status(200).json({
      success: true,
      order_id,
      message: "Order placed successfully"
    });

  } catch (err) {
    console.error("Error in /order API:", err);
    return res.status(500).json({
      success: false,
      error: err.message
    });
  }
});





router.post('/checkIn/:emp_id/:latitude/:longitude', async (req, res) => {
  try {
    const { emp_id, latitude, longitude } = req.params;



    const result = await db.request()
      .input('operation', 'checkIn')
      .input('latitude', latitude)
      .input('longitude', longitude)
      .input('emp_id', emp_id)
      .execute('sp_employee_checkin');

    const { message } = result.recordset;

    return res.status(200).json(result.recordset[0]);

  } catch (err) {
    return res.status(500).json({
      message: 'Something went wrong'
    });
  }
});


router.post('/checkOut/:emp_id/:latitude/:longitude', async (req, res) => {
  console.log('inside check out API');
  try {

    const { emp_id, latitude, longitude } = req.params;

    const coordintaesResult = await db.request()
      .input('operation', 'getLocations')
      .input('emp_id', emp_id)
      .execute('sp_employee_checkin');

    let coordinates = coordintaesResult.recordset.map(row =>
      `${row.latitude},${row.longitude}`
    );

    coordinates.push(`${latitude},${longitude}`);

    let totalDistance = 0;
    let totalTime = 0;
    let totalDistanceKm = 0;

    let batchPolylines = [];

    if (coordinates.length >= 2) {

      const batches = createBatches(coordinates);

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

    // Save in DB
    const checkoutResult = await db.request()
      .input('operation', 'checkOut')
      .input('emp_id', emp_id)
      .input('latitude', latitude)
      .input('longitude', longitude)
      .input('total_distance_km', totalDistanceKm)
      .input('polyline', finalPolyline)
      .execute('sp_employee_checkin');

    const response = checkoutResult.recordset[0];

    return res.status(200).json(response);

  } catch (error) {

    console.error(error);

    res.status(500).json({
      success: false,
      message: error.message
    });

  }

});

router.post("/markDelivered", async (req, res) => {
  try {
    const deliveries = req.body; // expected [{ order_id: 101, delivered_on: "2026-03-11T00:00:00.000Z" }]

    // Validate input
    if (!Array.isArray(deliveries)) {
      return res.status(400).json({
        success: false,
        message: "deliveries must be an array"
      });
    }

    if (deliveries.length === 0) {
      return res.status(400).json({
        success: false,
        message: "deliveries cannot be empty"
      });
    }

    // Validate shape
    const invalid = deliveries.find(d =>
      typeof d !== "object" ||
      d === null ||
      typeof d.order_id !== "number" ||
      !d.delivered_on
    );

    if (invalid) {
      return res.status(400).json({
        success: false,
        message: "Each item must have order_id (number) and delivered_on (ISO string)"
      });
    }

    // Convert array to JSON string
    const jsonString = JSON.stringify(deliveries);
    console.log("JSON String:", jsonString);

    // Execute stored procedure
    const result = await db.request()
      .input("operation", "markDelivered")
      .input("orderIds", jsonString) // same SP param name, now contains objects
      .execute("sp_orders");

    return res.status(200).json({
      success: true,
      message: "Orders marked delivered",
      data: result.recordset
    });
  } catch (error) {
    console.error("Error:", error);

    return res.status(500).json({
      success: false,
      message: error.message
    });
  }
});






module.exports = router; 

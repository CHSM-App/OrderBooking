import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

class AppDatabase {
  static Database? _db;

  static Future<Database> get database async {
    if (_db != null) return _db!;
    _db = await _init();
    return _db!;
  }

  static Future<Database> _init() async {
    final path = join(await getDatabasesPath(), 'offline_queue.db');

    return openDatabase(
      path,
      version: _version,
      // A new install creates the version-10 tables, then takes the same
      // steps as an upgrading one, so both end up with the same columns.
      onCreate: (db, _) async {
        await _createOfflineVisitsTable(db);
        await _createShopsTable(db);
        await _createRegionTable(db);
        await _createProductsTable(db);
        await _createProductSubtypesTable(db);
        await _createOfflineOrdersTable(db);
        await _createOfflineOrdersItemsTable(db);
        await _createOfflineCheckinStatusTable(db);
        await _createDeliveredOrdersTable(db);
        await createEmployeeTable(db);
        await _upgrade(db, 10);
      },
      onUpgrade: (db, oldVersion, _) => _upgrade(db, oldVersion),
    );
  }

  static const _version = 22;

  // One step per version; add new columns here, never in the CREATE TABLEs.
  static Future<void> _upgrade(Database db, int from) async {
    Future<void> add(String table, List<String> columns) async {
      for (final c in columns) {
        await db.execute('ALTER TABLE $table ADD COLUMN $c');
      }
    }

    if (from < 10) {
      try {
        await db.execute('ALTER TABLE products ADD COLUMN quantity_per_box INTEGER');
      } catch (_) {
        // Column may already exist; ignore.
      }
    }
    // 11 (FEATURE_PLAN Phase 0): shop GSTIN and pincode.
    if (from < 11) {
      await add('shops', ['gstin TEXT', 'pincode TEXT']);
    }
    // 12 (Phase 1): units with prices, product tax, price lists, priced orders.
    if (from < 12) {
      await add('shops', ['price_list_id INTEGER']);
      await add('products', ['hsn_code TEXT', 'tax_rate REAL', 'price_inclusive_tax INTEGER DEFAULT 0']);
      await add('product_subtypes', ['price REAL', 'quantity_per_box INTEGER', 'mrp REAL', 'barcode TEXT',
        'stock_qty REAL', 'low_stock_threshold REAL']);
      await add('offline_orders', ['notes TEXT', 'discount_pct REAL DEFAULT 0', 'discount_amount REAL DEFAULT 0',
        'subtotal REAL', 'discount_total REAL', 'tax_amount REAL', 'order_status TEXT', 'cancel_reason TEXT']);
      await add('offline_order_items', ['loose_qty INTEGER DEFAULT 0', 'qty_per_box INTEGER',
        'discount_pct REAL DEFAULT 0', 'discount_amount REAL DEFAULT 0', 'discount_total REAL',
        'tax_rate REAL', 'tax_amount REAL']);
    }
    // 13 (Phase 2): van-sale invoices printed on this phone, queued until
    // they sync. status: pending | synced | attention (refused: see error).
    if (from < 13) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS offline_invoices (
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          local_id TEXT UNIQUE,
          invoice_no TEXT NOT NULL,
          shop_name TEXT,
          invoice_date TEXT NOT NULL,
          total REAL,
          payload TEXT NOT NULL,
          status TEXT NOT NULL,
          error TEXT,
          server_invoice_id INTEGER,
          created_at TEXT NOT NULL
        )
      ''');
      // Invoicing: deliverable once invoiced; line ids to invoice part of an order.
      await db.execute('ALTER TABLE offline_orders ADD COLUMN invoice_id INTEGER');
      await db.execute('ALTER TABLE offline_order_items ADD COLUMN order_item_id INTEGER');
    }
    // 14 (Phase 4): receipts and credit notes share the queue; kind says which.
    if (from < 14) {
      await add('offline_invoices', ["kind TEXT NOT NULL DEFAULT 'invoice'"]);
    }
    // 15 (Phase 9): the distributor that supplies a shop, kept so an admin
    // edit of a cached shop does not clear it.
    if (from < 15) {
      await add('shops', ['distributor_id INTEGER']);
    }
    // 16: what was paid with an order or at its delivery (server's paid_amount).
    if (from < 16) {
      await add('offline_orders', ['paid_amount REAL']);
    }
    // 17: indexes for the lookups (lines by order, orders by server id, the
    // admin cache by company, open orders by shop); every read scanned before.
    if (from < 17) {
      await db.execute('CREATE INDEX IF NOT EXISTS idx_ooi_local_order_id ON offline_order_items(local_order_id)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_oo_server_order_id ON offline_orders(server_order_id)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_oo_company_status ON offline_orders(company_id, status)');
      await db.execute('CREATE INDEX IF NOT EXISTS idx_oo_shop_id ON offline_orders(shop_id)');
    }
    // 18: shop WhatsApp number (apart from the calling number), FSSAI and licence numbers.
    if (from < 18) {
      await add('shops', ['whatsapp_no TEXT', 'fssai_no TEXT', 'licence_no TEXT']);
    }
    // 19: the order's price list (0 = unit prices), and the scheme of a line
    // (a price-0 line without one was given free by hand).
    if (from < 19) {
      await add('offline_orders', ['price_list_id INTEGER']);
      await add('offline_order_items', ['scheme_id INTEGER']);
      // Until now every price-0 line was a scheme's (the form refused 0); mark
      // them so a held one is not taken for a free item added by hand.
      await db.execute('UPDATE offline_order_items SET scheme_id = 0 WHERE price <= 0');
    }
    // 20: an order or visit taken at a shop added offline keeps the shop's
    // local id until the shop has a server id; why the server refused a queued
    // shop or order; a future order's delivery day.
    if (from < 20) {
      await add('offline_orders', ['shop_local_id TEXT', 'sync_error TEXT', 'delivery_date TEXT']);
      await add('shops', ['sync_error TEXT']);
    }
    // 21: an order taken over a call (source 'phone') keeps it while queued.
    if (from < 21) {
      await add('offline_orders', ['source TEXT']);
    }
    // 22: an invoiced order's invoice total, what the shop owes (rounded off).
    if (from < 22) {
      await add('offline_orders', ['invoice_total REAL']);
    }
  }

  /// What this phone still has to send, by kind (only non-zero ones). Checkout
  /// and logout wait until it is empty. Visits and orders the server refused
  /// for good are not counted (no sync can send them; [syncErrors] lists them
  /// and they stay on the phone); a refused shop is, as Edit can fix it.
  static Future<Map<String, int>> pendingSync() async {
    final db = await database;
    final r = (await db.rawQuery('''
      SELECT (SELECT COUNT(*) FROM shops WHERE is_synced = 0) AS shops,
             (SELECT COUNT(*) FROM offline_visits WHERE status IN ('pending', 'syncing') AND retry_count < 5) AS visits,
             (SELECT COUNT(*) FROM offline_orders WHERE status = 'pending' AND sync_error IS NULL) AS orders,
             (SELECT COUNT(*) FROM delivered_orders WHERE status = 'pending') AS deliveries,
             (SELECT COUNT(*) FROM offline_invoices WHERE status IN ('pending', 'attention')) AS bills''')).first;
    return {for (final e in r.entries) if ((e.value as int? ?? 0) > 0) e.key: e.value as int};
  }

  /// Why queued items were refused (shops and orders), to show with the counts.
  static Future<List<String>> syncErrors() async {
    final db = await database;
    final rows = await db.rawQuery('''
      SELECT 'Shop ' || IFNULL(shop_name, '') || ': ' || sync_error AS e FROM shops WHERE is_synced = 0 AND sync_error IS NOT NULL
      UNION ALL
      SELECT 'Order for ' || IFNULL(shop_name, 'a shop') || ' refused, kept on this phone: ' || sync_error
        FROM offline_orders WHERE status = 'pending' AND sync_error IS NOT NULL
      UNION ALL
      SELECT COUNT(*) || ' visit(s) refused by the server, kept on this phone' FROM offline_visits
        WHERE status IN ('pending', 'syncing') AND retry_count >= 5 HAVING COUNT(*) > 0
      UNION ALL
      SELECT 'Bill ' || invoice_no || ': ' || IFNULL(error, '') FROM offline_invoices WHERE status = 'attention'
      UNION ALL
      SELECT 'Order waiting for its shop to sync' FROM offline_orders WHERE status = 'pending' AND IFNULL(shop_id, 0) = 0''');
    return [for (final r in rows) r['e'] as String];
  }

  static Future<void> _createOfflineVisitsTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS offline_visits (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        local_id TEXT UNIQUE,
        server_location_id INTEGER,
        payload TEXT NOT NULL,
        status TEXT NOT NULL,
        retry_count INTEGER DEFAULT 0,
        captured_at TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE UNIQUE INDEX IF NOT EXISTS idx_offline_visits_server_location_id '
      'ON offline_visits(server_location_id)',
    );
  }

  static Future<void> _createShopsTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS shops (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      local_id TEXT UNIQUE,
      server_id INTEGER UNIQUE,
      shop_name TEXT,
      owner_name TEXT,
      address TEXT,
      mobile_no TEXT,
      email TEXT,
      region_id INTEGER,
      created_by INTEGER,
      latitude REAL,
      longitude REAL,
      shop_selfie TEXT,
      company_id TEXT,
        type INTEGER,
      is_synced INTEGER DEFAULT 0,
      is_deleted INTEGER DEFAULT 0,
      sync_action TEXT, -- create | update | delete
      updated_at TEXT
    )
  ''');
  }

  static Future<void> _createRegionTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS offline_regions (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      local_id TEXT UNIQUE,
      server_id INTEGER UNIQUE,
      region_name TEXT,
      pincode TEXT,
      district TEXT,
      state TEXT,
      company_id TEXT,
      created_by INTEGER,
      status TEXT NOT NULL DEFAULT 'synced',
      retry_count INTEGER DEFAULT 0,
      is_deleted INTEGER DEFAULT 0,
      captured_at TEXT NOT NULL,
      updated_at TEXT
    )
  ''');
  }

  static Future<void> _createProductsTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS products (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      local_id TEXT UNIQUE,
      product_id INTEGER UNIQUE,  -- ðŸ”¥ IMPORTANT
      product_name TEXT,
      quantity_per_box INTEGER,
      created_by INTEGER,
      admin_id INTEGER,
      company_id TEXT,
      product_unit TEXT,
      total_price REAL,
      shop_id INTEGER,
      is_synced INTEGER DEFAULT 0,
      updated_at TEXT
    )
  ''');
  }

  static Future<void> _createProductSubtypesTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS product_subtypes (
        sub_item_id INTEGER PRIMARY KEY AUTOINCREMENT,
        local_id TEXT UNIQUE,
        product_local_id TEXT,
        server_product_id INTEGER,
        server_sub_item_id INTEGER,
        measuring_unit TEXT,
        available_unit REAL,
    
        total REAL,
        is_synced INTEGER DEFAULT 0,
        updated_at TEXT,
        is_deleted INTEGER DEFAULT 0,
        delete_retry INTEGER DEFAULT 0
      )
    ''');
  }

  static Future<void> _createOfflineOrdersTable(Database db) async {
    await db.execute('''
      CREATE TABLE offline_orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        local_order_id TEXT UNIQUE,
        server_order_id INTEGER,      
        employee_id INTEGER,
        shop_id INTEGER,
        owner_name TEXT,
         mobile_no TEXT,
        shop_name TEXT,
        emp_name TEXT,
        address TEXT,
        order_date TEXT,
        total_price REAL,
        company_id TEXT,
        status TEXT,                
        is_delivered INTEGER DEFAULT 0,
        retry_count INTEGER DEFAULT 0,
        created_at TEXT
    )
  ''');
  }

  static Future<void> _createOfflineCheckinStatusTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS offline_checkin_status (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        local_id TEXT UNIQUE,
        emp_id INTEGER,
        in_date TEXT,
        in_time TEXT,
        out_date TEXT,
        out_time TEXT,
        checkin_status INTEGER,
        latitude REAL,
        longitude REAL,
        payload TEXT NOT NULL,
        captured_at TEXT NOT NULL
      )
    ''');
  }

  static Future<void> _createDeliveredOrdersTable(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS delivered_orders (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        server_order_id INTEGER UNIQUE,
        status TEXT,
        delivered_on TEXT
      )
    ''');
  }

  static Future<void> _createOfflineOrdersItemsTable(Database db) async {
    await db.execute('''
      CREATE TABLE offline_order_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        local_order_id TEXT,          
        product_id INTEGER,
        sub_item_id INTEGER,
        product_name TEXT,
        product_unit TEXT,
        price REAL,
        quantity INTEGER,
        total_price REAL,
        measuring_unit TEXT
      
    )
  ''');
  }

  static Future<void> createEmployeeTable(Database db) async {
    await db.execute('''
    CREATE TABLE IF NOT EXISTS employee (
      emp_id INTEGER PRIMARY KEY,
      emp_name TEXT,
      emp_mobile TEXT,
      emp_address TEXT,
      emp_email TEXT,
      region_id INTEGER,
      image_url TEXT,
      id_proof TEXT,
      active_status INTEGER,
      joining_date TEXT,
      role_id INTEGER,
      company_id TEXT,
      admin_id INTEGER,
      region_name TEXT,
      company_name TEXT,
      checkin_status INTEGER
    )
  ''');
  }

  static Future<void> clearAllTables() async {
    final db = await database;

    await db.transaction((txn) async {
      await txn.delete('products');
      await txn.delete('product_subtypes');
      await txn.delete('offline_orders');
      await txn.delete('offline_order_items');
      await txn.delete('offline_visits');
      await txn.delete('offline_checkin_status');
      await txn.delete('shops');
      await txn.delete('offline_regions');
      await txn.delete('delivered_orders');
      await txn.delete('offline_invoices');
      await txn.delete('employee');
    });
  }
}











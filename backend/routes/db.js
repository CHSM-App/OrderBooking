// Legacy shim: the old routes call db.request() synchronously. Uses the shared
// config (src/config.js) so the connection settings exist in one place.
// Deleted together with the legacy routes once /api/* replaces them.
const mssql = require('mssql');
const config = require('../src/config');

const db = new mssql.ConnectionPool(config.db);
db.connect().catch(err => console.error('Legacy pool connect failed:', err.message));

module.exports = db;

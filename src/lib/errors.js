// An error the client may see. Anything else thrown in a route becomes a
// generic 500 so SQL/driver messages never leak (they used to: err.message
// was returned verbatim by most routes).
class HttpError extends Error {
  constructor(status, message, code) {
    super(message);
    this.status = status;
    this.code = code;
  }
}

const badRequest = (message, code) => new HttpError(400, message, code);
const notFound = (message = 'Not found') => new HttpError(404, message);
const forbidden = (message = 'Not allowed', code) => new HttpError(403, message, code);
const conflict = (message, code, details) => Object.assign(new HttpError(409, message, code), details && { details });

module.exports = { HttpError, badRequest, notFound, forbidden, conflict };

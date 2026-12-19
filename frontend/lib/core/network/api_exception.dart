import 'package:dio/dio.dart';

/// The server answered and rejected the request (4xx/5xx). [message] is the
/// server's readable `error` field; [code] its machine code (e.g. LOCKED).
class ApiException implements Exception {
  final int status;
  final String message;
  final String? code;

  const ApiException(this.status, this.message, {this.code});

  @override
  String toString() => message;
}

/// The server could not be reached (offline, DNS, timeout). Never a reason to
/// sign the user out — retry later.
class NetworkException implements Exception {
  final String message;

  const NetworkException([this.message = 'No internet connection. Please try again.']);

  @override
  String toString() => message;
}

/// Maps any error from the API layer to [ApiException] / [NetworkException].
Exception toAppException(Object error) {
  if (error is ApiException || error is NetworkException) return error as Exception;
  if (error is DioException) {
    if (error.error is ApiException || error.error is NetworkException) {
      return error.error as Exception;
    }
    final res = error.response;
    if (res == null) return const NetworkException();
    final data = res.data;
    final message = data is Map && data['error'] is String
        ? data['error'] as String
        : 'Something went wrong. Please try again.';
    final code = data is Map && data['code'] is String ? data['code'] as String : null;
    return ApiException(res.statusCode ?? 0, message, code: code);
  }
  return ApiException(0, error.toString());
}

/// A message fit for a snackbar.
String errorMessage(Object error) => toAppException(error).toString();

/// True when retrying cannot help: the server rejected the data itself
/// (4xx other than auth/timeout/rate-limit). Offline sync stops retrying such
/// items; network errors and 5xx are transient and retried later.
bool isPermanentFailure(Object error) {
  final e = toAppException(error);
  return e is ApiException && e.status >= 400 && e.status < 500 && !const {401, 408, 429}.contains(e.status);
}

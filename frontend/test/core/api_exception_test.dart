import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/network/api_exception.dart';

DioException _response(int status, [Object? data]) {
  final options = RequestOptions(path: 'api/orders');
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response(requestOptions: options, statusCode: status, data: data),
  );
}

void main() {
  test('server rejections carry the readable error and code', () {
    final e = toAppException(_response(423, {'error': 'Number locked', 'code': 'LOCKED'}));
    expect(e, isA<ApiException>());
    expect((e as ApiException).status, 423);
    expect(e.code, 'LOCKED');
    expect(errorMessage(_response(400, {'error': 'Invalid OTP'})), 'Invalid OTP');
  });

  test('no response means network, never a rejection', () {
    final offline = DioException(
      requestOptions: RequestOptions(path: 'api/orders'),
      type: DioExceptionType.connectionError,
    );
    expect(toAppException(offline), isA<NetworkException>());
    expect(isPermanentFailure(offline), isFalse);
  });

  test('offline sync only gives up on real 4xx rejections', () {
    expect(isPermanentFailure(_response(400)), isTrue);
    expect(isPermanentFailure(_response(404)), isTrue);
    expect(isPermanentFailure(_response(401)), isFalse, reason: 'refresh and retry');
    expect(isPermanentFailure(_response(429)), isFalse, reason: 'rate limited, retry later');
    expect(isPermanentFailure(_response(500)), isFalse);
    expect(isPermanentFailure(_response(503)), isFalse);
  });
}

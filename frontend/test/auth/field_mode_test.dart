import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:order_booking_app/core/network/token_provider.dart';
import 'package:order_booking_app/core/storage/token_storage.dart';

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test('admin field mode shows the chosen role, survives a refresh, and ends cleanly', () async {
    final tokens = TokenNotifier();
    await tokens.saveTokens('a1', 'r1', 1);
    await TokenStorage.saveValue(TokenStorage.fieldRoleKey, '3');
    await tokens.loadTokens();
    expect(tokens.state.roleId, 3);
    expect(tokens.state.fieldMode, isTrue);

    // A token refresh returns the admin role: the screens keep the chosen one,
    // storage keeps the real one.
    await tokens.saveTokens('a2', 'r2', 1);
    expect(tokens.state.roleId, 3);
    expect((await TokenStorage.getTokens())!['roleId'], '1');

    await TokenStorage.remove(TokenStorage.fieldRoleKey);
    await tokens.loadTokens();
    expect(tokens.state.roleId, 1);
    expect(tokens.state.fieldMode, isFalse);
  });

  test('a field role left in storage never changes an employee', () async {
    final tokens = TokenNotifier();
    await tokens.saveTokens('a1', 'r1', 2);
    await TokenStorage.saveValue(TokenStorage.fieldRoleKey, '3');
    await tokens.loadTokens();
    expect(tokens.state.roleId, 2);
    expect(tokens.state.fieldMode, isFalse);
  });
}

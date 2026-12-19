import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:order_booking_app/core/storage/token_storage.dart';

class TokenState {
  final String? accessToken;
  final String? refreshToken;
  final int? roleId;
  final bool isLoading;

  const TokenState({
    this.roleId,
    this.accessToken,
    this.refreshToken,
    this.isLoading = true,
  });

  bool get isLoggedIn =>
      accessToken != null && refreshToken != null && roleId != 0;

  TokenState copyWith({
    String? accessToken,
    String? refreshToken,
    int? roleId,
    bool? isLoading,
  }) {
    return TokenState(
      roleId: roleId ?? this.roleId,
      accessToken: accessToken ?? this.accessToken,
      refreshToken: refreshToken ?? this.refreshToken,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

// Current access token for code that builds requests outside Dio (image
// widgets). Kept in step with TokenNotifier below.
String? _currentAccessToken;

/// Headers for Image.network: uploaded files (/api/files/...) need the
/// signed-in user's token; other URLs get none.
Map<String, String>? fileHeaders(String url) {
  final token = _currentAccessToken;
  if (token == null || !url.contains('/api/files/')) return null;
  return {'Authorization': 'Bearer $token'};
}

class TokenNotifier extends StateNotifier<TokenState> {
  TokenNotifier() : super(const TokenState());

  @override
  set state(TokenState value) {
    _currentAccessToken = value.accessToken;
    super.state = value;
  }

  /// Load saved tokens at app start
  Future<void> loadTokens() async {
    final tokens = await TokenStorage.getTokens();
    if (tokens != null) {
      state = TokenState(
        accessToken: tokens['accessToken'],
        refreshToken: tokens['refreshToken'],
        roleId: int.tryParse(tokens['roleId'] ?? '0') ?? 0,
        isLoading: false,
      );
    } else {
      state = const TokenState(isLoading: false);
    }
  }

  Future<void> saveTokens(String accessToken, String refreshToken, int roleId) async {
    state = state.copyWith(accessToken: accessToken, refreshToken: refreshToken, roleId: roleId);
    await TokenStorage.saveTokens(accessToken, refreshToken, roleId);
  }

  /// Clear tokens and trigger logout
  Future<void> clearTokens() async {
    state = const TokenState();
    await TokenStorage.clear();
  }
}

final tokenProvider = StateNotifierProvider<TokenNotifier, TokenState>(
  (ref) => TokenNotifier(),
);

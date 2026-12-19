import '../models/token_response.dart';

abstract class AuthRepository {
  Future<TokenResponse> refreshAccessToken(TokenResponse refreshToken);
}

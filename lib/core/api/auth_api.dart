import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/profile.dart';
import 'api_exception.dart';
import 'transport.dart';

/// Result of a username and password login.
sealed class LoginResult {
  const LoginResult();
}

final class LoginSuccess extends LoginResult {
  const LoginSuccess(this.jwt);
  final String jwt;
}

/// The account has TOTP two-factor authentication: finish with
/// [LocalLogin.completeTotp] on the same [LocalLogin].
final class LoginNeedsTotp extends LoginResult {
  const LoginNeedsTotp();
}

/// The account uses a passkey as its second factor, which this app can't
/// complete. The person can use an api key or a signing key instead.
final class LoginNeedsPasskey extends LoginResult {
  const LoginNeedsPasskey();
}

/// A username and password login through Komodo's `/auth` api.
///
/// The second factor step continues the same login session, which Core
/// tracks with a cookie, so one instance handles one login attempt. The
/// cookie is kept in memory only.
class LocalLogin {
  LocalLogin(this.profile, {HttpClient? httpClient})
    : _http = httpClient ?? buildHttpClient(pinnedSha256: profile.pinnedCertSha256);

  final ServerProfile profile;
  final HttpClient _http;
  final List<Cookie> _cookies = [];

  /// Far more than any login answer.
  static const _maxAnswer = 1024 * 1024;

  Future<LoginResult> login(String username, String password) async {
    final res = await _post('/auth/login/LoginLocalUser', {'username': username, 'password': password});
    return _result(res);
  }

  Future<LoginResult> completeTotp(String code) async {
    final res = await _post('/auth/login/CompleteTotpLogin', {'code': code.replaceAll(' ', '')});
    return _result(res);
  }

  Future<LoginResult> completeTotpRecovery(String code) async {
    final res = await _post('/auth/login/CompleteTotpRecoveryLogin', {'code': code.trim()});
    return _result(res);
  }

  LoginResult _result(dynamic res) {
    if (res is Map) {
      if (res['jwt'] is String) return LoginSuccess(res['jwt'] as String);
      final type = res['type'];
      final data = res['data'];
      if (type == 'Jwt' && data is Map && data['jwt'] is String) return LoginSuccess(data['jwt'] as String);
      if (type == 'Totp') return const LoginNeedsTotp();
      if (type == 'Passkey') return const LoginNeedsPasskey();
    }
    throw const ProtocolException("Komodo Core's login answer wasn't understood");
  }

  Future<dynamic> _post(String path, Map<String, dynamic> body) async {
    if (profile.isHttp && !profile.allowInsecureHttp) {
      throw const ClientException('Allow unencrypted HTTP for this server to sign in over http://');
    }
    final uri = profile.address.replace(path: '${profile.address.path}$path');
    try {
      final req = await _http.postUrl(uri).timeout(const Duration(seconds: 20));
      req.followRedirects = false;
      req.headers.contentType = ContentType.json;
      req.cookies.addAll(_cookies);
      final bytes = utf8.encode(jsonEncode(body));
      req.contentLength = bytes.length;
      req.add(bytes);
      final res = await req.close().timeout(const Duration(seconds: 20));
      for (final c in res.cookies) {
        _cookies.removeWhere((e) => e.name == c.name);
        _cookies.add(Cookie(c.name, c.value));
      }
      final text = await readBody(res, max: _maxAnswer).timeout(const Duration(seconds: 20));
      dynamic json;
      try {
        json = text.isEmpty ? null : jsonDecode(text);
      } on FormatException {
        json = null;
      }
      if (res.statusCode >= 200 && res.statusCode < 300) return json;
      final msg = json is Map && json['error'] is String
          ? json['error'] as String
          : 'Sign-in failed (${res.statusCode})';
      if (res.statusCode == 401 || res.statusCode == 403) {
        throw AuthException(msg, status: res.statusCode);
      }
      throw ServerException(msg, status: res.statusCode);
    } catch (e) {
      throw mapIoError(e, uri, pinnedSha256: profile.pinnedCertSha256);
    }
  }

  void dispose() {
    _cookies.clear();
    _http.close(force: true);
  }
}

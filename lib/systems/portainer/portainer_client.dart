import 'dart:convert';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../core/system_client.dart';
import '../core/system_profile.dart';

/// Talks to Portainer: its own API under `/api`, and through it the Docker
/// and Kubernetes APIs of each environment.
class PortainerClient extends SystemClient {
  PortainerClient({required super.profile, required super.credentials, super.keeper, super.httpClient});

  @override
  String get product => 'Portainer';

  @override
  String get prefix => '/api';

  /// Only one of the two is ever sent, and never a cookie: with its session
  /// cookie Portainer refuses writes and consoles without a browser origin.
  @override
  Map<String, String> authHeaders(SystemCredentials c, {required bool write}) {
    if (c.hasToken) return {'X-API-Key': c.tokenSecret!};
    final s = c.session;
    return s == null ? const {} : {'Authorization': 'Bearer ${s.ticket}'};
  }

  /// Marks which node of a swarm a request is for: agents pass it on. It is
  /// written like a parameter, so that every screen can carry it along, and
  /// taken out of the address again here.
  static const nodeKey = '@node';

  /// Asks the agent to do it on a manager of the swarm.
  static const managerKey = '@manager';

  @override
  (Uri, Map<String, String>) route(Uri uri) {
    final node = uri.queryParameters[nodeKey];
    final manager = uri.queryParameters.containsKey(managerKey);
    if (node == null && !manager) return (uri, const {});
    final rest = {...uri.queryParametersAll}
      ..remove(nodeKey)
      ..remove(managerKey);
    return (
      rest.isEmpty ? uri.replace(query: '') : uri.replace(queryParameters: rest),
      {
        if (node != null && node.isNotEmpty) 'X-PortainerAgent-Target': node,
        if (manager) 'X-PortainerAgent-ManagerOperation': '1',
      },
    );
  }

  @override
  dynamic decode(int status, String reason, String text) => decodePortainerAnswer(status, text);

  @override
  Future<void> check(SystemCredentials c) => request('GET', '/users/me', c);

  @override
  Future<String> version() async => J.of(await get('/system/status')).str('Version');

  /// The path of the Docker API of an environment.
  static String docker(int environment, String path) => '/endpoints/$environment/docker$path';

  /// The path of the Kubernetes API of an environment.
  static String kubernetes(int environment, String path) => '/endpoints/$environment/kubernetes$path';
}

/// Reads one answer of Portainer or of the Docker API behind it. Portainer
/// sends `{message, details}`, Docker `{message}`.
dynamic decodePortainerAnswer(int status, String text) {
  const product = 'Portainer';
  refuseRedirect(status, product);
  if (status >= 200 && status < 300) return decodeSystemJson(text, product);
  Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    json = null;
  }
  var message = 'Request failed ($status)';
  if (json is Map) {
    final said = '${json['message'] ?? ''}'.trim(), details = '${json['details'] ?? ''}'.trim();
    // The details say what happened, the message only what was tried.
    if (said.isNotEmpty) message = details.isEmpty || details == said ? said : '$said: $details';
  } else if (text.trim().isNotEmpty && text.length < 500 && !text.trimLeft().startsWith('<')) {
    message = text.trim();
  }
  // 422 is Portainer's answer to a wrong password.
  if (status == 401 || (status == 422 && message.toLowerCase().contains('credentials'))) {
    throw AuthException(message, status: 401);
  }
  if (status == 403) throw AuthException(message, status: 403);
  throw ServerException(message, status: status, product: product);
}

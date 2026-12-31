import 'dart:convert';
import 'dart:io';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../core/system_client.dart';
import '../core/system_profile.dart';

/// What differs between the three Proxmox products on the wire.
enum ProxmoxProduct {
  pve('Proxmox VE', 'PVE', '='),
  pbs('Proxmox Backup Server', 'PBS', ':'),
  pdm('Proxmox Datacenter Manager', 'PDM', ':');

  const ProxmoxProduct(this.label, this.code, this.separator);
  final String label;

  /// In the names of its token header and cookie: `PVEAPIToken`.
  final String code;

  /// Between the id of a token and its secret.
  final String separator;

  /// Datacenter Manager only reads tickets from its host-bound cookie.
  String get cookie => this == pdm ? '__Host-PDMAuthCookie' : '${code}AuthCookie';
}

/// Talks to the API of Proxmox VE, Backup Server or Datacenter Manager,
/// which share their shape: `/api2/json`, form bodies, answers under `data`,
/// tickets with a CSRF token, and API tokens.
class ProxmoxClient extends SystemClient {
  ProxmoxClient(this.kind, {required super.profile, required super.credentials, super.keeper, super.httpClient});

  final ProxmoxProduct kind;

  @override
  String get product => kind.label;

  @override
  String get prefix => '/api2/json';

  @override
  Map<String, String> authHeaders(SystemCredentials c, {required bool write}) {
    if (c.hasToken) {
      return {'Authorization': '${kind.code}APIToken=${c.tokenId}${kind.separator}${c.tokenSecret}'};
    }
    final s = c.session;
    if (s == null) return const {};
    return {
      'Cookie': '${kind.cookie}=${kind == ProxmoxProduct.pdm ? s.ticket : Uri.encodeComponent(s.ticket)}',
      if (write && s.csrf != null) 'CSRFPreventionToken': s.csrf!,
    };
  }

  /// Bodies are form fields. Lists repeat their field, a bool is 1 or 0, and
  /// null is left out. A [JsonBody] is sent as JSON.
  @override
  (ContentType, List<int>) encodeBody(Object body) {
    if (body is JsonBody) return (ContentType.json, utf8.encode(jsonEncode(body.value)));
    final parts = <String>[];
    void add(String key, Object? value) {
      if (value == null) return;
      if (value is Iterable) {
        for (final v in value) {
          add(key, v);
        }
        return;
      }
      final text = value is bool ? (value ? '1' : '0') : '$value';
      parts.add('${Uri.encodeQueryComponent(key)}=${Uri.encodeQueryComponent(text)}');
    }

    (body as Map).forEach((k, v) => add('$k', v));
    return (ContentType('application', 'x-www-form-urlencoded', charset: 'utf-8'), utf8.encode(parts.join('&')));
  }

  @override
  dynamic decode(int status, String reason, String text) => decodeProxmoxAnswer(kind.label, status, reason, text);

  /// A whole answer, for what Proxmox puts beside the data, like changes
  /// that wait.
  Future<dynamic> envelope(String path) async => jsonDecode(utf8.decode(await getBytes(path), allowMalformed: true));

  @override
  Future<void> check(SystemCredentials c) => request('GET', '/version', c);

  @override
  Future<String> version() async {
    final v = J.of(await get('/version'));
    final version = v.str('version'), release = v.str('release');
    // Backup Server and Datacenter Manager split 4.2-1 into two fields.
    return kind == ProxmoxProduct.pve || release.isEmpty || version.contains('-') ? version : '$version.$release';
  }
}

/// A body Proxmox reads as JSON, for the few calls form fields can't express.
class JsonBody {
  const JsonBody(this.value);
  final Object value;
}

/// Reads one answer of a Proxmox product: what is under `data`, or an error
/// with the message it gave. Proxmox VE puts that in the HTTP status line,
/// the others in the body.
dynamic decodeProxmoxAnswer(String product, int status, String reason, String text) {
  refuseRedirect(status, product);
  if (status >= 200 && status < 300) {
    final json = decodeSystemJson(text, product);
    return json is Map ? json['data'] : json;
  }
  Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    json = null;
  }
  var message = reason.trim();
  if (json is Map) {
    final said = json['message'];
    if (said is String && said.trim().isNotEmpty) message = said.trim();
    final errors = json['errors'];
    if (errors is Map && errors.isNotEmpty) {
      message = [
        if (message.isNotEmpty && !message.startsWith('Parameter verification failed')) message,
        for (final e in errors.entries) '${e.key}: ${'${e.value}'.trim()}',
      ].join('. ');
    }
  } else if (text.trim().isNotEmpty && text.length < 2000 && !text.trimLeft().startsWith('<')) {
    message = text.trim();
  }
  // The status line of a proxied command can repeat the method and path.
  if (message.isEmpty) message = 'Request failed ($status)';
  if (status == 401 || status == 403) throw AuthException(_plain(message), status: status);
  // pveproxy's own: another node of the cluster can't be reached.
  if (status == 595 || status == 596) {
    throw NetworkException('The node didn’t answer: $message', timedOut: status == 596, product: 'the node');
  }
  throw ServerException(_plain(message), status: status, product: product);
}

String _plain(String message) {
  if (message.startsWith('binary not installed: /usr/bin/ceph')) return 'Ceph isn’t installed on this node';
  if (message.startsWith('zfsutils-linux not installed')) return 'ZFS isn’t installed on this node';
  final denied = RegExp(r'^Permission check failed \((.+), (.+)\)$').firstMatch(message);
  if (denied != null) return 'Your account lacks ${denied[2]} on ${denied[1]}';
  return message;
}

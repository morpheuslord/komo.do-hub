import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/services.dart';

import '../../core/api/api_exception.dart';
import '../../core/api/transport.dart' show boundedLines;
import '../../core/util/json.dart';
import '../core/system_client.dart';
import '../forms/api_schema.dart';
import '../forms/field_spec.dart';
import 'access.dart' show accessKey, applyAccess;
import 'portainer_client.dart';

/// Portainer's API, for forms and to know what there is. It doesn't
/// describe itself, so this comes with the app: see
/// `tool/portainer_schema.py`.
Future<ApiSchema> loadPortainerSchema() async => ApiSchema([
  ...ApiSchema.fromCache(jsonDecode(await rootBundle.loadString('assets/api/portainer.json'))).all,
  ..._more,
]);

const _admin = [
  'perm',
  '/',
  ['admin'],
];
const _env = '/endpoints/{env}';

/// Calls that its description leaves out or gets wrong.
const _more = <ApiMethod>[
  ApiMethod(
    verb: 'DELETE',
    path: '$_env/association',
    help: 'Forget which edge agent this is',
    fields: [],
    permission: _admin,
  ),
  ApiMethod(verb: 'GET', path: '$_env/docker/v2/browse/ls', help: 'List the files of a volume or the host', fields: []),
  ApiMethod(verb: 'GET', path: '$_env/docker/v2/host/info', help: 'What the host is made of', fields: []),
];

/// What the account may do: everything as an administrator, or what is left
/// for others.
Future<ApiRights> loadPortainerRights(SystemClient client) async {
  final me = J.of(await client.get('/users/me'));
  return ApiRights(
    {
      '/': {if (me.integer('Role') == 1) 'admin': 1 else 'user': 1},
    },
    username: me.str('Username'),
    isToken: client.credentials.hasToken,
  );
}

/// A value in the type the API wants it in.
Object? typed(FieldSpec f, Object? v) {
  if (v is! String) {
    if (v is List && f.item?.kind == FieldKind.integer) return [for (final e in v) int.tryParse('$e') ?? e];
    return v;
  }
  if (f.format == 'json') {
    if (v.trim().isEmpty) return null;
    try {
      return jsonDecode(v);
    } on FormatException {
      throw ClientException('${f.title} isn’t valid JSON');
    }
  }
  return switch (f.kind) {
    FieldKind.integer => int.tryParse(v) ?? v,
    FieldKind.number => num.tryParse(v) ?? v,
    FieldKind.choice when f.format == 'number' => int.tryParse(v) ?? v,
    FieldKind.boolean => v == 'true' || v == '1',
    _ => v,
  };
}

/// Sends one call: what belongs into the address goes there, the rest into
/// a JSON body with real types, and waits where the work goes on after the
/// answer.
Future<dynamic> callPortainer(
  PortainerClient client,
  String verb,
  String path,
  Map<String, Object?> values, {
  required ApiSchema? schema,
}) async {
  final m = schema?.method(verb, path);
  final query = <String, Object?>{}, body = <String, Object?>{};
  final access = values[accessKey];
  for (final e in values.entries) {
    if (e.value == null || e.key == accessKey) continue;
    // Marked to go into the address whatever the call.
    if (e.key.startsWith('@')) {
      query[e.key.startsWith('@?') ? e.key.substring(2) : e.key] = e.value;
      continue;
    }
    final f = m?.field(e.key);
    final v = f == null ? e.value : typed(f, e.value);
    if (v == null) continue;
    if (verb == 'GET' || (m?.query.contains(e.key) ?? false) || (verb == 'DELETE' && f == null)) {
      query[e.key] = v is Map || (v is List && f?.format == 'json') ? jsonEncode(v) : v;
    } else {
      body[e.key] = v;
    }
  }
  final answer = verb == 'GET'
      ? await client.get(path, query: query)
      : await client.send(
          verb,
          path,
          query: query,
          body: m?.oneBody ?? false
              ? body['body']
              : body.isEmpty
              ? null
              : body,
          // Stopping, moving and deleting a stack answer once it is done.
          timeout: const Duration(minutes: 10),
        );
  // Before the wait: it is there already, however its deployment ends.
  if (access is Map<String, Object?>) await applyAccess(client, answer, access);
  if (path.startsWith('/stacks')) await followStack(client, answer, path, query);
  return answer;
}

/// Portainer answers before a stack is deployed. This waits for the end and
/// throws with what went wrong.
Future<void> followStack(PortainerClient client, Object? answer, String path, Map<String, Object?> query) async {
  final id = answer is Map
      ? J.of(answer).integer('Id')
      : int.tryParse(RegExp(r'^/stacks/(\d+)').firstMatch(path)?[1] ?? '') ?? 0;
  if (id == 0 || (answer is Map && J.of(answer).integer('Status') != 3)) return;
  var failures = 0;
  for (var i = 0; i < 600; i++) {
    await Future<void>.delayed(const Duration(seconds: 1, milliseconds: 500));
    final J s;
    try {
      s = J.of(await client.get('/stacks/$id'));
      failures = 0;
    } on NetworkException {
      if (++failures > 20) rethrow;
      continue;
    } on ServerException catch (e) {
      if (e.status == 404) return;
      if (!e.isTransient || ++failures > 20) rethrow;
      continue;
    }
    switch (s.integer('Status')) {
      case 3:
        continue;
      case 4:
        throw ServerException(stackError(s), status: 500, product: client.product);
      default:
        return;
    }
  }
}

/// What the last deployment of a stack ended with, in the server's words.
String stackError(J stack) {
  for (final d in stack.objs('DeploymentStatus').reversed) {
    if (d.str('Message').isNotEmpty) return d.str('Message').trim();
  }
  return 'The deployment failed';
}

/// Reads the lines of a pull, push, build or import, whose failure comes
/// inside an answer that looks fine. [onLine] gets each one.
Future<void> followStream(Stream<List<int>> stream, void Function(J line) onLine) async {
  String? failed;
  await for (final text in boundedLines(const Utf8Decoder(allowMalformed: true).bind(stream), max: 1 << 20)) {
    if (text.trim().isEmpty) continue;
    Object? v;
    try {
      v = jsonDecode(text);
    } on FormatException {
      onLine(J({'stream': text}));
      continue;
    }
    final j = J.of(v);
    if (j.str('error').isNotEmpty) failed = j.str('error');
    onLine(j);
  }
  if (failed != null) throw ServerException(failed.trim(), status: 500, product: 'Docker');
}

/// A random UUID, like a webhook needs.
String newUuid() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = [for (final x in b) x.toRadixString(16).padLeft(2, '0')].join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

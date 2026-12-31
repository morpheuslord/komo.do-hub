import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../state/actions.dart';
import '../core/system_client.dart';
import '../forms/api_schema.dart';
import '../ui/pages.dart';
import 'proxmox_client.dart';
import 'tasks/task_screen.dart';

/// Where API descriptions are kept between starts. They say nothing about
/// a server but its version.
Directory schemaCache = Directory.systemTemp;

/// The API of a Proxmox product as its own server describes it, kept in the
/// app's cache because it is large.
Future<ApiSchema> loadProxmoxSchema(ProxmoxClient client) async {
  final version = (await client.version()).replaceAll(RegExp('[^0-9A-Za-z.-]'), '_');
  final prefix = 'api-${client.kind.name}-';
  final file = File('${schemaCache.path}/$prefix$version.json');
  try {
    if (file.existsSync()) return await compute(_fromCache, await file.readAsString());
  } catch (_) {
    // Cut off, or from another version of the app: read it again.
  }
  final path = client.kind == ProxmoxProduct.pve ? '/pve-docs/api-viewer/apidoc.js' : '/docs/api-viewer/apidoc.js';
  final (schema, cache) = await compute(_fromSource, await client.getPlain(path));
  try {
    final old = DateTime.now().subtract(const Duration(days: 60));
    for (final f in schemaCache.listSync().whereType<File>()) {
      if (f.uri.pathSegments.last.startsWith(prefix) && f.lastModifiedSync().isBefore(old)) f.deleteSync();
    }
    final part = File('${file.path}.part');
    await part.writeAsString(cache);
    await part.rename(file.path);
  } on FileSystemException {
    // Without room for it, it is read again next time.
  }
  return schema;
}

(ApiSchema, String) _fromSource(String source) {
  final s = ApiSchema.parse(source);
  return (s, jsonEncode(s.toCache()));
}

ApiSchema _fromCache(String text) => ApiSchema.fromCache(jsonDecode(text));

Future<ApiRights> loadProxmoxRights(SystemClient client) async {
  final c = client.credentials;
  try {
    final found = await client.get('/access/permissions');
    return ApiRights(
      {
        if (found is Map)
          for (final e in found.entries)
            if (e.value is Map) '${e.key}': (e.value as Map).map((k, v) => MapEntry('$k', v)),
      },
      username: c.hasToken ? c.tokenId.split('!').first : c.username,
      isToken: c.hasToken,
    );
  } on ServerException {
    return ApiRights.unknown;
  } on AuthException catch (e) {
    if (!e.isPermission) rethrow;
    return ApiRights.unknown;
  }
}

// Tasks ---------------------------------------------------------------------

bool isUpid(Object? v) => v is String && (v.startsWith('UPID:') || v.contains('!UPID:'));

/// The path of a task: on its node for Proxmox VE, on the server itself for
/// the others, and through the remote for one Datacenter Manager started.
String taskPath(ProxmoxProduct product, String upid, {String? remoteKind}) {
  final cut = upid.indexOf('!UPID:');
  if (cut > 0) {
    final remote = upid.substring(0, cut);
    // Backup Server's have one field more.
    remoteKind ??= upid.substring(cut).split(':').length > 9 ? 'pbs' : 'pve';
    return '/$remoteKind/remotes/${Uri.encodeComponent(remote)}/tasks/${Uri.encodeComponent(upid)}';
  }
  final parts = upid.split(':');
  final node = product == ProxmoxProduct.pve && parts.length > 1 ? parts[1] : 'localhost';
  return '/nodes/$node/tasks/${Uri.encodeComponent(upid)}';
}

/// Follows a task to its end. Throws with its last words when it failed.
Future<void> followTask(ProxmoxClient client, String upid, {String? remoteKind}) async {
  final path = taskPath(client.kind, upid, remoteKind: remoteKind);
  var wait = const Duration(milliseconds: 700);
  var failures = 0;
  while (true) {
    await Future<void>.delayed(wait);
    if (wait < const Duration(seconds: 4)) wait += const Duration(milliseconds: 300);
    final J s;
    try {
      s = J.of(await client.get('$path/status'));
      failures = 0;
    } on NetworkException {
      if (++failures > 20) rethrow;
      continue;
    } on ServerException catch (e) {
      if (!e.isTransient || ++failures > 20) rethrow;
      continue;
    }
    if (s.str('status') == 'running') continue;
    final end = s.str('exitstatus', 'OK');
    if (end == 'OK' || end.startsWith('WARNINGS')) return;
    throw ServerException(end, status: 500, product: client.product);
  }
}

/// Sends one call and follows the task it starts. The values of a DELETE go
/// in the address, where Proxmox reads them.
Future<dynamic> callProxmox(
  ProxmoxClient client,
  String verb,
  String path,
  Map<String, Object?> values, {
  String? label,
}) async {
  // Form fields can't hold a thing with parts of its own.
  final json = values.values.any((v) => v is Map || (v is List && v.any((e) => e is Map)));
  final sent = {
    for (final e in values.entries)
      if (e.value != null) e.key: e.value is bool && !json ? ((e.value! as bool) ? 1 : 0) : e.value,
  };
  final answer = verb == 'GET' || verb == 'DELETE'
      ? await client.send(verb, path, query: sent)
      : await client.send(
          verb,
          path,
          body: json ? JsonBody(sent) : sent,
          // It asks other servers first, one after the other.
          timeout: Duration(seconds: path.startsWith('/remotes/') ? 200 : 90),
        );
  if (isUpid(answer)) {
    final upid = '$answer';
    if (label != null) {
      showAppMessage(
        '$label started',
        action: ('Show', () => openAnywhere(TaskScreen(system: client.profile.id, upid: upid))),
      );
    }
    await followTask(client, upid);
  }
  return answer;
}

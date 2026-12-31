import 'dart:convert';
import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/state/settings.dart';
import 'package:komodo_hub/systems/core/schema_cache.dart';
import 'package:komodo_hub/systems/core/system_profile.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_api.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';
import 'package:komodo_hub/systems/state/systems.dart';

/// The description a server gives of its API, which its forms are made of.
void main() {
  late HttpServer server;
  late void Function(HttpRequest req) handler;

  setUp(() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      handler(req);
      await req.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  group('the description of an API', () {
    late Directory folder;
    setUp(() => SchemaCache.folder = folder = Directory.systemTemp.createTempSync('schemas'));
    tearDown(() {
      SchemaCache.folder = Directory.systemTemp;
      folder.deleteSync(recursive: true);
    });

    /// A server of the same version as every other, with [field] in its form.
    void describe(String field) => handler = (req) => req.uri.path.endsWith('apidoc.js')
        ? req.response.write(
            'const apiSchema = [{"path":"/x","info":{"PUT":{"parameters":{"properties":{"$field":{"type":"string"}}}}}}];',
          )
        : req.response.write(
            jsonEncode({
              'data': {'version': '9.1'},
            }),
          );
    ProxmoxClient at(String id) => ProxmoxClient(
      ProxmoxProduct.pve,
      profile: SystemProfile(
        id: id,
        type: 'pve',
        name: id,
        address: Uri.parse('http://127.0.0.1:${server.port}'),
        method: SystemAuthMethod.token,
        allowInsecureHttp: true,
      ),
      credentials: const SystemCredentials(username: 'u@pam', tokenId: 'u@pam!a', tokenSecret: 's'),
    );
    Future<List<String>> fields(String id) async => [
      for (final f in (await loadProxmoxSchema(at(id))).method('PUT', '/x')!.fields) f.name,
    ];

    test('of one server never makes the forms of another', () async {
      describe('bad');
      expect(await fields('one'), ['bad']);
      describe('good');
      expect(await fields('two'), ['good']);
      // Each is still read from the phone after that.
      describe('later');
      expect(
        [await fields('one'), await fields('two')],
        [
          ['bad'],
          ['good'],
        ],
      );
    });

    test('goes with its server, and all go when everything is erased', () async {
      describe('a');
      for (final id in ['one', 'two', 'three']) {
        await fields(id);
      }
      final scope = ProviderContainer(overrides: [vaultProvider.overrideWithValue(Vault(MemoryKeyValueStore()))]);
      addTearDown(scope.dispose);
      final systems = scope.read(systemsProvider.notifier);
      await systems.remove('one');
      expect([for (final f in folder.listSync()) f.uri.pathSegments.last]..sort(), [
        'api-three-9.1.json',
        'api-two-9.1.json',
      ]);
      systems.clear();
      expect(folder.listSync(), isEmpty);
    });
  });
}

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:komodo_hub/core/api/api_exception.dart';
import 'package:komodo_hub/core/storage/vault.dart';
import 'package:komodo_hub/state/actions.dart';
import 'package:komodo_hub/state/session.dart';
import 'package:komodo_hub/state/settings.dart';
import 'package:komodo_hub/systems/core/system_client.dart';
import 'package:komodo_hub/systems/core/system_profile.dart';
import 'package:komodo_hub/systems/forms/api_schema.dart';
import 'package:komodo_hub/systems/portainer/portainer_client.dart';
import 'package:komodo_hub/systems/proxmox/proxmox_client.dart';
import 'package:komodo_hub/systems/state/system_api.dart';
import 'package:komodo_hub/systems/state/systems.dart';
import 'package:komodo_hub/ui/theme/theme.dart';

import 'fake_client.dart';
import 'harness.dart';

/// A request the fake got that changes something.
typedef SentCall = ({String verb, String path, Object? body, Map<String, Object?> query});

/// Answers GETs from [answers] by path, and keeps every other request.
mixin FakeAnswers on SystemClient {
  @override
  Future<WebSocket> webSocket(
    String path, {
    Map<String, Object?> query = const {},
    List<String> protocols = const [],
  }) => throw NetworkException('No websocket in a test', product: product);

  Map<String, Object?> get answers;

  /// Paths asked for that have no answer.
  final missing = <String>{};
  final sent = <SentCall>[];

  /// What a write answers, by `VERB path`.
  final results = <String, Object?>{};

  Future<Object?> _answer(String verb, String path, Object? body, [Map<String, Object?> query = const {}]) async {
    if (verb != 'GET') {
      sent.add((verb: verb, path: path, body: body, query: query));
      final r = results['$verb $path'];
      if (r is Exception) throw r;
      return r;
    }
    if (answers.containsKey(path)) {
      final a = answers[path];
      if (a is Exception) throw a;
      return a;
    }
    final task = RegExp(r'/tasks/UPID[^/]+/(log|status)$').firstMatch(path);
    if (task != null && answers.containsKey('*${task[1]}')) return answers['*${task[1]}'];
    missing.add(path);
    throw ServerException('No answer for $path', status: 501, product: product);
  }

  @override
  Future<dynamic> send(
    String method,
    String path, {
    Map<String, Object?> query = const {},
    Object? body,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) => _answer(method, path, body, query);

  @override
  Future<dynamic> request(
    String method,
    String path,
    SystemCredentials? c, {
    Map<String, Object?> query = const {},
    Object? body,
    Map<String, String> headers = const {},
    Duration? timeout,
  }) => _answer(method, path, body);
}

class FakeProxmox extends ProxmoxClient with FakeAnswers {
  FakeProxmox(super.kind, this.answers, {SystemProfile? profile, SystemCredentials? credentials})
    : super(
        profile: profile ?? fakeSystem(kind.name),
        credentials:
            credentials ??
            SystemCredentials(
              username: 'root@pam',
              password: 'x',
              session: SystemSession(
                ticket: 'T',
                csrf: 'C',
                issuedAt: DateTime.now(),
                lifetime: const Duration(hours: 2),
              ),
            ),
      );

  @override
  final Map<String, Object?> answers;

  @override
  Future<dynamic> envelope(String path) async => {'data': await get(path)};
}

class FakePortainer extends PortainerClient with FakeAnswers {
  FakePortainer(this.answers, {SystemProfile? profile})
    : super(
        profile: profile ?? fakeSystem('portainer'),
        credentials: const SystemCredentials(username: 'admin', tokenId: '1/1', tokenSecret: 'x'),
      );

  @override
  final Map<String, Object?> answers;
}

SystemProfile fakeSystem(String type, {String id = 'sys', String name = 'Home lab'}) => SystemProfile(
  id: id,
  type: type,
  name: name,
  address: Uri.parse('https://$type.home.arpa'),
  method: SystemAuthMethod.password,
  username: 'root@pam',
);

class FakeSystems extends SystemsController {
  FakeSystems(this.systems);
  final List<SystemProfile> systems;

  @override
  SystemsState build() => SystemsState(loaded: true, systems: systems);
}

List<Override> systemOverrides(Map<String, SystemClient> clients, {Map<String, ApiSchema> schemas = const {}}) => [
  vaultProvider.overrideWithValue(Vault(MemoryKeyValueStore())),
  initialSettingsProvider.overrideWithValue(const AppSettings(refreshSeconds: 0, liveUpdates: false)),
  sessionProvider.overrideWith(() => FakeSession(FakeKomodoClient())),
  systemsProvider.overrideWith(() => FakeSystems([for (final c in clients.values) c.profile])),
  for (final e in clients.entries) systemClientProvider(e.key).overrideWith((ref) async => e.value),
  for (final e in schemas.entries) apiSchemaProvider(e.key).overrideWith((ref) async => e.value),
];

/// Pumps [screen] with the connections of [clients] open.
Future<void> pumpSystem(
  WidgetTester tester,
  Widget screen,
  Map<String, SystemClient> clients, {
  Map<String, ApiSchema> schemas = const {},
  bool dark = false,
  Size size = const Size(412, 915),
  List<NavigatorObserver> observers = const [],
}) async {
  tester.view.physicalSize = size * 2.625;
  tester.view.devicePixelRatio = 2.625;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    ProviderScope(
      retry: (_, _) => null,
      overrides: systemOverrides(clients, schemas: schemas),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildTheme(Palette.light),
        darkTheme: buildTheme(Palette.dark),
        themeMode: dark ? ThemeMode.dark : ThemeMode.light,
        scaffoldMessengerKey: messengerKey,
        navigatorObservers: observers,
        home: screen,
      ),
    ),
  );
  await settle(tester);
}

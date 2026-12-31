import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../state/actions.dart';
import '../core/system_client.dart';
import '../forms/api_schema.dart';
import '../registry.dart';
import '../ui/session_access.dart';
import 'system_actions.dart';
import 'system_data.dart';
import 'systems.dart';

/// Where a call goes: the variables of its path, like the node.
typedef Place = Map<String, String>;

/// Puts [place] into the variables of [path], encoded.
String fillPath(String path, Place place) => path.replaceAllMapped(
  RegExp(r'\{([\w-]+)\}'),
  (m) => place.containsKey(m[1]) ? Uri.encodeComponent(place[m[1]]!) : m[0]!,
);

/// Everything a connection's API can do, read once per connection.
final apiSchemaProvider = FutureProvider.family<ApiSchema, String>((ref, system) async {
  final client = await ref.watch(systemClientProvider(system).future);
  return systemType(client.profile.type)!.schema(client);
}, retry: (_, _) => null);

/// What the signed-in account may do.
class ApiRightsNotifier extends SystemNotifier<ApiRights> {
  ApiRightsNotifier(this.system);

  @override
  final String system;

  @override
  int get minimumSeconds => 300;

  @override
  Future<ApiRights> load(SystemClient client) => systemType(client.profile.type)!.rights(client);
}

final apiRightsProvider = AsyncNotifierProvider.autoDispose.family<ApiRightsNotifier, ApiRights, String>(
  ApiRightsNotifier.new,
  retry: (_, _) => null,
);

/// The API and the rights of a connection in one, for a screen that only
/// offers what works.
class SystemAccess {
  const SystemAccess(this.schema, this.rights);

  final ApiSchema? schema;
  final ApiRights rights;

  /// Whether this version has the call and the account may use it. Until the
  /// API's description is read nothing is held back.
  bool can(String verb, String path, [Place place = const {}]) {
    final s = schema;
    if (s == null) return true;
    final m = s.method(verb, path);
    return m != null && rights.allows(m, place);
  }

  bool may(String privilege, [String path = '/']) => rights.may(privilege, path);
}

SystemAccess watchAccess(WidgetRef ref, String system) => SystemAccess(
  ref.watch(apiSchemaProvider(system)).value,
  ref.watch(apiRightsProvider(system)).value ?? ApiRights.unknown,
);

/// Something read from a connection, refreshed while the screen is open.
AsyncValue<dynamic> watchGet(WidgetRef ref, String system, String path, [Map<String, Object?> query = const {}]) =>
    ref.watch(systemQueryProvider(SystemQuery(system, path, query)));

Future<void> refreshGet(WidgetRef ref, String system, String path, [Map<String, Object?> query = const {}]) =>
    ref.read(systemQueryProvider(SystemQuery(system, path, query)).notifier).refresh();

/// Runs one call after asking where [confirm] says so, follows it to its end
/// and shows how it went. Returns whether it went well.
///
/// A system can refuse a step to every API token. The person can then sign
/// in for just this step.
Future<bool> runCall(
  BuildContext context, {
  required String system,
  required String verb,
  required String path,
  required String label,
  Map<String, Object?> values = const {},
  String? confirm,
  String? confirmLabel,
  bool destructive = false,
  String? typeToConfirm,
  String? done,
  void Function(Object? answer)? onAnswer,
}) async {
  Object? answer;
  AuthException? refused;
  Future<void> call(SystemClient client) async {
    answer = await systemType(client.profile.type)!.call(client, verb, path, values, label: label);
  }

  var ok = await runSystemAction(
    context,
    SystemAction(
      system: system,
      id: '$verb $path ${values.values.join(',')}',
      label: label,
      confirm: confirm,
      confirmLabel: confirmLabel,
      destructive: destructive,
      typeToConfirm: typeToConfirm,
      done: done ?? '$label finished',
      run: (client) async {
        try {
          await call(client);
          return null;
        } on AuthException catch (e) {
          if (client.credentials.hasToken && systemType(client.profile.type)!.wantsPerson(e)) refused = e;
          rethrow;
        }
      },
    ),
  );
  if (!ok && refused != null && context.mounted) {
    final did =
        await withSession<bool>(
          context,
          system,
          why: 'This step is only allowed to a person who signed in, not to the token the app uses',
          run: (client) async {
            await call(client);
            return true;
          },
        ).onError<SystemException>((e, _) {
          showAppMessage('$label failed: ${e.message}');
          return false;
        });
    ok = did ?? false;
    if (ok) {
      showAppMessage(done ?? '$label finished');
      if (context.mounted) ProviderScope.containerOf(context, listen: false).invalidate(systemQueryProvider);
    }
  }
  if (ok) onAnswer?.call(answer);
  return ok;
}

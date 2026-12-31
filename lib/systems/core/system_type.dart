import 'package:flutter/widgets.dart';

import '../../core/api/api_exception.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/drawings/systems.dart';
import '../forms/api_schema.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import 'system_client.dart';
import 'system_profile.dart';

/// One kind of system the app can manage beside Komodo.
///
/// This is all the shared part knows about Portainer or Proxmox. To add a
/// kind, extend this and add it to `systemTypes` in registry.dart: the
/// control center, the editor, saved sign-ins, automatic sign-in, tokens and
/// certificates then work for it without changes elsewhere.
abstract class SystemType {
  const SystemType();

  /// Saved with each connection, so it never changes.
  String get id;

  /// The product's own name, like "Proxmox VE".
  String get name;

  /// The name where there is room for one word.
  String get shortName => name;

  /// What it looks after, in a few words, for the list to pick from.
  String get summary;

  /// Its mark in that list and on its sign-in page.
  MarkShape get mark;

  IconData get icon;

  /// The port of a fresh installation.
  int get defaultPort;

  /// An address to show as a hint.
  String get example;

  SystemClient client(SystemProfile profile, SystemCredentials credentials, {SystemKeeper? keeper});

  /// Asks the system, without signing in, how it lets people sign in.
  Future<SignInOptions> options(SystemClient anonymous);

  /// Starts a sign-in with a password. Throws an [AuthException] when the
  /// system refuses it.
  Future<SignInStep> signIn(SystemClient anonymous, {required String username, required String password});

  /// The credentials for a token typed in by the person, or a
  /// [FormatException] that says what is wrong with it.
  SystemCredentials token({required String id, required String secret});

  /// How the fields for a token read, and where to make one.
  TokenFields get tokenFields;

  /// Starts a login on the page of an outside provider, for [realm]. It ends
  /// at [returnsTo], an address of this phone.
  Future<BrowserLogin> browserLogin(SystemClient anonymous, SignInRealm realm, {required Uri returnsTo}) =>
      throw ClientException('$name has no outside login');

  /// A longer session from one that still works, without asking the person,
  /// or null when the system has no such thing.
  Future<SystemCredentials?> extend(SystemClient client, SystemCredentials c) async => null;

  /// Making tokens for this app, or null when the system has none.
  TokenMaker? get tokens;

  /// One look at the system for the control center.
  Future<SystemHealth> health(SystemClient client);

  /// The first screen of the system with this connection id.
  Widget home(String systemId);

  /// Every call of its API with its settings, for forms and lists.
  Future<ApiSchema> schema(SystemClient client) async => ApiSchema(const []);

  /// What the signed-in account may do there.
  Future<ApiRights> rights(SystemClient client) async => ApiRights.unknown;

  /// Sends one call of [schema] with the [values] of a form, and returns
  /// once what it started is done. [label] says what it does, for a message
  /// meanwhile.
  Future<dynamic> call(SystemClient client, String verb, String path, Map<String, Object?> values, {String? label}) =>
      verb == 'GET' || verb == 'DELETE'
      ? client.send(verb, path, query: values)
      : client.send(verb, path, body: values, timeout: const Duration(seconds: 90));

  /// Whether a refused token would work as a sign-in of the same person.
  bool wantsPerson(AuthException refusal) => false;

  /// What can be picked for a setting, by its name or format.
  Picker? picker(FieldSpec field) => null;
}

/// How a system lets people sign in, asked before anyone did.
class SignInOptions {
  const SignInOptions({this.methods = SystemAuthMethod.values, this.realms = const [], this.notes = const {}});

  /// The methods it offers, the best one for an app first.
  final List<SystemAuthMethod> methods;

  /// Where accounts live, for a password and for an outside login.
  final List<SignInRealm> realms;

  /// A word on a method, like "LDAP accounts work too".
  final Map<SystemAuthMethod, String> notes;

  List<SignInRealm> get passwordRealms => [
    for (final r in realms)
      if (!r.outside) r,
  ];
  List<SignInRealm> get outsideRealms => [
    for (final r in realms)
      if (r.outside) r,
  ];
}

/// One place accounts live: Linux PAM, the product's own, LDAP, OpenID.
class SignInRealm {
  const SignInRealm({required this.id, required this.label, this.outside = false, this.isDefault = false, this.url});

  /// The part after the @ in a user name, or empty where there are none.
  final String id;
  final String label;

  /// Signs in on another site's page.
  final bool outside;
  final bool isDefault;

  /// The login page, where the system gives it out up front.
  final String? url;
}

/// What a sign-in came to.
sealed class SignInStep {
  const SignInStep();
}

final class SignInDone extends SignInStep {
  const SignInDone(this.credentials);
  final SystemCredentials credentials;
}

/// The password was right and the account wants a second factor.
final class SignInNeedsCode extends SignInStep {
  const SignInNeedsCode({required this.factors, required this.answer, this.others = const []});

  /// The factors the app can take, best first. Can be empty.
  final List<SecondFactor> factors;

  /// Factors the account has that need a browser, in words.
  final List<String> others;

  /// Finishes the sign-in with a code. An [AuthException] means the code was
  /// wrong or the sign-in ran out.
  final Future<SystemCredentials> Function(SecondFactor factor, String code) answer;
}

enum SecondFactor {
  totp('Authenticator app', 'Six digit code'),
  recovery('Recovery key', 'One of your recovery keys'),
  yubico('YubiKey code', 'Touch the key to type its code');

  const SecondFactor(this.label, this.hint);
  final String label;
  final String hint;
}

/// A login on another site's page, shown inside the app.
class BrowserLogin {
  const BrowserLogin({required this.page, required this.state, required this.finish});

  final Uri page;

  /// Made anew by the system for each login. The answer has to carry it.
  final String state;

  final Future<SystemCredentials> Function(Uri answer) finish;
}

class TokenFields {
  const TokenFields({required this.where, this.idLabel, this.idHint, this.secretLabel = 'Token', this.secretHint});

  /// Null when a token has no name to type.
  final String? idLabel;
  final String? idHint;
  final String secretLabel;
  final String? secretHint;

  /// Where to make one in the system's own pages.
  final String where;
}

/// How much a token made for this app may do.
class TokenAccess {
  const TokenAccess({required this.id, required this.label, required this.detail});
  final String id;
  final String label;
  final String detail;
}

/// Makes and deletes tokens for this app on a system.
abstract class TokenMaker {
  const TokenMaker();

  /// From the most to the least a token may do.
  List<TokenAccess> get levels;

  /// Whether a token can end by itself on a date.
  bool get canExpire;

  /// Whether the system wants the password again to make one.
  bool get needsPassword => false;

  /// Makes a token under the account [client] is signed in to. Returns the
  /// credentials with it.
  Future<SystemCredentials> make(
    SystemClient client, {
    required String name,
    required TokenAccess access,
    DateTime? expires,
    String? password,
  });

  /// Deletes the token [c] holds.
  Future<void> delete(SystemClient client, SystemCredentials c);
}

/// How one connection is doing.
class SystemHealth {
  const SystemHealth({
    required this.summary,
    this.version,
    this.cpu,
    this.memory,
    this.disk,
    this.problems = const [],
    this.offline = 0,
  });

  /// Counts in a few words: "3 nodes, 14 of 16 guests running".
  final String summary;
  final String? version;

  /// In percent, or null when the system has no such figure.
  final double? cpu;
  final double? memory;
  final double? disk;

  /// What is wrong, in words. Only outages, not what is off on purpose.
  final List<String> problems;

  /// How many of its machines can't be reached.
  final int offline;

  ServerFigures figures(String name) => ServerFigures(
    name: name,
    cpu: cpu ?? 0,
    memory: memory ?? 0,
    disk: disk ?? 0,
    disks: disk == null ? const [] : [disk!],
    traffic: true,
  );
}

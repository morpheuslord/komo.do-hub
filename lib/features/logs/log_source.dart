import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../state/session.dart';

/// Output in the order it was written, each piece with whether it went to
/// stderr.
typedef LogText = List<(String text, bool error)>;

/// What a log screen reads from.
abstract class LogSource {
  const LogSource();

  /// Shown as the screen title.
  String get title;

  /// Whether [read] can look for words in the whole log.
  bool get searches => false;

  /// Whether [read] can start at a time.
  bool get dates => false;

  /// The last [tail] lines, not older than [since], or every line with all
  /// of [terms].
  Future<LogText> read(
    WidgetRef ref,
    int tail, {
    bool timestamps = false,
    List<String> terms = const [],
    Duration? since,
  });
}

/// A log that Komodo reads.
sealed class KomodoLog extends LogSource {
  const KomodoLog();

  @override
  bool get searches => search(const ['x']) != null;

  @override
  Future<LogText> read(
    WidgetRef ref,
    int tail, {
    bool timestamps = false,
    List<String> terms = const [],
    Duration? since,
  }) async {
    final (name, params) = (terms.isEmpty ? null : search(terms)) ?? request(tail, timestamps: timestamps);
    final log = J.of(await ref.read(clientProvider).read(name, params));
    return [(log.str('stdout'), false), (log.str('stderr'), true)];
  }

  /// The read request and its parameters for the last [tail] lines.
  (String, Map<String, dynamic>) request(int tail, {bool timestamps = false});

  /// The search request for [terms], or null when the source can't search.
  (String, Map<String, dynamic>)? search(List<String> terms, {bool invert = false});
}

final class ContainerLog extends KomodoLog {
  const ContainerLog({required this.server, required this.container});
  final String server;
  final String container;

  @override
  String get title => container;

  @override
  (String, Map<String, dynamic>) request(int tail, {bool timestamps = false}) =>
      ('GetContainerLog', {'server': server, 'container': container, 'tail': tail, 'timestamps': timestamps});

  @override
  (String, Map<String, dynamic>)? search(List<String> terms, {bool invert = false}) => (
    'SearchContainerLog',
    {'server': server, 'container': container, 'terms': terms, 'combinator': 'And', 'invert': invert},
  );
}

final class StackLog extends KomodoLog {
  const StackLog({required this.stack, required this.stackName, this.services = const []});
  final String stack;
  final String stackName;

  /// Empty for every service of the stack.
  final List<String> services;

  @override
  String get title => services.length == 1 ? services.first : stackName;

  @override
  (String, Map<String, dynamic>) request(int tail, {bool timestamps = false}) =>
      ('GetStackLog', {'stack': stack, 'services': services, 'tail': tail, 'timestamps': timestamps});

  @override
  (String, Map<String, dynamic>)? search(List<String> terms, {bool invert = false}) =>
      ('SearchStackLog', {'stack': stack, 'services': services, 'terms': terms, 'combinator': 'And', 'invert': invert});
}

final class DeploymentLog extends KomodoLog {
  const DeploymentLog({required this.deployment, required this.name});
  final String deployment;
  final String name;

  @override
  String get title => name;

  @override
  (String, Map<String, dynamic>) request(int tail, {bool timestamps = false}) =>
      ('GetDeploymentLog', {'deployment': deployment, 'tail': tail, 'timestamps': timestamps});

  @override
  (String, Map<String, dynamic>)? search(List<String> terms, {bool invert = false}) =>
      ('SearchDeploymentLog', {'deployment': deployment, 'terms': terms, 'combinator': 'And', 'invert': invert});
}

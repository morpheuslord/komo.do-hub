/// What a log screen reads from.
sealed class LogSource {
  const LogSource();

  /// Shown as the screen title.
  String get title;

  /// The read request and its parameters for the last [tail] lines.
  (String, Map<String, dynamic>) request(int tail, {bool timestamps = false});

  /// The search request for [terms], or null when the source can't search.
  (String, Map<String, dynamic>)? search(List<String> terms, {bool invert = false});
}

final class ContainerLog extends LogSource {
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

final class StackLog extends LogSource {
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
  (String, Map<String, dynamic>)? search(List<String> terms, {bool invert = false}) => (
        'SearchStackLog',
        {'stack': stack, 'services': services, 'terms': terms, 'combinator': 'And', 'invert': invert},
      );
}

final class DeploymentLog extends LogSource {
  const DeploymentLog({required this.deployment, required this.name});
  final String deployment;
  final String name;

  @override
  String get title => name;

  @override
  (String, Map<String, dynamic>) request(int tail, {bool timestamps = false}) =>
      ('GetDeploymentLog', {'deployment': deployment, 'tail': tail, 'timestamps': timestamps});

  @override
  (String, Map<String, dynamic>)? search(List<String> terms, {bool invert = false}) => (
        'SearchDeploymentLog',
        {'deployment': deployment, 'terms': terms, 'combinator': 'And', 'invert': invert},
      );
}

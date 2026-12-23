import '../util/json.dart';

/// What the app edits of a stack or deployment config, and the partial
/// configs it sends to `CreateStack`, `UpdateStack`, `CreateDeployment` and
/// `UpdateDeployment`.
///
/// Komodo merges a partial config into the stored one, so the app sends only
/// the fields the person changed. Edits from someone else to other fields
/// stay as they are.

/// Where the compose file of a stack comes from, in the order Komodo Core
/// checks: files on the server first, then a git repo, then the contents
/// written in the UI.
enum StackSource {
  host,
  git,
  ui;

  static StackSource of(J config) {
    if (config.boolean('files_on_host')) return host;
    if (config.str('repo').isNotEmpty || config.str('linked_repo').isNotEmpty) return git;
    return ui;
  }

  /// The same, from a `ListStacks` item, which carries flags only.
  static StackSource ofListInfo(J info) {
    if (info.boolean('files_on_host')) return host;
    if (info.str('repo').isNotEmpty || info.str('linked_repo').isNotEmpty) return git;
    return ui;
  }
}

/// The stack fields the app edits, read from a full `StackConfig`, with
/// Komodo's defaults where a field is missing.
Map<String, Object?> stackFields(J config) => {
  'file_contents': config.str('file_contents'),
  'environment': config.str('environment'),
  'server_id': config.str('server_id'),
  'project_name': config.str('project_name'),
  'git_provider': config.str('git_provider', 'github.com'),
  'git_account': config.str('git_account'),
  'repo': config.str('repo'),
  'branch': config.str('branch', 'main'),
  'run_directory': config.str('run_directory'),
  'file_paths': config.strs('file_paths'),
  'env_file_path': config.str('env_file_path', '.env'),
  'auto_pull': config.boolean('auto_pull', true),
  'poll_for_updates': config.boolean('poll_for_updates'),
  'auto_update': config.boolean('auto_update'),
  'force_recreate': config.boolean('force_recreate'),
  'destroy_before_deploy': config.boolean('destroy_before_deploy'),
  'send_alerts': config.boolean('send_alerts', true),
};

/// The deployment fields the app edits, read from a full `DeploymentConfig`.
///
/// `image` is the image name when the deployment runs an image, and null
/// when it runs a Komodo build, which the app doesn't change.
Map<String, Object?> deploymentFields(J config) {
  final image = config.obj('image');
  final type = image.str('type', 'Image');
  return {
    'server_id': config.str('server_id'),
    'image': type == 'Image' ? image.obj('params').str('image') : null,
    'network': config.str('network', 'host'),
    'restart': config.str('restart', 'no'),
    'ports': config.str('ports'),
    'volumes': config.str('volumes'),
    'environment': config.str('environment'),
    'command': config.str('command'),
  };
}

/// The id of the build a deployment runs, or null when it runs an image.
String? deploymentBuildId(J config) {
  final image = config.obj('image');
  if (image.str('type') != 'Build') return null;
  final params = image.obj('params');
  return params.strOrNull('build_id') ?? params.strOrNull('build') ?? '';
}

/// The fields of [current] that differ from [base]: the partial config of an
/// Update request. Empty when nothing changed.
Map<String, dynamic> configChanges(Map<String, Object?> base, Map<String, Object?> current) {
  final out = <String, dynamic>{};
  for (final e in current.entries) {
    if (!_same(base[e.key], e.value)) out[e.key] = e.value;
  }
  return out;
}

/// [configChanges] for a deployment, with the image in Komodo's
/// `{type, params}` shape.
Map<String, dynamic> deploymentChanges(Map<String, Object?> base, Map<String, Object?> current) {
  final out = configChanges(base, current);
  if (out.containsKey('image')) {
    final image = out['image'];
    if (image == null) {
      out.remove('image');
    } else {
      out['image'] = imageConfig('$image');
    }
  }
  return out;
}

/// A `DeploymentImage` that runs [image] from any registry.
Map<String, dynamic> imageConfig(String image) => {
  'type': 'Image',
  'params': {'image': image.trim()},
};

bool _same(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
  return a == b;
}

/// Splits a list typed one item per line, or separated by commas, like the
/// compose file paths of a stack.
List<String> splitList(String text) =>
    text.split(RegExp(r'[\n,]')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList();

/// Light checks of a compose file typed in the app. Komodo validates it for
/// real when it deploys; these catch the mistakes that are easy to make on
/// a phone.
List<String> composeProblems(String text) {
  if (text.trim().isEmpty) return const ['The compose file is empty'];
  final out = <String>[];
  final lines = text.split('\n');
  final tabs = <int>[];
  for (final (i, line) in lines.indexed) {
    if (RegExp(r'^\s*\t').hasMatch(line)) tabs.add(i + 1);
  }
  if (tabs.isNotEmpty) {
    final shown = tabs.take(3).join(', ');
    out.add(
      '${tabs.length == 1 ? 'Line $shown is' : 'Lines $shown${tabs.length > 3 ? '…' : ''} are'} indented with a '
      'tab. YAML needs spaces',
    );
  }
  final topLevel = lines
      .where((l) => RegExp(r'^[A-Za-z_][\w-]*\s*:').hasMatch(l))
      .map((l) => l.split(':').first.trim());
  if (!topLevel.any((k) => k == 'services' || k == 'include')) {
    out.add('There’s no top level services: section');
  }
  return out;
}

/// Lines of `KEY=value` text, like an environment, that aren't
/// `KEY=value` or `KEY: value`. Blank lines and comments are fine.
List<String> keyValueProblems(String text, {String what = 'KEY=value'}) {
  final bad = <int>[];
  for (final (i, raw) in text.split('\n').indexed) {
    final line = raw.trim();
    if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) continue;
    final body = line.startsWith('-') ? line.substring(1).trim() : line;
    final at = body.indexOf(RegExp('[=:]'));
    if (at <= 0) bad.add(i + 1);
  }
  if (bad.isEmpty) return const [];
  final shown = bad.take(3).join(', ');
  return ['${bad.length == 1 ? 'Line $shown isn’t' : 'Lines $shown${bad.length > 3 ? '…' : ''} aren’t'} $what'];
}

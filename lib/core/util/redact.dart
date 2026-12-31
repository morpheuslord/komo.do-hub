/// Words in a configuration key that mean its value is a secret.
const _secretWords = [
  'secret',
  'token',
  'password',
  'key',
  'credential',
  'passphrase',
  'passwd',
  'bindpw',
  'kubeconfig',
  'ticket',
  'authorization',
];

/// Fields that often carry secrets inside a larger value: environment
/// files, build arguments, whole files and webhook addresses.
const _privateFields = {'environment', 'build_args', 'file_contents', 'url', 'webhook_url'};

bool isSecretField(String key) {
  final k = key.toLowerCase();
  return _privateFields.contains(k) || _secretWords.any(k.contains);
}

/// A copy of [value] with the values of secret keys replaced, at any depth.
Object? redact(Object? value) {
  if (value is Map) {
    return {
      for (final e in value.entries)
        '${e.key}': isSecretField('${e.key}') && e.value is! bool ? 'hidden' : redact(e.value),
    };
  }
  if (value is List) return [for (final v in value) redact(v)];
  return value;
}

/// Whether the setting called [name] in a system's own form or answer holds a
/// secret. Closer than [isSecretField]: a form is no use when the keyboard,
/// a public key or the name of a token is hidden in it.
bool isSecretSetting(String name) {
  final words = name
      .replaceAllMapped(RegExp('([a-z0-9])([A-Z])'), (m) => '${m[1]}-${m[2]}')
      .toLowerCase()
      .split(RegExp('[^a-z0-9]+'));
  if (words.any(_notItself.contains) || _notItself.contains(words.join())) return false;
  final last = words.last;
  return words.join() == 'env' ||
      words.any((w) => w.contains('password') || _certainly.contains(w)) ||
      const {'key', 'keys', 'otp'}.contains(last) ||
      last.endsWith('token') ||
      last.endsWith('ticket') ||
      last.endsWith('secret');
}

const _certainly = {'passwd', 'passphrase', 'bindpw', 'secret', 'keyring', 'credentials', 'kubeconfig'};

/// Words that turn the name of a secret into something else.
const _notItself = {
  'public', 'pubkey', 'pubkeys', 'ssh', 'sshkeys', 'detach', 'access', 'config', 'rotate', 'generate', //
  'name', 'names', 'id', 'tokenid', 'file', 'type', 'policy', 'hint', 'keyboard', 'sort', 'group',
};

final _assignment = RegExp(r'^([^=\s]+)=');
final _login = RegExp(r'(://)[^/\s@"]+@');
const _word = r'[\w.-]*(?:password|passwd|passphrase|secret|token|api[-_]?key|private[-_]?key)';
final _setting = RegExp('($_word[\\w.-]*=)("[^"]*"|\'[^\']*\'|[^\\s;&"\']+)', caseSensitive: false);
final _flagAlone = RegExp('^--?$_word\$', caseSensitive: false);
final _flagInside = RegExp('(--?$_word\\s+)("[^"]*"|\'[^\']*\'|[^\\s;&"\'-][^\\s;&"\']*)', caseSensitive: false);

/// [text] without the secrets a command line or an address can carry:
/// `--password=x`, `--token x`, `DB_PASSWORD=x` and `https://me:x@host`.
String redactText(String text) {
  if (text.length > 64 * 1024) return text;
  return text
      .replaceAllMapped(_login, (m) => '${m[1]}hidden@')
      .replaceAllMapped(_setting, (m) => '${m[1]}hidden')
      .replaceAllMapped(_flagInside, (m) => '${m[1]}hidden');
}

/// The words of a command without the secrets in them.
List<String> redactCommand(List<String> words) => [
  for (final (i, w) in words.indexed) i > 0 && _flagAlone.hasMatch(words[i - 1]) ? 'hidden' : redactText(w),
];

/// A copy of what a system answered with the values of environment variables
/// replaced, and those of other keys that mean a secret: all that [secret]
/// says so of.
Object? redactInspect(Object? value, {bool Function(String key) secret = isSecretField}) {
  Object? walk(Object? v) => redactInspect(v, secret: secret);
  if (value is String) return redactText(value);
  if (value is Map) {
    // Kubernetes, Portainer and others write a name and a value.
    final named = value['value'] is String ? value['name'] ?? value['key'] : null;
    final pair = named is String;
    return {
      for (final e in value.entries)
        '${e.key}': switch (e.value) {
          final List<Object?> env when '${e.key}'.toLowerCase() == 'env' => [
            for (final v in env)
              if (v is Map)
                {for (final p in v.entries) '${p.key}': '${p.key}' == 'value' ? 'hidden' : walk(p.value)}
              else if (v is String)
                _assignment.matchAsPrefix(v)?.group(1) == null ? v : '${_assignment.matchAsPrefix(v)!.group(1)}=hidden'
              else
                v,
          ],
          final String text when pair && e.key == 'value' && text.isNotEmpty && secret(named) => 'hidden',
          final String text when pair && (e.key == 'name' || e.key == 'key') => text,
          final String text when text.isNotEmpty && secret('${e.key}') => 'hidden',
          final List<Object?> several when secret('${e.key}') => [
            for (final v in several) v is String && v.isNotEmpty ? 'hidden' : walk(v),
          ],
          final other => walk(other),
        },
    };
  }
  if (value is List) {
    if (value.isNotEmpty && value.every((v) => v is String)) return redactCommand(value.cast<String>());
    return [for (final v in value) walk(v)];
  }
  return value;
}

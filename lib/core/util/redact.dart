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

final _assignment = RegExp(r'^([^=\s]+)=');

/// A copy of a container's inspect output with the values of its environment
/// variables replaced, and those of other keys that mean a secret.
Object? redactInspect(Object? value) {
  if (value is Map) {
    return {
      for (final e in value.entries)
        '${e.key}': switch (e.value) {
          final List<Object?> env when '${e.key}'.toLowerCase() == 'env' => [
            for (final v in env)
              // Kubernetes and Portainer write a name and a value.
              if (v is Map)
                {for (final p in v.entries) '${p.key}': '${p.key}' == 'value' ? 'hidden' : redactInspect(p.value)}
              else if (v is String)
                _assignment.matchAsPrefix(v)?.group(1) == null ? v : '${_assignment.matchAsPrefix(v)!.group(1)}=hidden'
              else
                v,
          ],
          final String text when text.isNotEmpty && isSecretField('${e.key}') => 'hidden',
          final other => redactInspect(other),
        },
    };
  }
  if (value is List) return [for (final v in value) redactInspect(v)];
  return value;
}

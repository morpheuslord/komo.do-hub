import 'dart:convert';

import 'field_spec.dart';

/// One call of a system's API, as the system describes it.
class ApiMethod {
  const ApiMethod({
    required this.verb,
    required this.path,
    required this.help,
    required this.fields,
    this.permission,
    this.permissionNote = '',
    this.tokensWork = true,
    this.returns = '',
    this.typeKey,
    this.whole = false,
    this.query = const {},
    this.multipart = false,
    this.oneBody = false,
  });

  final String verb;

  /// With its variables: `/nodes/{node}/qemu`.
  final String path;
  final String help;

  /// Its parameters, without the ones in [path].
  final List<FieldSpec> fields;

  /// The server's own rule for who may call it, or null for anyone.
  final Object? permission;
  final String permissionNote;

  /// Whether an API token can call it at all.
  final bool tokensWork;

  /// The type of its answer: `string`, `array`, `object` or `null`.
  final String returns;

  /// The parameter that picks which of the other ones there are.
  final String? typeKey;

  /// It replaces the whole object: an edit sends back what it doesn't show.
  final bool whole;

  /// The parameters that belong in the address of a call with a body.
  final Set<String> query;

  /// Its body is a form with a file in it.
  final bool multipart;

  /// Its body is the one value named `body`, not an object of them.
  final bool oneBody;

  FieldSpec? field(String name) {
    for (final f in fields) {
      if (f.name == name) return f;
      if (f.indexed && RegExp('^${RegExp.escape(f.base)}\\d+\$').hasMatch(name)) return f;
    }
    return null;
  }

  List<String> get pathNames => [for (final m in RegExp(r'\{([\w-]+)\}').allMatches(path)) m[1]!];
}

/// A system's whole API: every call, every setting with its type, choices and
/// default, and who may use it. A Proxmox product describes its own, so
/// nothing of that is part of the app.
class ApiSchema {
  ApiSchema(List<ApiMethod> all) {
    for (final m in all) {
      _byPath.putIfAbsent(m.path, () => {})[m.verb] = m;
    }
  }

  final _byPath = <String, Map<String, ApiMethod>>{};

  Iterable<ApiMethod> get all => _byPath.values.expand((m) => m.values);
  Iterable<String> get paths => _byPath.keys;

  /// The call for a path with its variables, like `/nodes/{node}/dns`, or
  /// with real values in it.
  ApiMethod? method(String verb, String path) {
    final direct = _byPath[path];
    if (direct != null) return direct[verb];
    final want = path.split('/');
    ApiMethod? best;
    var bestFixed = -1;
    for (final e in _byPath.entries) {
      final have = e.key.split('/');
      if (have.length != want.length) continue;
      var fixed = 0, ok = true;
      for (var i = 0; i < have.length; i++) {
        if (have[i].startsWith('{')) continue;
        if (have[i] != want[i]) {
          ok = false;
          break;
        }
        fixed++;
      }
      if (ok && fixed > bestFixed && e.value[verb] != null) {
        best = e.value[verb];
        bestFixed = fixed;
      }
    }
    return best;
  }

  bool has(String verb, String path) => method(verb, path) != null;

  /// Reads the file a server's API viewer is made of: JavaScript that starts
  /// with the description as JSON.
  static ApiSchema parse(String source) {
    // `const apiSchema = [` or `var pveapi = [`, up to its closing bracket.
    final start = source.indexOf(RegExp(r'=\s*\['));
    if (start < 0) throw const FormatException('No API description in the answer');
    final from = source.indexOf('[', start);
    final end = _closing(source, from);
    final tree = jsonDecode(source.substring(from, end + 1)) as List<dynamic>;
    final out = <ApiMethod>[];
    void walk(List<dynamic> nodes) {
      for (final n in nodes) {
        if (n is! Map) continue;
        final path = '${n['path']}';
        final info = n['info'];
        if (info is Map) {
          for (final e in info.entries) {
            if (e.value is Map) out.add(_method('${e.key}', path, e.value as Map));
          }
        }
        if (n['children'] is List) walk(n['children'] as List);
      }
    }

    walk(tree);
    return ApiSchema(out);
  }

  static int _closing(String s, int from) {
    var depth = 0, quoted = false;
    for (var i = from; i < s.length; i++) {
      final c = s.codeUnitAt(i);
      if (quoted) {
        if (c == 0x5c) {
          i++;
        } else if (c == 0x22) {
          quoted = false;
        }
      } else if (c == 0x22) {
        quoted = true;
      } else if (c == 0x5b || c == 0x7b) {
        depth++;
      } else if (c == 0x5d || c == 0x7d) {
        if (--depth == 0) return i;
      }
    }
    throw const FormatException('The API description is cut off');
  }

  static ApiMethod _method(String verb, String path, Map<dynamic, dynamic> i) {
    final inPath = {for (final m in RegExp(r'\{([\w-]+)\}').allMatches(path)) m[1]!};
    final found = <String, FieldSpec>{};
    String? typeKey;
    void collect(Object? p, [List<String> types = const []]) {
      if (p is! Map) return;
      typeKey ??= p['type-property'] as String?;
      final props = p['properties'];
      if (props is Map) {
        for (final e in props.entries) {
          final name = '${e.key}';
          if (inPath.contains(name)) continue;
          final f = fieldOf(name, e.value, types);
          if (f != null) found[name] = _merge(found[name], f);
        }
      }
      for (final part in p['allOf'] is List ? p['allOf'] as List : const []) {
        collect(part, types);
      }
      final kinds = p['oneOf'];
      if (kinds is List) {
        final key = p['type-property'] as String?;
        final schema = p['type-property-schema'];
        if (key != null && schema is Map) {
          final f = fieldOf(key, schema, const []);
          if (f != null) found[key] = f.copyWith(optional: false);
        }
        for (final k in kinds) {
          if (k is! Map) continue;
          collect(k, [for (final t in k['instance-types'] is List ? k['instance-types'] as List : const []) '$t']);
        }
      }
    }

    collect(i['parameters']);
    final perm = i['permissions'];
    Object? rule;
    var note = '';
    if (perm is Map) {
      note = '${perm['description'] ?? ''}';
      rule = perm['check'] is Map
          ? {'check': perm['check']}
          : perm['check'] ??
                (perm['or'] != null || perm['and'] != null ? {'or': ?perm['or'], 'and': ?perm['and']} : null);
    }
    final returns = i['returns'];
    // A type field without its own flag: some settings name their types.
    if (typeKey == null && found.values.any((f) => f.types.isNotEmpty) && found.containsKey('type')) typeKey = 'type';
    return ApiMethod(
      verb: verb,
      path: path,
      help: '${i['description'] ?? ''}'.trim(),
      fields: _collapsed(found.values.toList()),
      permission: rule,
      permissionNote: note,
      tokensWork: i['allowtoken'] != 0,
      returns: returns is Map ? '${returns['type'] ?? ''}' : '',
      typeKey: typeKey,
    );
  }

  /// Some descriptions list net0 to net31 one by one: they become `net[n]`.
  static List<FieldSpec> _collapsed(List<FieldSpec> fields) {
    final re = RegExp(r'^([A-Za-z_-]+)(\d+)$');
    final series = <String, List<FieldSpec>>{};
    for (final f in fields) {
      final m = re.firstMatch(f.name);
      if (m != null) series.putIfAbsent(m[1]!, () => []).add(f);
    }
    series.removeWhere((_, l) => l.length < 4);
    if (series.isEmpty) return fields;
    final done = <String>{};
    return [
      for (final f in fields)
        if (re.firstMatch(f.name) case final m? when series.containsKey(m[1])) ...[
          if (done.add(m[1]!)) f.copyWith(name: '${m[1]}[n]'),
        ] else
          f,
    ];
  }

  static FieldSpec _merge(FieldSpec? a, FieldSpec b) {
    if (a == null) return b;
    return a.copyWith(
      types: a.types.isEmpty || b.types.isEmpty ? const [] : {...a.types, ...b.types}.toList(),
      optional: a.optional || b.optional,
    );
  }

  /// One parameter, or null for what a form has no use for.
  static FieldSpec? fieldOf(String name, Object? raw, List<String> types) {
    if (raw is! Map) return null;
    if (raw['alias'] != null) {
      return FieldSpec(name, alias: '${raw['alias']}', keyAlias: raw['keyAlias'] as String?);
    }
    final kinds = raw['oneOf'];
    if (kinds is List && kinds.isNotEmpty) {
      // The same setting described once for each type. The first is shown.
      FieldSpec? all;
      for (final k in kinds) {
        final f = fieldOf(name, k, types);
        if (f != null) all = all == null ? f : _merge(all, f);
      }
      return all;
    }
    final own = raw['instance-types'];
    final help = '${raw['description'] ?? ''}'.replaceAll(RegExp(r'\s+'), ' ').trim();
    final more = '${raw['verbose_description'] ?? ''}'.trim();
    final typetext = '${raw['typetext'] ?? ''}';
    final format = raw['format'];
    final options = [for (final o in raw['enum'] is List ? raw['enum'] as List : const []) '$o'];
    var kind = switch ('${raw['type']}') {
      'integer' => FieldKind.integer,
      'number' => FieldKind.number,
      'boolean' => FieldKind.boolean,
      'array' => FieldKind.list,
      _ => options.isEmpty ? FieldKind.text : FieldKind.choice,
    };
    var parts = const <FieldSpec>[];
    if (kind == FieldKind.text && format is Map) {
      parts = _parts(format);
    } else if (kind == FieldKind.text && format is String && typetext.contains('=')) {
      parts = _partsFromText(typetext);
    }
    if (parts.isNotEmpty) kind = FieldKind.props;
    final formatName = format is String ? format : '';
    return FieldSpec(
      name,
      kind: kind,
      help: help,
      more: more,
      optional: raw['optional'] == 1 || raw['optional'] == true,
      fallback: raw['default'],
      options: options,
      min: raw['minimum'] is num ? raw['minimum'] as num : null,
      max: raw['maximum'] is num ? raw['maximum'] as num : null,
      format: formatName,
      parts: parts,
      defaultKey: raw['default_key'] == 1 || raw['default_key'] == true,
      secret:
          raw['sensitive'] == 1 ||
          raw['sensitive'] == true ||
          const {
            'password',
            'secret',
            'cipassword',
            'secret-key',
            'client-key',
            'confirmation-password',
          }.contains(name),
      multiline:
          const {
            'description',
            'notes',
            'sshkeys',
            'ssh-public-keys',
            'ssh-pubkeys',
            'certificates',
            'key',
            'data',
            'motd',
            'keyring',
            'script',
            'consent-text',
            'hosts',
          }.contains(name) &&
          (raw['maxLength'] is! num || (raw['maxLength'] as num) > 200),
      item: kind == FieldKind.list ? fieldOf(name, raw['items'] ?? const {'type': 'string'}, const []) : null,
      types: own is List ? [for (final t in own) '$t'] : types,
      requires: raw['requires'] is String ? raw['requires'] as String : null,
      hint: _hint(raw, typetext, formatName),
      pattern: raw['pattern'] as String?,
    );
  }

  static List<FieldSpec> _parts(Map<dynamic, dynamic> format) {
    // Backup Server and Datacenter Manager nest the parts one level down.
    final nested = format['properties'];
    if (nested is Map && format['type'] == 'object') {
      final key = format['default_key'];
      return [
        for (final e in nested.entries)
          ?fieldOf('${e.key}', {...?(e.value as Map?), if (e.key == key) 'default_key': 1}, const []),
      ];
    }
    return [for (final e in format.entries) ?fieldOf('${e.key}', e.value, const [])];
  }

  /// `[[model=]<i6300esb>] [,action=<enum>]` as parts.
  static List<FieldSpec> _partsFromText(String text) {
    final out = <FieldSpec>[];
    for (final m in RegExp(r'(\[?)([\w-]+)=(\]?)(?:<([^>]*)>|(\\d\+))').allMatches(text)) {
      final says = m[4] ?? 'integer';
      final options = says.contains('|') && !says.contains(RegExp('[0-9]-')) ? says.split('|') : const <String>[];
      final flag = options.length == 2 && options.contains('1') && options.contains('0');
      out.add(
        FieldSpec(
          m[2]!,
          kind: flag
              ? FieldKind.boolean
              : options.isNotEmpty
              ? FieldKind.choice
              : says == 'integer' || says == 'N'
              ? FieldKind.integer
              : FieldKind.text,
          options: flag ? const [] : options,
          defaultKey: m[3] == ']',
          hint: const {'string', 'integer', 'enum', 'N'}.contains(says) || options.isNotEmpty ? null : says,
        ),
      );
    }
    return out;
  }

  static String? _hint(Map<dynamic, dynamic> raw, String typetext, String format) {
    final said = raw['format_description'];
    if (said is String && said.isNotEmpty && !const {'string', 'integer'}.contains(said)) return said;
    if (raw['default'] != null && '${raw['default']}'.isNotEmpty) return '${raw['default']}';
    if (format.endsWith('-list')) return 'a, b, c';
    return null;
  }

  // Kept on the phone between starts, so a big description is read once.

  Object toCache() => [
    for (final m in all)
      {
        'v': m.verb,
        'p': m.path,
        'h': m.help,
        if (m.permission != null) 'r': m.permission,
        if (m.permissionNote.isNotEmpty) 'n': m.permissionNote,
        if (!m.tokensWork) 't': 0,
        if (m.returns.isNotEmpty) 'a': m.returns,
        if (m.typeKey != null) 'k': m.typeKey,
        'f': [for (final f in m.fields) _fieldToCache(f)],
      },
  ];

  static Map<String, dynamic> _fieldToCache(FieldSpec f) => {
    'n': f.name,
    'k': f.kind.index,
    if (f.help.isNotEmpty) 'h': f.help,
    if (f.more.isNotEmpty) 'm': f.more,
    if (!f.optional) 'r': 1,
    if (f.fallback != null) 'd': f.fallback,
    if (f.options.isNotEmpty) 'o': f.options,
    if (f.min != null) 'i': f.min,
    if (f.max != null) 'x': f.max,
    if (f.format.isNotEmpty) 'f': f.format,
    if (f.parts.isNotEmpty) 'p': [for (final p in f.parts) _fieldToCache(p)],
    if (f.defaultKey) 'y': 1,
    if (f.alias != null) 'a': f.alias,
    if (f.keyAlias != null) 'b': f.keyAlias,
    if (f.secret) 's': 1,
    if (f.multiline) 'l': 1,
    if (f.item != null) 'e': _fieldToCache(f.item!),
    if (f.types.isNotEmpty) 't': f.types,
    if (f.requires != null) 'q': f.requires,
    if (f.hint != null) 'w': f.hint,
    if (f.pattern != null) 'g': f.pattern,
  };

  static ApiSchema fromCache(Object? json) => ApiSchema([
    for (final m in json as List)
      ApiMethod(
        verb: (m as Map)['v'] as String,
        path: m['p'] as String,
        help: m['h'] as String? ?? '',
        permission: m['r'],
        permissionNote: m['n'] as String? ?? '',
        tokensWork: m['t'] != 0,
        returns: m['a'] as String? ?? '',
        typeKey: m['k'] as String?,
        query: _texts(m['u']).toSet(),
        multipart: m['b'] == 1,
        oneBody: m['w'] == 1,
        fields: [for (final f in m['f'] as List) _fieldFromCache(f as Map)],
      ),
  ]);

  static List<String> _texts(Object? v) => [for (final e in v is List ? v : const []) '$e'];

  static FieldSpec _fieldFromCache(Map<dynamic, dynamic> f) => FieldSpec(
    f['n'] as String,
    kind: FieldKind.values[f['k'] as int],
    help: f['h'] as String? ?? '',
    more: f['m'] as String? ?? '',
    optional: f['r'] != 1,
    fallback: f['d'],
    options: _texts(f['o']),
    min: f['i'] as num?,
    max: f['x'] as num?,
    format: f['f'] as String? ?? '',
    parts: [for (final p in f['p'] is List ? f['p'] as List : const []) _fieldFromCache(p as Map)],
    defaultKey: f['y'] == 1,
    alias: f['a'] as String?,
    keyAlias: f['b'] as String?,
    secret: f['s'] == 1,
    multiline: f['l'] == 1,
    item: f['e'] is Map ? _fieldFromCache(f['e'] as Map) : null,
    types: _texts(f['t']),
    requires: f['q'] as String?,
    hint: f['w'] as String?,
    pattern: f['g'] as String?,
  );
}

/// Evaluates the server's own rules against what the account may do, so the
/// app only offers what works. The server still decides.
class ApiRights {
  const ApiRights(this.paths, {this.username = '', this.isToken = false, this.known = true});

  /// Without an answer about rights, everything is offered.
  static const unknown = ApiRights({}, known: false);

  /// The privileges by path, with 1 for those that also count below it.
  final Map<String, Map<String, dynamic>> paths;
  final String username;
  final bool isToken;
  final bool known;

  bool get isRoot => username == 'root@pam';

  bool may(String privilege, [String path = '/']) {
    if (!known || (isRoot && !isToken)) return true;
    var p = path.isEmpty ? '/' : path;
    var here = true;
    while (true) {
      final found = paths[p] ?? paths['$p/'];
      if (found != null) {
        final v = found[privilege];
        if (v != null && (here || v == 1 || v == true)) return true;
        return false;
      }
      if (p == '/' || p.isEmpty) return false;
      here = false;
      final i = p.lastIndexOf('/');
      p = i <= 0 ? '/' : p.substring(0, i);
    }
  }

  /// Whether the account has [privilege] anywhere, on a guest or storage
  /// that isn't known yet.
  bool anywhere(String privilege) =>
      !known || (isRoot && !isToken) || paths.values.any((p) => p.containsKey(privilege));

  /// Whether [m] works for this account with [values] in its path. A rule
  /// that depends on something not known yet counts as met.
  bool allows(ApiMethod m, Map<String, String> values) {
    if (isToken && !m.tokensWork) return false;
    if (!known || (isRoot && !isToken)) return true;
    return _met(m.permission, values);
  }

  bool _met(Object? rule, Map<String, String> values) {
    if (rule is Map) {
      if (rule['or'] is List && !(rule['or'] as List).any((r) => _met(r, values))) return false;
      if (rule['and'] is List && !(rule['and'] as List).every((r) => _met(r, values))) return false;
      if (rule.containsKey('userParam')) {
        final who = values['${rule['userParam']}'];
        return who == null || who == username;
      }
      final check = rule['check'];
      if (check is! Map) return true;
      final path = '/${(check['path'] as List? ?? const []).join('/')}';
      return _privileges(path, check['privs'], values, any: check['partial'] == true);
    }
    if (rule is! List || rule.isEmpty) return true;
    final rest = rule.skip(1).toList();
    switch ('${rule.first}') {
      case 'and':
        return rest.every((r) => _met(r, values));
      case 'or':
        return rest.any((r) => _met(r, values));
      case 'perm':
        final any = rest.contains('any') && rest.indexOf('any') + 1 < rest.length;
        return _privileges('${rest.first}', rest.length > 1 ? rest[1] : null, values, any: any);
      case 'userid-param':
        final who = values['userid'];
        return who == null || who == username;
    }
    return true;
  }

  bool _privileges(String path, Object? privs, Map<String, String> values, {required bool any}) {
    if (privs is! List || privs.isEmpty) return true;
    var open = false;
    final real = path.replaceAllMapped(RegExp(r'\{([\w-]+)\}'), (m) {
      final v = values[m[1]];
      if (v == null) open = true;
      return v ?? '';
    });
    bool has(Object? p) => open ? anywhere('$p') : may('$p', real);
    return any ? privs.any(has) : privs.every(has);
  }
}

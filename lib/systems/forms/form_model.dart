import 'package:flutter/foundation.dart';

import '../core/system_client.dart';
import 'field_spec.dart';

/// How a form is laid out: what everyday use needs first, in groups with
/// names, and everything else the system knows under "More options".
class FormPlan {
  const FormPlan({
    this.groups = const [],
    this.hidden = const {},
    this.tweaks = const {},
    this.pickers = const {},
    this.note,
    this.rest = true,
  });

  final List<FormGroup> groups;

  /// Settings that make no sense here, like `digest`.
  final Set<String> hidden;

  /// Better words or choices for single settings.
  final Map<String, FieldSpec Function(FieldSpec f)> tweaks;

  /// What can be picked for a setting, by its name. Comes before the
  /// pickers its format has.
  final Map<String, Picker> pickers;

  /// Said above the form.
  final String? note;

  /// Whether settings in no group show under "More options".
  final bool rest;

  FormPlan hide(Iterable<String> names) =>
      FormPlan(groups: groups, hidden: {...hidden, ...names}, tweaks: tweaks, pickers: pickers, note: note, rest: rest);
}

class FormGroup {
  const FormGroup(this.title, this.names, {this.open = true});
  final String title;
  final List<String> names;
  final bool open;
}

/// One thing to pick for a setting.
class Choice {
  const Choice(this.value, {String? label, this.detail}) : label = label ?? value;
  final String value;
  final String label;
  final String? detail;
}

/// What a picker can read: the system, the place the form is about and what
/// was filled in so far.
class PickScope {
  const PickScope({required this.client, required this.place, required this.values});
  final SystemClient client;

  /// The variables of the path, like the node.
  final Map<String, String> place;
  final Map<String, Object?> values;

  /// A value filled in, or else from the place.
  String? operator [](String name) {
    final v = values[name];
    final text = v == null ? null : '$v';
    return (text ?? '').isNotEmpty ? text : place[name];
  }
}

typedef Picker = Future<List<Choice>> Function(PickScope scope);

/// The values of a form while a person fills it in.
///
/// Values are kept as text, a bool, or a list of texts. What wasn't touched
/// isn't sent, so a setting the app shows wrongly can't be lost by saving.
class FormModel extends ChangeNotifier {
  FormModel({
    required List<FieldSpec> fields,
    Map<String, Object?> initial = const {},
    Map<String, Object?> preset = const {},
    this.typeKey,
    this.isEdit = false,
    this.fixedType,
  }) : fields = [
         for (final f in fields)
           if (f.alias == null) f,
       ] {
    for (final e in initial.entries) {
      final spec = specOf(e.key);
      if (spec == null || e.value == null) continue;
      _initial[e.key] = _clean(spec, e.value);
    }
    _values.addAll(_initial);
    for (final e in preset.entries) {
      final spec = specOf(e.key);
      if (spec != null && e.value != null && !_values.containsKey(e.key)) _values[e.key] = _clean(spec, e.value);
    }
    _values.removeWhere((_, v) => v == '' || (v is List && v.isEmpty));
    _start = {..._values};
  }

  final List<FieldSpec> fields;

  /// The setting that decides which other ones there are.
  final String? typeKey;
  final bool isEdit;

  /// The type of what is edited, where that isn't among its settings.
  final String? fixedType;

  final _initial = <String, Object?>{};
  final _values = <String, Object?>{};
  late final Map<String, Object?> _start;

  /// Whether the person changed anything since the form opened.
  bool get isTouched =>
      _values.length != _start.length ||
      _values.entries.any((e) => !_start.containsKey(e.key) || !_same(e.value, _start[e.key]));

  Map<String, Object?> get values => Map.unmodifiable(_values);

  FieldSpec? specOf(String name) {
    for (final f in fields) {
      if (f.name == name) return f;
      if (f.indexed && RegExp('^${RegExp.escape(f.base)}\\d+\$').hasMatch(name)) return f;
    }
    return null;
  }

  String? get type => fixedType ?? (typeKey == null ? null : _values[typeKey] as String?);

  /// Whether [f] exists for the type picked so far.
  bool applies(FieldSpec f) {
    if (f.types.isEmpty) return true;
    final t = type;
    return t != null && f.types.contains(t);
  }

  Object? operator [](String name) => _values[name];
  String text(String name) => switch (_values[name]) {
    null => '',
    final List<dynamic> l => l.join(','),
    final v => '$v',
  };

  void set(String name, Object? value) {
    final empty = value == null || value == '' || (value is List && value.isEmpty);
    if (empty) {
      if (_values.remove(name) == null) return;
    } else {
      if (_values[name] == value) return;
      _values[name] = value;
    }
    notifyListeners();
  }

  /// The entries of `net[n]`, in their order.
  List<String> entriesOf(FieldSpec f) {
    final re = RegExp('^${RegExp.escape(f.base)}(\\d+)\$');
    final found = [
      for (final k in _values.keys)
        if (re.hasMatch(k)) k,
    ];
    int n(String k) => int.parse(re.firstMatch(k)![1]!);
    return found..sort((a, b) => n(a).compareTo(n(b)));
  }

  String nextEntry(FieldSpec f) {
    final used = entriesOf(f).toSet();
    for (var i = 0; ; i++) {
      if (!used.contains('${f.base}$i') && !_initial.containsKey('${f.base}$i')) return '${f.base}$i';
    }
  }

  bool get isDirty => changes().isNotEmpty || cleared().isNotEmpty;

  static bool _same(Object? a, Object? b) => a is List && b is List ? listEquals(a, b) : a == b;

  /// What to send: everything filled in for something new, and only what
  /// changed for an edit.
  Map<String, Object?> changes() => {
    for (final e in _values.entries)
      if (!isEdit || !_same(e.value, _initial[e.key]))
        if (specOf(e.key) case final spec? when applies(spec)) e.key: _send(spec, e.value),
  };

  /// Every setting that has a value, changed or not.
  Map<String, Object?> all() => {
    for (final e in _values.entries)
      if (specOf(e.key) case final spec? when applies(spec)) e.key: _send(spec, e.value),
  };

  /// What was set before and is empty now.
  List<String> cleared() => [
    if (isEdit)
      for (final k in _initial.keys)
        if (!_values.containsKey(k)) k,
  ];

  static Object? _send(FieldSpec spec, Object? v) => v is List && spec.kind != FieldKind.list ? v.join(',') : v;

  /// The first problem of each setting, in words.
  Map<String, String> problems() {
    final out = <String, String>{};
    for (final f in fields) {
      if (!applies(f) || f.indexed) continue;
      final p = problemOf(f, f.name);
      if (p != null) out[f.name] = p;
    }
    return out;
  }

  String? problemOf(FieldSpec f, String name) {
    final v = _values[name];
    if (v == null) {
      // An edit sends only what changed, so what is missing was missing.
      return f.optional || f.kind == FieldKind.boolean || (isEdit && !_initial.containsKey(name))
          ? null
          : '${f.title} is needed';
    }
    if (_same(v, _initial[name])) return null;
    if (f.kind == FieldKind.integer || f.kind == FieldKind.number) {
      final n = num.tryParse('$v');
      if (n == null || (f.kind == FieldKind.integer && n is! int)) return 'Enter a number';
      if (f.min != null && n < f.min!) return 'At least ${f.min}';
      if (f.max != null && n > f.max!) return 'At most ${f.max}';
    }
    return null;
  }

  static Object? _clean(FieldSpec f, Object? v) {
    switch (f.kind) {
      case FieldKind.boolean:
        return v == true || v == 1 || v == '1' || v == 'true' || v == 'on' || v == 'yes';
      case FieldKind.list:
        if (v is List) return [for (final e in v) _text(f.item, e)];
        return '$v'.split(RegExp('[,; ]+')).where((s) => s.isNotEmpty).toList();
      case _:
        if (v is List) return v.map((e) => _text(null, e)).join(',');
        return _text(f, v);
    }
  }

  static String _text(FieldSpec? f, Object? v) {
    if (v is Map) {
      return printProps({
        for (final e in v.entries)
          if (e.value != null)
            '${e.key}': e.value is bool
                ? (e.value == true ? '1' : '0')
                : (e.value is List ? (e.value as List).join(';') : '${e.value}'),
      }, f?.parts ?? const []);
    }
    return '$v';
  }
}

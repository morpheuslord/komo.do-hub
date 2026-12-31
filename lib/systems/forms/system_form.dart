import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/surfaces.dart';
import '../state/systems.dart';
import 'field_spec.dart';
import 'form_model.dart';

/// Finds what can be picked for a setting by its name or its format.
typedef PickerFinder = Picker? Function(FieldSpec field);

/// Draws a [FormModel]: the groups of the plan first, then every other
/// setting the system knows, closed and with a search field.
class SystemForm extends StatefulWidget {
  const SystemForm({
    super.key,
    required this.model,
    required this.system,
    this.plan = const FormPlan(),
    this.place = const {},
    this.pickers,
    this.problems = const {},
  });

  final FormModel model;

  /// The id of the connection, for what can be picked.
  final String system;
  final FormPlan plan;
  final Map<String, String> place;
  final PickerFinder? pickers;
  final Map<String, String> problems;

  @override
  State<SystemForm> createState() => _SystemFormState();
}

class _SystemFormState extends State<SystemForm> {
  final _open = <String>{};
  String _filter = '';

  @override
  void initState() {
    super.initState();
    widget.model.addListener(_changed);
  }

  @override
  void didUpdateWidget(SystemForm old) {
    super.didUpdateWidget(old);
    if (old.model != widget.model) {
      old.model.removeListener(_changed);
      widget.model.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.model.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  FieldSpec _tweaked(FieldSpec f) => widget.plan.tweaks[f.name]?.call(f) ?? f;

  Widget _field(FieldSpec f, {String? name}) => FormFieldEditor(
    key: ValueKey('field:${name ?? f.name}'),
    spec: _tweaked(f),
    name: name ?? f.name,
    model: widget.model,
    system: widget.system,
    place: widget.place,
    picker: widget.plan.pickers[f.name] ?? widget.pickers?.call(f),
    pickers: widget.pickers,
    problem: widget.problems[name ?? f.name],
  );

  List<Widget> _entries(FieldSpec f) {
    final m = widget.model;
    return [
      for (final name in m.entriesOf(f)) _field(f, name: name),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          onPressed: () async {
            final name = m.nextEntry(f);
            final text = await editFieldPage(
              context,
              spec: _tweaked(f),
              name: name,
              value: '',
              system: widget.system,
              place: widget.place,
              outer: m.values,
              pickers: widget.pickers,
            );
            if (text != null && text.isNotEmpty) m.set(name, text);
          },
          icon: const Icon(Ic.plus, size: 16),
          label: Text(
            'Add ${_tweaked(f).title.replaceFirstMapped(RegExp('^[A-Z](?=[a-z])'), (m) => m[0]!.toLowerCase())}',
          ),
        ),
      ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.model, plan = widget.plan;
    final byName = {for (final f in m.fields) f.name: f};
    final shown = <String>{...plan.hidden};
    final out = <Widget>[];
    if (plan.note != null) {
      out.add(
        InlineNotice(
          plan.note!,
          tone: NoticeTone.info,
          margin: const EdgeInsets.only(bottom: Space.x2),
        ),
      );
    }
    void add(FieldSpec f, List<Widget> to) {
      if (f.indexed) {
        to.addAll(_entries(f));
      } else {
        to.add(_field(f));
      }
    }

    // What must be filled in is never hidden below.
    final grouped = {for (final g in plan.groups) ...g.names};
    // A short form shows everything at once, in its own order.
    final short = plan.groups.isEmpty && m.fields.where((f) => m.applies(f) && !shown.contains(f.name)).length <= 8;
    final needed = [
      for (final f in m.fields)
        if (!short && !f.optional && !grouped.contains(f.name) && !plan.hidden.contains(f.name) && m.applies(f)) f,
    ];
    for (final f in needed) {
      shown.add(f.name);
      add(f, out);
    }
    for (final g in plan.groups) {
      final fields = [
        for (final n in g.names)
          if (byName[n] case final f? when m.applies(f) && !plan.hidden.contains(n)) f,
      ];
      shown.addAll(g.names);
      if (fields.isEmpty) continue;
      final open = g.title.isEmpty || (g.open ? !_open.contains('-${g.title}') : _open.contains(g.title));
      if (g.title.isNotEmpty) {
        out.add(
          _GroupHeader(
            title: g.title,
            open: open,
            onTap: () => setState(() {
              final key = g.open ? '-${g.title}' : g.title;
              _open.contains(key) ? _open.remove(key) : _open.add(key);
            }),
          ),
        );
      }
      if (open) {
        for (final f in fields) {
          add(f, out);
        }
      }
    }
    final rest = !plan.rest
        ? const <FieldSpec>[]
        : [
            for (final f in m.fields)
              if (!shown.contains(f.name) && m.applies(f)) f,
          ];
    if (rest.isNotEmpty) {
      final all = short || (plan.groups.isEmpty && needed.isEmpty);
      final open = all || _open.contains('rest');
      if (!all) {
        out.add(
          _GroupHeader(
            title: 'More options',
            count: rest.length,
            open: open,
            onTap: () => setState(() => open ? _open.remove('rest') : _open.add('rest')),
          ),
        );
      }
      if (open) {
        if (rest.length > 12) {
          out.add(
            TextField(
              autocorrect: false,
              onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
              decoration: const InputDecoration(
                hintText: 'Search the options',
                prefixIcon: Icon(Ic.search, size: 18),
                isDense: true,
              ),
            ),
          );
        }
        for (final f in rest) {
          final hay = '${f.name} ${f.title} ${f.help}'.toLowerCase();
          if (rest.length > 12 && _filter.isNotEmpty && !hay.contains(_filter)) continue;
          add(f, out);
        }
      }
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final w in out)
          Padding(
            padding: EdgeInsets.only(bottom: w is _GroupHeader ? Space.x2 : Space.x4),
            child: w,
          ),
      ],
    );
  }
}

class _GroupHeader extends StatelessWidget {
  const _GroupHeader({required this.title, required this.open, required this.onTap, this.count});

  final String title;
  final bool open;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        borderRadius: Radii.controlAll,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 48),
          child: Row(
            children: [
              Expanded(
                child: Text(title, style: context.text.titleSmall!.copyWith(color: p.textSecondary)),
              ),
              if (count != null) Text('$count', style: monoStyle(context, size: 12, color: p.textMuted)),
              const SizedBox(width: Space.x2),
              Icon(open ? Ic.chevronUp : Ic.chevronDown, size: 18, color: p.textMuted),
            ],
          ),
        ),
      ),
    );
  }
}

/// The input for one setting.
class FormFieldEditor extends ConsumerStatefulWidget {
  const FormFieldEditor({
    super.key,
    required this.spec,
    required this.name,
    required this.model,
    required this.system,
    this.place = const {},
    this.picker,
    this.pickers,
    this.problem,
  });

  final FieldSpec spec;

  /// Its real name, like `net0` for `net[n]`.
  final String name;
  final FormModel model;
  final String system;
  final Map<String, String> place;
  final Picker? picker;
  final PickerFinder? pickers;
  final String? problem;

  @override
  ConsumerState<FormFieldEditor> createState() => _FormFieldEditorState();
}

class _FormFieldEditorState extends ConsumerState<FormFieldEditor> {
  late final _text = TextEditingController(text: widget.model.text(widget.name));
  bool _hidden = true;
  bool _loading = false;

  /// What the numbers stand for, once it is read.
  Map<String, String> _names = const {};

  FieldSpec get f => widget.spec;
  FormModel get m => widget.model;

  @override
  void initState() {
    super.initState();
    // What is typed here now can be seen while it is typed.
    if (f.multiline && m.text(widget.name).isEmpty) _hidden = false;
    if (f.namesThings && widget.picker != null && m.text(widget.name).isNotEmpty) unawaited(_readNames());
  }

  Future<void> _readNames() async {
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final found = await widget.picker!(PickScope(client: client, place: widget.place, values: m.values));
      if (mounted) setState(() => _names = {for (final c in found) c.value: c.label});
    } catch (_) {
      // The numbers stay.
    }
  }

  @override
  void didUpdateWidget(FormFieldEditor old) {
    super.didUpdateWidget(old);
    final now = m.text(widget.name);
    if (_text.text != now) _text.text = now;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  String get _label {
    final n = widget.name;
    return f.indexed ? '${f.title} ${n.substring(f.base.length)}' : f.title;
  }

  String? get _help {
    final first = f.help.split(RegExp(r'(?<=[.!?]) ')).first;
    final text = first.length > 140 ? '${first.substring(0, 137)}…' : first;
    return text.isEmpty ? null : text.replaceFirst(RegExp(r'\.$'), '');
  }

  bool get _hasMore => f.more.isNotEmpty || (f.help.length > (_help ?? '').length + 2);

  void _explain() => unawaited(
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x6),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_label, style: context.text.titleLarge),
            const SizedBox(height: Space.x1),
            Text(widget.name, style: monoStyle(context, size: 12, color: context.palette.textMuted)),
            const SizedBox(height: Space.x3),
            if (f.help.isNotEmpty) SelectableText(f.help, style: context.text.bodyMedium),
            if (f.more.isNotEmpty) ...[
              const SizedBox(height: Space.x3),
              SelectableText(f.more, style: context.text.bodyMedium!.copyWith(color: context.palette.textSecondary)),
            ],
          ],
        ),
      ),
    ),
  );

  Widget? get _info => _hasMore
      ? IconButton(
          tooltip: 'About $_label',
          onPressed: _explain,
          icon: Icon(Ic.info, size: 16, color: context.palette.textMuted),
        )
      : null;

  Future<void> _pick({required bool many}) async {
    setState(() => _loading = true);
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final found = await widget.picker!(PickScope(client: client, place: widget.place, values: m.values));
      if (!mounted) return;
      setState(() {
        _loading = false;
        _names = {for (final c in found) c.value: c.label};
      });
      final now = m.text(widget.name).split(RegExp('[,; ]+')).where((s) => s.isNotEmpty).toList();
      final picked = await pickChoices(context, title: _label, choices: found, picked: now, many: many);
      if (picked == null) return;
      m.set(widget.name, f.kind == FieldKind.list ? picked : picked.join(','));
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      showMessage(context, describeError(e).$2);
    }
  }

  bool get _many => f.kind == FieldKind.list || f.format.endsWith('-list');

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    if (f.kind == FieldKind.boolean) return _switch(context);
    if (f.kind == FieldKind.choice || (f.kind == FieldKind.list && f.item?.kind == FieldKind.choice)) {
      return f.kind == FieldKind.choice ? _dropdown(context) : _chips(context, f.item!.options);
    }
    if (f.kind == FieldKind.props || (f.kind == FieldKind.list && (f.item?.parts.isNotEmpty ?? false))) {
      return f.kind == FieldKind.props ? _props(context) : _propsList(context);
    }
    if (f.namesThings && widget.picker != null) return _named(context);
    final number = f.kind == FieldKind.integer || f.kind == FieldKind.number;
    final pickButton = widget.picker == null
        ? null
        : _loading
        ? const Padding(
            padding: EdgeInsets.all(Space.x4),
            child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.5)),
          )
        : IconButton(
            tooltip: 'Choose ${_label.toLowerCase()}',
            onPressed: f.readOnly ? null : () => _pick(many: _many),
            icon: const Icon(Ic.chevronsUpDown, size: 18),
          );
    final secret = f.secret
        ? IconButton(
            tooltip: _hidden ? 'Show' : 'Hide',
            onPressed: () => setState(() => _hidden = !_hidden),
            icon: Icon(_hidden ? Ic.eye : Ic.eyeOff, size: 18),
          )
        : null;
    final hint = f.hint ?? (f.fallback != null ? '${f.fallback}' : null);
    // Several lines can't be shown as dots, so a filled one stays closed
    // until it is asked for.
    if (f.secret && f.multiline && _hidden && _text.text.isNotEmpty) return _closed(context);
    return TextField(
      controller: _text,
      readOnly: f.readOnly,
      obscureText: f.secret && _hidden && !f.multiline,
      autocorrect: false,
      enableSuggestions: false,
      enableIMEPersonalizedLearning: false,
      smartDashesType: SmartDashesType.disabled,
      smartQuotesType: SmartQuotesType.disabled,
      keyboardType: number
          ? TextInputType.numberWithOptions(decimal: f.kind == FieldKind.number, signed: (f.min ?? 0) < 0)
          : f.multiline
          ? TextInputType.multiline
          : TextInputType.text,
      maxLines: f.multiline ? 8 : 1,
      minLines: f.multiline ? 3 : 1,
      inputFormatters: number ? [FilteringTextInputFormatter.allow(RegExp(r'[0-9.\-]'))] : null,
      style: number || f.multiline || f.format.isNotEmpty ? monoStyle(context, size: 14) : null,
      onChanged: (v) => m.set(
        widget.name,
        f.kind == FieldKind.list
            ? v.split(RegExp('[,;\n]+')).map((s) => s.trim()).where((s) => s.isNotEmpty).toList()
            : v,
      ),
      decoration: InputDecoration(
        labelText: f.optional ? _label : '$_label *',
        hintText: hint == null || f.secret ? null : hint,
        hintStyle: TextStyle(color: p.textMuted),
        helperText: _help,
        helperMaxLines: 3,
        errorText: widget.problem,
        floatingLabelBehavior: hint == null ? null : FloatingLabelBehavior.always,
        suffixIcon: pickButton == null && secret == null && _info == null
            ? null
            : Row(mainAxisSize: MainAxisSize.min, children: [?_info, ?secret, ?pickButton]),
      ),
    );
  }

  Widget _closed(BuildContext context) {
    final p = context.palette;
    final names = [
      for (final l in _text.text.split('\n'))
        if (RegExp(r'^\s*[A-Za-z_][\w.-]*=').hasMatch(l)) l.substring(0, l.indexOf('=')).trim(),
    ];
    return Panel(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(_label, style: context.text.labelMedium!.copyWith(color: p.textSecondary)),
          const SizedBox(height: Space.x1),
          Text(
            names.isEmpty ? '••••••••' : names.join(', '),
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: monoStyle(context, size: 12.5),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => setState(() => _hidden = false),
              icon: const Icon(Ic.eye, size: 16),
              label: Text(f.readOnly ? 'Show' : 'Show and edit'),
            ),
          ),
        ],
      ),
    );
  }

  /// Things by their names, picked from a list.
  Widget _named(BuildContext context) {
    final p = context.palette;
    final now = m.text(widget.name).split(RegExp('[,; ]+')).where((s) => s.isNotEmpty && s != '0').toList();
    return Panel(
      onTap: f.readOnly || _loading ? null : () => _pick(many: _many),
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x2, Space.x3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.optional ? _label : '$_label *', style: context.text.bodyMedium),
                const SizedBox(height: 2),
                Text(
                  now.isEmpty ? (_help ?? 'None') : now.map((v) => _names[v] ?? v).join(', '),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.bodySmall!.copyWith(color: p.textSecondary),
                ),
                if (widget.problem != null)
                  Text(widget.problem!, style: context.text.bodySmall!.copyWith(color: p.tones.danger)),
              ],
            ),
          ),
          if (now.isNotEmpty && f.optional && !f.readOnly)
            IconButton(
              tooltip: 'Clear $_label',
              onPressed: () => m.set(widget.name, f.kind == FieldKind.list ? <String>[] : null),
              icon: const Icon(Ic.x, size: 16),
            ),
          Padding(
            padding: const EdgeInsets.all(Space.x2),
            child: _loading
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 1.5))
                : Icon(Ic.chevronsUpDown, size: 18, color: p.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _switch(BuildContext context) {
    final set = m[widget.name];
    final fallback = f.fallback == 1 || f.fallback == true || f.fallback == '1';
    return Material(
      type: MaterialType.transparency,
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(_label, style: context.text.bodyMedium),
        subtitle: _help == null
            ? null
            : Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text(_help!, style: context.text.bodySmall)),
                  if (_hasMore)
                    InkResponse(
                      radius: 20,
                      onTap: _explain,
                      child: Padding(
                        padding: const EdgeInsets.only(left: Space.x2),
                        child: Icon(
                          Ic.info,
                          size: 16,
                          color: context.palette.textMuted,
                          semanticLabel: 'About $_label',
                        ),
                      ),
                    ),
                ],
              ),
        value: set is bool ? set : fallback,
        onChanged: f.readOnly ? null : (v) => m.set(widget.name, v),
      ),
    );
  }

  Widget _dropdown(BuildContext context) {
    final now = m.text(widget.name);
    final fallback = f.fallback == null ? '' : '${f.fallback}';
    final known = {...f.options, if (now.isNotEmpty) now};
    String words(String v) => f.optionLabels[v] ?? v;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey('${widget.name}:$now'),
          initialValue: now,
          isExpanded: true,
          icon: const Icon(Ic.chevronDown, size: 18),
          items: [
            if (f.optional || now.isEmpty)
              DropdownMenuItem(
                value: '',
                child: Text(
                  fallback.isEmpty ? (f.optional ? 'Default' : 'Choose') : 'Default (${words(fallback)})',
                  style: TextStyle(color: context.palette.textMuted),
                ),
              ),
            for (final o in known)
              DropdownMenuItem(
                value: o,
                child: Text(words(o), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: f.readOnly ? null : (v) => m.set(widget.name, v),
          decoration: InputDecoration(
            labelText: f.optional ? _label : '$_label *',
            helperText: _help,
            helperMaxLines: 3,
            errorText: widget.problem,
            prefixIcon: _info,
          ),
        ),
      ],
    );
  }

  Widget _chips(BuildContext context, List<String> options) {
    final now = (m[widget.name] as List<Object?>?)?.map((e) => '$e').toList() ?? const <String>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(_label, style: context.text.labelMedium),
        const SizedBox(height: Space.x2),
        Wrap(
          spacing: Space.x2,
          runSpacing: Space.x1,
          children: [
            for (final o in {...options, ...now})
              FilterChip(
                label: Text(f.optionLabels[o] ?? o),
                selected: now.contains(o),
                onSelected: (on) => m.set(widget.name, on ? [...now, o] : ([...now]..remove(o))),
              ),
          ],
        ),
        if (_help != null) Text(_help!, style: context.text.bodySmall),
      ],
    );
  }

  Future<void> _editProps() async {
    final text = await editFieldPage(
      context,
      spec: f,
      name: widget.name,
      value: m.text(widget.name),
      system: widget.system,
      place: widget.place,
      outer: m.values,
      pickers: widget.pickers,
    );
    if (text != null) m.set(widget.name, text);
  }

  Widget _props(BuildContext context) {
    final p = context.palette;
    final now = m.text(widget.name);
    return Panel(
      onTap: f.readOnly ? null : _editProps,
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x2, Space.x3),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(f.optional ? _label : '$_label *', style: context.text.bodyMedium),
                const SizedBox(height: 2),
                Text(
                  now.isEmpty ? (_help ?? 'Not set') : now.replaceAll(',', ', '),
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: now.isEmpty ? context.text.bodySmall : monoStyle(context, size: 12, color: p.textSecondary),
                ),
                if (widget.problem != null)
                  Text(widget.problem!, style: context.text.bodySmall!.copyWith(color: p.tones.danger)),
              ],
            ),
          ),
          if (now.isNotEmpty && f.optional && !f.readOnly)
            IconButton(
              tooltip: 'Clear $_label',
              onPressed: () => m.set(widget.name, null),
              icon: const Icon(Ic.x, size: 16),
            ),
          Padding(
            padding: const EdgeInsets.all(Space.x2),
            child: Icon(Ic.chevronRight, size: 18, color: p.textMuted),
          ),
        ],
      ),
    );
  }

  Widget _propsList(BuildContext context) {
    final now = (m[widget.name] as List<Object?>?)?.map((e) => '$e').toList() ?? const <String>[];
    Future<void> edit(int i) async {
      final text = await editFieldPage(
        context,
        spec: f.item!.copyWith(label: _label),
        name: widget.name,
        value: i < now.length ? now[i] : '',
        system: widget.system,
        place: widget.place,
        outer: m.values,
        pickers: widget.pickers,
      );
      if (text == null) return;
      final next = [...now];
      i < next.length ? next[i] = text : next.add(text);
      m.set(widget.name, next.where((s) => s.isNotEmpty).toList());
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(_label, style: context.text.labelMedium),
        for (final (i, v) in now.indexed)
          Padding(
            padding: const EdgeInsets.only(top: Space.x2),
            child: Panel(
              padding: const EdgeInsets.only(left: Space.x4),
              onTap: () => edit(i),
              child: Row(
                children: [
                  Expanded(child: Text(v.replaceAll(',', ', '), style: monoStyle(context, size: 12))),
                  IconButton(
                    tooltip: 'Remove',
                    onPressed: () => m.set(widget.name, [...now]..removeAt(i)),
                    icon: const Icon(Ic.x, size: 16),
                  ),
                ],
              ),
            ),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => edit(now.length),
            icon: const Icon(Ic.plus, size: 16),
            label: const Text('Add'),
          ),
        ),
        if (_help != null) Text(_help!, style: context.text.bodySmall),
      ],
    );
  }
}

/// Edits a setting made of parts on its own page. Returns its text, or null
/// when the person went back.
Future<String?> editFieldPage(
  BuildContext context, {
  required FieldSpec spec,
  required String name,
  required String value,
  required String system,
  Map<String, String> place = const {},
  Map<String, Object?> outer = const {},
  PickerFinder? pickers,
}) => Navigator.of(context).push<String>(
  MaterialPageRoute(
    builder: (_) => _PropsPage(
      spec: spec,
      name: name,
      value: value,
      system: system,
      place: {
        ...place,
        for (final e in outer.entries)
          if (e.value is String) e.key: e.value! as String,
      },
      pickers: pickers,
    ),
  ),
);

class _PropsPage extends StatefulWidget {
  const _PropsPage({
    required this.spec,
    required this.name,
    required this.value,
    required this.system,
    required this.place,
    this.pickers,
  });

  final FieldSpec spec;
  final String name;
  final String value;
  final String system;
  final Map<String, String> place;
  final PickerFinder? pickers;

  @override
  State<_PropsPage> createState() => _PropsPageState();
}

class _PropsPageState extends State<_PropsPage> {
  late final _known = parseProps(widget.value, widget.spec.parts);
  late final _model = FormModel(
    fields: widget.spec.parts.isEmpty
        ? [FieldSpec(widget.name, label: widget.spec.title, optional: false, format: widget.spec.format)]
        : widget.spec.parts,
    initial: widget.spec.parts.isEmpty ? {widget.name: widget.value} : _known,
  );
  Map<String, String> _problems = const {};

  void _done() {
    final problems = _model.problems();
    if (problems.isNotEmpty) {
      setState(() => _problems = problems);
      return;
    }
    if (widget.spec.parts.isEmpty) {
      Navigator.of(context).pop(_model.text(widget.name));
      return;
    }
    final names = {for (final p in widget.spec.parts) p.name};
    final values = <String, String>{
      // Keys this app doesn't know stay as they were.
      for (final e in _known.entries)
        if (!names.contains(e.key)) e.key: e.value,
      for (final e in _model.values.entries)
        e.key: switch (e.value) {
          final bool b => b ? '1' : '0',
          final List<dynamic> l => l.join(';'),
          final v => '$v',
        },
    };
    Navigator.of(context).pop(printProps(values, widget.spec.parts));
  }

  @override
  void dispose() {
    _model.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final n = widget.spec.indexed ? ' ${widget.name.substring(widget.spec.base.length)}' : '';
    return Scaffold(
      appBar: AppBar(title: Text('${widget.spec.title}$n')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x8),
        children: [
          if (widget.spec.help.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: Space.x4),
              child: Text(
                widget.spec.help,
                style: context.text.bodySmall!.copyWith(color: context.palette.textSecondary),
              ),
            ),
          SystemForm(
            model: _model,
            system: widget.system,
            place: widget.place,
            pickers: widget.pickers,
            problems: _problems,
          ),
        ],
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: _model,
        builder: (context, _) => EditorBar(dirty: _model.isDirty, busy: false, primaryLabel: 'Done', onPrimary: _done),
      ),
    );
  }
}

/// Lets the person pick one or [many] of [choices]. A search field shows
/// above long lists.
Future<List<String>?> pickChoices(
  BuildContext context, {
  required String title,
  required List<Choice> choices,
  List<String> picked = const [],
  bool many = false,
}) => showModalBottomSheet<List<String>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => _ChoiceSheet(title: title, choices: choices, picked: picked, many: many),
);

class _ChoiceSheet extends StatefulWidget {
  const _ChoiceSheet({required this.title, required this.choices, required this.picked, required this.many});
  final String title;
  final List<Choice> choices;
  final List<String> picked;
  final bool many;

  @override
  State<_ChoiceSheet> createState() => _ChoiceSheetState();
}

class _ChoiceSheetState extends State<_ChoiceSheet> {
  late final _picked = [...widget.picked];
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final shown = [
      for (final c in widget.choices)
        if (_filter.isEmpty || '${c.value} ${c.label} ${c.detail ?? ''}'.toLowerCase().contains(_filter)) c,
    ];
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x3),
              child: Text(widget.title, style: context.text.titleLarge),
            ),
            if (widget.choices.length > 8)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x2),
                child: TextField(
                  autocorrect: false,
                  onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
                  decoration: const InputDecoration(
                    hintText: 'Search',
                    prefixIcon: Icon(Ic.search, size: 18),
                    isDense: true,
                  ),
                ),
              ),
            if (shown.isEmpty)
              Padding(
                padding: const EdgeInsets.all(Space.x6),
                child: Text(
                  widget.choices.isEmpty ? 'There is nothing to choose from' : 'Nothing matches',
                  textAlign: TextAlign.center,
                  style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
                ),
              ),
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: shown.length,
                itemBuilder: (context, i) {
                  final c = shown[i];
                  final on = _picked.contains(c.value);
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: Space.x5),
                    title: Text(c.label, maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: (c.detail ?? '').isEmpty ? null : Text(c.detail!, maxLines: 2),
                    trailing: on ? const Icon(Ic.check, size: 18) : null,
                    selected: on,
                    onTap: () {
                      if (!widget.many) return Navigator.of(context).pop([c.value]);
                      setState(() => on ? _picked.remove(c.value) : _picked.add(c.value));
                    },
                  );
                },
              ),
            ),
            if (widget.many)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.x5, Space.x3, Space.x5, Space.x5),
                child: FilledButton(onPressed: () => Navigator.of(context).pop(_picked), child: const Text('Done')),
              ),
          ],
        ),
      ),
    );
  }
}

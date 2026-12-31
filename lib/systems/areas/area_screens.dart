import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/util/json.dart';
import '../../core/util/redact.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../forms/api_schema.dart';
import '../forms/call_form_screen.dart';
import '../forms/field_spec.dart';
import '../forms/form_model.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'area.dart';
import 'values.dart';

/// Runs one step of an area: opens its page, asks with a form, or asks once
/// and does it.
Future<void> runStep(
  BuildContext context, {
  required String system,
  required AreaStep step,
  required Place place,
  required J item,
  required String name,
}) async {
  if (step.page != null) {
    await openPage<void>(context, step.page!(system, place, item));
    return;
  }
  void answered(Object? answer) {
    final text = step.answer?.call(answer);
    if (text != null && text.isNotEmpty) unawaited(showSecret(step.label, text));
  }

  if (step.plan != null) {
    await openPage<bool>(
      context,
      CallFormScreen(
        system: system,
        verb: step.verb,
        path: step.path,
        place: place,
        title: name.isEmpty ? step.label : '${step.label}: $name',
        plan: step.plan!,
        preset: step.preset?.call(item) ?? const {},
        fixed: step.values?.call(item) ?? const {},
        submit: step.submit ?? step.label,
        confirm: step.confirmFor ?? (step.confirm == null ? null : (_) => step.confirm!(item)),
        destructive: step.destructive,
        typeToConfirm: step.typed ? name : null,
        done: step.done,
        onAnswer: answered,
      ),
    );
    return;
  }
  await runCall(
    context,
    system: system,
    verb: step.verb,
    path: fillPath(step.path, place),
    values: step.values?.call(item) ?? const {},
    label: name.isEmpty ? step.label : '${step.label}: $name',
    confirm: step.confirm?.call(item),
    confirmLabel: step.label,
    destructive: step.destructive,
    typeToConfirm: step.typed ? name : null,
    done: step.done,
    onAnswer: answered,
  );
}

/// Shows something the system says only once, to copy.
Future<void> showSecret(String title, String text) async {
  final navigator = appNavigator?.call();
  if (navigator == null) return;
  await showDialog<void>(
    context: navigator.context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: SelectableText(text, style: monoStyle(context, size: 13))),
      actions: [
        TextButton(
          onPressed: () =>
              copyToClipboard(context, text, what: 'It', secret: true, clearAfter: const Duration(minutes: 1)),
          child: const Text('Copy'),
        ),
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Close')),
      ],
    ),
  );
}

bool _stepOffered(SystemAccess access, AreaStep s, Place place, J item) =>
    (s.page != null || access.can(s.verb, s.path, place)) && (s.when?.call(item) ?? true);

/// The things of one [Area].
class AreaListScreen extends ConsumerWidget {
  const AreaListScreen({super.key, required this.system, required this.area, this.place = const {}});

  final String system;
  final Area area;
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final tools = [
      for (final t in area.tools)
        if (_stepOffered(access, t, place, const J({}))) t,
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(area.title),
        actions: [
          for (final t in tools.take(2))
            IconButton(
              tooltip: t.label,
              icon: Icon(t.icon, size: 20),
              onPressed: () => runStep(context, system: system, step: t, place: place, item: const J({}), name: ''),
            ),
          if (tools.length > 2)
            PopupMenuButton<AreaStep>(
              icon: const Icon(Ic.ellipsisVertical, size: 20),
              onSelected: (t) => runStep(context, system: system, step: t, place: place, item: const J({}), name: ''),
              itemBuilder: (_) => [for (final t in tools.skip(2)) PopupMenuItem(value: t, child: Text(t.label))],
            ),
        ],
      ),
      floatingActionButton: AreaCreateButton(system: system, area: area, place: place),
      body: AreaList(system: system, area: area, place: place),
    );
  }
}

/// Starts adding one, after asking which kind where there are several.
class AreaCreateButton extends ConsumerWidget {
  const AreaCreateButton({super.key, required this.system, required this.area, required this.place});

  final String system;
  final Area area;
  final Place place;

  static Future<void> start(BuildContext context, SystemAccess access, String system, Area area, Place place) async {
    String? type;
    var kinds = area.types;
    final template = area.createPath ?? area.path;
    if (area.pathOfType != null) {
      kinds = {
        for (final e in kinds.entries)
          if (access.can('POST', area.pathOfType!(e.key), place)) e.key: e.value,
      };
    }
    if (kinds.isNotEmpty) {
      final picked = await pickChoicesFrom(context, 'What kind?', kinds);
      if (picked == null || !context.mounted) return;
      type = picked;
    }
    final path = type != null && area.pathOfType != null ? area.pathOfType!(type) : template;
    final method = access.schema?.method('POST', path);
    final typeKey = area.kindKey ?? method?.typeKey ?? (method?.field('type') != null ? 'type' : null);
    await openPage<bool>(
      context,
      CallFormScreen(
        system: system,
        verb: 'POST',
        path: path,
        place: place,
        title: area.createTitle ?? (type == null ? _add(area) : 'Add ${kinds[type]}'),
        plan: area.create ?? const FormPlan(),
        preset: area.preset,
        fixed: {if (type != null && area.pathOfType == null && typeKey != null) typeKey: type},
        type: type,
        submit: 'Add',
        done: 'Added',
        prepare: area.prepare,
        onAnswer: (answer) {
          final text = area.created?.call(answer);
          if (text != null && text.isNotEmpty) unawaited(showSecret('Shown only once', text));
        },
      ),
    );
  }

  static String _add(Area a) => a.createLabel ?? 'Add';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final can = area.create != null || area.types.isNotEmpty
        ? (area.pathOfType == null
              ? access.can('POST', area.createPath ?? area.path, place)
              : area.types.keys.any((t) => access.can('POST', area.pathOfType!(t), place)))
        : false;
    if (!can || access.schema == null) return const SizedBox.shrink();
    return CreateButton(label: _add(area), onPressed: () => start(context, access, system, area, place));
  }
}

Future<String?> pickChoicesFrom(BuildContext context, String title, Map<String, String> choices) =>
    showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => ConstrainedBox(
        constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.7),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.only(bottom: Space.x4),
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x2),
              child: Text(title, style: context.text.titleLarge),
            ),
            for (final e in choices.entries)
              ListTile(
                contentPadding: const EdgeInsets.symmetric(horizontal: Space.x5),
                title: Text(e.value),
                onTap: () => Navigator.of(context).pop(e.key),
              ),
          ],
        ),
      ),
    );

/// The rows of an area, for its own page or a tab.
class AreaList extends ConsumerStatefulWidget {
  const AreaList({super.key, required this.system, required this.area, this.place = const {}});

  final String system;
  final Area area;
  final Place place;

  @override
  ConsumerState<AreaList> createState() => _AreaListState();
}

class _AreaListState extends ConsumerState<AreaList> {
  String _filter = '';

  @override
  Widget build(BuildContext context) {
    final a = widget.area, system = widget.system, place = widget.place;
    final access = watchAccess(ref, system);
    final path = fillPath(a.path, place);
    final template = a.itemPath(access);
    final key = template == null ? 'id' : Area.keyOf(template);
    return SystemBody(
      system: system,
      value: watchGet(ref, system, path, a.query),
      onRetry: () => refreshGet(ref, system, path, a.query),
      builder: (context, data) {
        final all = [
          for (final row in a.listOf?.call(data) ?? jList(data))
            if (a.keep?.call(row, place) ?? true) row,
        ];
        if (a.order != null) all.sort(a.order);
        final shown = _filter.isEmpty
            ? all
            : [
                for (final r in all)
                  if ('${a.nameIn(r, key)} ${a.line?.call(r) ?? ''}'.toLowerCase().contains(_filter)) r,
              ];
        return Column(
          children: [
            if (a.note != null) InlineNotice(a.note!, tone: NoticeTone.info),
            if (all.length > 10)
              ListFilterField(
                hint: 'Search ${a.title.toLowerCase()}',
                onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: () => refreshGet(ref, system, path, a.query),
                child: shown.isEmpty
                    ? ListView(
                        children: [
                          const SizedBox(height: Space.x12),
                          all.isEmpty
                              ? EmptyState(icon: a.icon, title: a.empty ?? 'Nothing here yet')
                              : const NoMatches(),
                        ],
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 96),
                        itemCount: shown.length,
                        separatorBuilder: (_, _) => const SizedBox(height: Space.x2),
                        itemBuilder: (context, i) => _tile(context, access, shown[i], template, key),
                      ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _tile(BuildContext context, SystemAccess access, J row, String? template, String key) {
    final a = widget.area;
    final p = context.palette;
    final name = a.nameIn(row, key), line = a.line?.call(row) ?? '';
    final state = a.state?.call(row);
    void open() {
      final own = a.open?.call(widget.system, widget.place, row);
      unawaited(
        openPage<void>(
          context,
          own ??
              AreaItemScreen(
                system: widget.system,
                area: a,
                place: {...widget.place, key: a.idIn(row, key), ...?a.placeOf?.call(row)},
                row: row,
              ),
        ),
      );
    }

    return Panel(
      onTap: open,
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x2, Space.x3),
      child: Row(
        children: [
          if (a.leading != null) ...[a.leading!(context, row), const SizedBox(width: Space.x3)],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name.isEmpty ? '–' : name,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.text.titleSmall,
                ),
                if (state != null) ...[
                  const SizedBox(height: Space.x1),
                  StatusLabel('', text: state.$1, tone: state.$2, dense: true),
                ],
                if (line.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    line,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.labelSmall!.copyWith(color: p.textMuted),
                  ),
                ],
              ],
            ),
          ),
          Icon(Ic.chevronRight, size: 18, color: p.textMuted),
        ],
      ),
    );
  }
}

/// One thing of an [Area]: every value it has, its steps and what belongs to
/// it.
class AreaItemScreen extends ConsumerWidget {
  const AreaItemScreen({super.key, required this.system, required this.area, required this.place, required this.row});

  final String system;
  final Area area;

  /// The place with the thing itself in it.
  final Place place;

  /// What the list said about it.
  final J row;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final template = area.itemPath(access);
    final canRead = area.reads && template != null && access.can('GET', template, place);
    final path = template == null ? null : fillPath(template, place);
    final value = canRead ? watchGet(ref, system, path!) : AsyncData<dynamic>(row.raw);
    final key = template == null ? 'id' : Area.keyOf(template);
    final name = area.nameIn(row, key);
    final canEdit = area.edits && template != null && access.schema != null && access.can('PUT', template, place);
    final canDelete = area.deletes && template != null && access.can('DELETE', template, place);
    final steps = [
      for (final s in area.steps)
        if (_stepOffered(access, s, place, row)) s,
    ];
    final children = [
      for (final c in area.children)
        if (c.offered(access, place)) c,
    ];
    J merged(Object? data) => J({...row.raw, if (data is Map) ...J.of(data).raw});
    return Scaffold(
      appBar: AppBar(
        title: Text(name.isEmpty ? area.title : name, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          if (canEdit)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Ic.pencil, size: 20),
              onPressed: value.hasValue ? () => _edit(context, template, name, merged(value.value)) : null,
            ),
          if (canDelete)
            IconButton(
              tooltip: 'Remove',
              icon: const Icon(Ic.trash2, size: 20),
              onPressed: () => _delete(context, template, name),
            ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => canRead ? refreshGet(ref, system, path!) : Future<void>.value(),
        builder: (context, data) {
          final item = merged(data);
          final state = area.state?.call(item);
          final methods = [
            if (template != null) ...[access.schema?.method('PUT', template)],
            access.schema?.method('POST', area.createPath ?? area.path),
          ];
          return RefreshIndicator(
            onRefresh: () => canRead ? refreshGet(ref, system, path!) : Future<void>.value(),
            child: ListView(
              padding: pagePadding,
              children: [
                if (state != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x3),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: StatusLabel('', text: state.$1, tone: state.$2),
                    ),
                  ),
                if (steps.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x4),
                    child: StepBar(system: system, steps: steps, place: place, item: item, name: name),
                  ),
                if (children.isNotEmpty) ...[
                  LinkPanel([
                    for (final c in children)
                      LinkRow(
                        c.icon,
                        c.title,
                        () => openPage<void>(context, c.page(system, place)),
                        subtitle: c.subtitle,
                      ),
                  ]),
                  const SizedBox(height: Space.x4),
                ],
                ValuesPanel(item, methods: methods, hidden: area.hidden, shown: area.shown),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _edit(BuildContext context, String template, String name, J item) => openPage<bool>(
    context,
    CallFormScreen(
      system: system,
      verb: 'PUT',
      path: template,
      place: place,
      title: 'Edit $name',
      initial: area.editInitial?.call(item) ?? item.raw,
      type: area.typeOf?.call(item) ?? (item.str('type').isEmpty ? null : item.str('type')),
      plan: area.edit ?? area.create ?? const FormPlan(),
      whole: area.whole,
      done: 'Saved',
      prepare: area.prepare,
      onAnswer: (answer) {
        final text = area.created?.call(answer);
        if (text != null && text.isNotEmpty) unawaited(showSecret('Shown only once', text));
      },
    ),
  );

  Future<void> _delete(BuildContext context, String template, String name) async {
    final text = area.deleteText?.call(row) ?? '“$name” is removed for good. Nothing else is deleted with it';
    if (area.deletePlan != null) {
      final gone = await openPage<bool>(
        context,
        CallFormScreen(
          system: system,
          verb: 'DELETE',
          path: template,
          place: place,
          title: 'Remove $name',
          plan: area.deletePlan!,
          submit: 'Remove',
          confirm: (_) => text,
          destructive: true,
          typeToConfirm: area.typedDelete ? name : null,
          done: 'Removed $name',
        ),
      );
      if ((gone ?? false) && context.mounted) Navigator.of(context).pop();
      return;
    }
    final ok = await runCall(
      context,
      system: system,
      verb: 'DELETE',
      path: fillPath(template, place),
      label: 'Remove $name',
      confirm: text,
      confirmLabel: 'Remove',
      destructive: true,
      typeToConfirm: area.typedDelete ? name : null,
      done: 'Removed $name',
    );
    if (ok && context.mounted) Navigator.of(context).pop();
  }
}

/// The steps of a thing as buttons.
class StepBar extends StatelessWidget {
  const StepBar({
    super.key,
    required this.system,
    required this.steps,
    required this.place,
    required this.item,
    required this.name,
  });

  final String system;
  final List<AreaStep> steps;
  final Place place;
  final J item;
  final String name;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Wrap(
      spacing: Space.x2,
      runSpacing: Space.x2,
      children: [
        for (final s in steps)
          if (s.primary)
            FilledButton.icon(
              onPressed: () => runStep(context, system: system, step: s, place: place, item: item, name: name),
              icon: Icon(s.icon, size: 16),
              label: Text(s.label),
            )
          else
            OutlinedButton.icon(
              onPressed: () => runStep(context, system: system, step: s, place: place, item: item, name: name),
              icon: Icon(s.icon, size: 16),
              label: Text(s.label),
              style: s.destructive ? OutlinedButton.styleFrom(foregroundColor: p.tones.danger) : null,
            ),
      ],
    );
  }
}

/// Every value of an object, with the words the API's description gives.
class ValuesPanel extends StatelessWidget {
  const ValuesPanel(this.item, {super.key, this.methods = const [], this.hidden = const {}, this.shown = const {}});

  final J item;
  final List<ApiMethod?> methods;
  final Set<String> hidden;
  final Map<String, String Function(Object? value, J row)> shown;

  @override
  Widget build(BuildContext context) {
    FieldSpec? spec(String k) {
      for (final m in methods) {
        final f = m?.field(k);
        if (f != null) return f;
      }
      return null;
    }

    final rows = <(String, String, bool)>[], secrets = <(String, String)>[];
    for (final e in item.raw.entries) {
      if (e.key == 'digest' || hidden.contains(e.key)) continue;
      final f = spec(e.key);
      final base = f == null || !f.indexed ? FieldSpec.words(e.key) : '${f.title} ${e.key.substring(f.base.length)}';
      final label = f?.indexed ?? false ? base : (f?.title ?? base);
      // A page the app has words of its own for says what it wants to show.
      if (!shown.containsKey(e.key) && e.value is String && ((f?.secret ?? false) || isSecretSetting(e.key))) {
        if (e.value != '') secrets.add((label, '${e.value}'.replaceAll('\u0000', '\n')));
        continue;
      }
      if (f?.secret ?? false) continue;
      final text = shown[e.key]?.call(e.value, item) ?? showValue(e.key, e.value, f);
      if (text.isEmpty) continue;
      rows.add((label, text, text.length > 90 || text.contains('\n')));
    }
    if (rows.isEmpty && secrets.isEmpty) return const EmptyState(icon: Ic.circleDashed, title: 'Nothing set');
    final p = context.palette;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, (label, text, long)) in rows.indexed) ...[
            if (i > 0) const Divider(indent: Space.x4),
            if (long)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(label, style: context.text.bodyMedium!.copyWith(color: p.textSecondary)),
                    const SizedBox(height: Space.x1),
                    SelectableText(text, style: monoStyle(context, size: 12)),
                  ],
                ),
              )
            else
              KeyValueRow(label, text, copyable: text.length > 24, mono: text.contains(RegExp('[:/=@]'))),
          ],
          for (final (i, (label, text)) in secrets.indexed) ...[
            if (i > 0 || rows.isNotEmpty) const Divider(indent: Space.x4),
            _HiddenValue(label, text),
          ],
        ],
      ),
    );
  }
}

/// A secret of a system: shown and copied only when asked for.
class _HiddenValue extends StatefulWidget {
  const _HiddenValue(this.label, this.value);

  final String label;
  final String value;

  @override
  State<_HiddenValue> createState() => _HiddenValueState();
}

class _HiddenValueState extends State<_HiddenValue> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(left: Space.x4, right: Space.x1),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(widget.label, style: context.text.bodyMedium!.copyWith(color: context.palette.textSecondary)),
              Text(
                _open ? widget.value : '••••••••',
                semanticsLabel: _open ? null : 'Hidden',
                style: monoStyle(context, size: 12.5),
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: _open ? 'Hide ${widget.label}' : 'Show ${widget.label}',
          icon: Icon(_open ? Ic.eyeOff : Ic.eye, size: 18),
          onPressed: () => setState(() => _open = !_open),
        ),
        IconButton(
          tooltip: 'Copy ${widget.label}',
          icon: const Icon(Ic.copy, size: 18),
          onPressed: () => copyToClipboard(
            context,
            widget.value,
            what: widget.label,
            secret: true,
            clearAfter: const Duration(minutes: 1),
          ),
        ),
      ],
    ),
  );
}

/// Settings there is only one of, like the options of a cluster.
class AreaSingleScreen extends ConsumerWidget {
  const AreaSingleScreen({super.key, required this.system, required this.area, this.place = const {}});

  final String system;
  final Area area;
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    final path = fillPath(area.path, place);
    final value = watchGet(ref, system, path, area.query);
    final canEdit = area.edits && access.schema != null && access.can('PUT', area.item ?? area.path, place);
    J read(Object? data) => area.listOf != null ? (area.listOf!(data).firstOrNull ?? const J({})) : J.of(data);
    final steps = [
      for (final s in area.tools)
        if (_stepOffered(access, s, place, const J({}))) s,
    ];
    final children = [
      for (final c in area.children)
        if (c.offered(access, place)) c,
    ];
    return Scaffold(
      appBar: AppBar(
        title: Text(area.title),
        actions: [
          if (canEdit)
            IconButton(
              tooltip: 'Edit',
              icon: const Icon(Ic.pencil, size: 20),
              onPressed: !value.hasValue
                  ? null
                  : () => openPage<bool>(
                      context,
                      CallFormScreen(
                        system: system,
                        verb: 'PUT',
                        path: area.item ?? area.path,
                        place: place,
                        title: area.title,
                        initial: area.editInitial?.call(read(value.value)) ?? read(value.value).raw,
                        plan: area.edit ?? area.create ?? const FormPlan(),
                        whole: area.whole,
                        done: 'Saved',
                        prepare: area.prepare,
                      ),
                    ),
            ),
        ],
      ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: () => refreshGet(ref, system, path, area.query),
        builder: (context, data) => RefreshIndicator(
          onRefresh: () => refreshGet(ref, system, path, area.query),
          child: ListView(
            padding: pagePadding,
            children: [
              if (area.note != null)
                InlineNotice(
                  area.note!,
                  tone: NoticeTone.info,
                  margin: const EdgeInsets.only(bottom: Space.x3),
                ),
              if (steps.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x4),
                  child: StepBar(system: system, steps: steps, place: place, item: read(data), name: ''),
                ),
              if (children.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: Space.x4),
                  child: LinkPanel([
                    for (final c in children)
                      LinkRow(c.icon, c.title, () => openPage<void>(context, c.page(system, place))),
                  ]),
                ),
              ValuesPanel(
                read(data),
                methods: [access.schema?.method('PUT', area.item ?? area.path)],
                hidden: area.hidden,
                shown: area.shown,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A page of entries in groups, only the ones this server and account have.
class MenuScreen extends ConsumerWidget {
  const MenuScreen({super.key, required this.system, required this.title, required this.groups, this.place = const {}});

  final String system;
  final String title;
  final List<(String, List<Entry>)> groups;
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ListView(
      padding: pagePadding,
      children: [EntryGroups(system: system, groups: groups, place: place)],
    ),
  );
}

class EntryGroups extends ConsumerWidget {
  const EntryGroups({super.key, required this.system, required this.groups, this.place = const {}});

  final String system;
  final List<(String, List<Entry>)> groups;
  final Place place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final access = watchAccess(ref, system);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (title, entries) in groups)
          if ([
                for (final e in entries)
                  if (e.offered(access, place)) e,
              ]
              case final shown when shown.isNotEmpty) ...[
            if (title.isNotEmpty) PageHeader(title),
            LinkPanel([
              for (final e in shown)
                LinkRow(e.icon, e.title, () => openPage<void>(context, e.page(system, place)), subtitle: e.subtitle),
            ]),
          ],
      ],
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_exception.dart';
import '../../../core/util/json.dart';
import '../../../ui/icons.dart';
import '../../../ui/theme/theme.dart';
import '../../../ui/theme/tokens.dart';
import '../../../ui/widgets/forms.dart';
import '../../../ui/widgets/list_tools.dart';
import '../../../ui/widgets/status.dart';
import '../../../ui/widgets/surfaces.dart';
import '../../core/system_client.dart';
import '../../proxmox/words.dart';
import '../../state/system_api.dart';
import '../../ui/json_screen.dart';
import '../../ui/pages.dart';
import '../models.dart';
import 'kube.dart';

/// Every namespace the account sees.
List<J> watchNamespaces(WidgetRef ref, String system, Env env) =>
    [...jList(watchGet(ref, system, env.kubeInfo('/namespaces')).value)]
      ..sort((a, b) => a.str('Name').compareTo(b.str('Name')));

Set<String> systemNamespaces(List<J> all) => {
  for (final n in all)
    if (n.boolean('IsSystem')) n.str('Name'),
};

/// Picks the namespace that every list shows.
class NamespaceButton extends ConsumerWidget {
  const NamespaceButton({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scope = ref.watch(kubeScopeProvider((system, env.id)));
    return TextButton.icon(
      onPressed: () => showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        useSafeArea: true,
        builder: (_) => _ScopeSheet(system: system, env: env),
      ),
      icon: const Icon(Ic.folder, size: 16),
      label: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 120),
        child: Text(
          scope.namespace.isEmpty ? 'All' : scope.namespace,
          overflow: TextOverflow.ellipsis,
          semanticsLabel: 'Namespace: ${scope.namespace.isEmpty ? 'all' : scope.namespace}',
        ),
      ),
    );
  }
}

class _ScopeSheet extends ConsumerWidget {
  const _ScopeSheet({required this.system, required this.env});

  final String system;
  final Env env;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final key = (system, env.id);
    final scope = ref.watch(kubeScopeProvider(key));
    final all = watchNamespaces(ref, system, env);
    void pick(KubeScope s, {bool close = true}) {
      ref.read(kubeScopeProvider(key).notifier).set(s);
      if (close) Navigator.of(context).pop();
    }

    return ListView(
      shrinkWrap: true,
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x4, Space.x4, Space.x6),
      children: [
        Text('Show', style: context.text.titleMedium),
        const SizedBox(height: Space.x3),
        SwitchesPanel(
          rows: [
            SwitchRow(
              'What the cluster needs for itself',
              scope.system,
              (on) => pick(KubeScope(namespace: scope.namespace, system: on), close: false),
            ),
          ],
        ),
        const SizedBox(height: Space.x3),
        LinkPanel([
          LinkRow(
            Ic.folders,
            'All namespaces',
            () => pick(KubeScope(system: scope.system)),
            trailing: scope.namespace.isEmpty ? 'Shown' : null,
          ),
          for (final n in all)
            if (scope.system || !n.boolean('IsSystem') || n.str('Name') == scope.namespace)
              LinkRow(
                Ic.folder,
                n.str('Name'),
                () => pick(KubeScope(namespace: n.str('Name'), system: scope.system)),
                trailing: n.str('Name') == scope.namespace ? 'Shown' : null,
              ),
        ]),
      ],
    );
  }
}

/// One kind of thing in the picked namespaces, grouped by them. A long press
/// starts to pick several, to remove them together.
class KubeRows extends ConsumerStatefulWidget {
  const KubeRows({
    super.key,
    required this.system,
    required this.env,
    required this.path,
    required this.what,
    required this.row,
    this.query = const {},
    this.nameKey = 'Name',
    this.namespaceKey = 'Namespace',
    this.isSystem,
    this.rows,
    this.kind,
    this.lost,
    this.remove,
    this.add,
    this.addLabel,
    this.top = const [],
    this.glyph,
    this.locked,
    this.each,
  });

  final String system;
  final Env env;
  final String path;
  final Map<String, Object?> query;

  /// The same list for one namespace. Only administrators may ask for all of
  /// them at once where this is set.
  final (String path, Map<String, Object?> query) Function(String namespace)? each;

  /// For the search field and an empty list: `services`.
  final String what;
  final LinkRow Function(BuildContext context, J j) row;
  final String nameKey;

  /// Empty for what belongs to no namespace.
  final String namespaceKey;

  /// Whether the cluster needs it for itself, beside its namespace.
  final bool Function(J j)? isSystem;
  final List<J> Function(Object? answer)? rows;

  /// To remove several at once.
  final Kind? kind;

  /// What is lost with them.
  final String? lost;
  final Future<void> Function(SystemClient client, J j)? remove;

  /// What can't be removed here.
  final bool Function(J j)? locked;
  final void Function(BuildContext context)? add;
  final String? addLabel;
  final List<Widget> top;

  /// Drawn in front of a row in place of its icon.
  final Widget Function(J j)? glyph;

  @override
  ConsumerState<KubeRows> createState() => _KubeRowsState();
}

class _KubeRowsState extends ConsumerState<KubeRows> {
  String _filter = '';
  final _picked = <String, J>{};

  String _name(J j) => j.str(widget.nameKey);
  String _ns(J j) => widget.namespaceKey.isEmpty ? '' : j.str(widget.namespaceKey);
  String _id(J j) => '${_ns(j)}/${_name(j)}';

  Future<void> _remove() async {
    final all = _picked.values.toList(), one = widget.kind!.one;
    final what = all.length == 1 ? _name(all.first) : '${all.length} ${widget.what}';
    final ok = await kubeAction(
      context,
      system: widget.system,
      env: widget.env,
      id: 'remove:${_picked.keys.join(',')}',
      label: 'Remove $what',
      confirm:
          '${all.length == 1 ? 'The $one' : 'They'} will be deleted in ${widget.env.name}: '
          '${all.map(_name).take(8).join(', ')}${all.length > 8 ? ' and ${all.length - 8} more' : ''}. '
          '${widget.lost ?? ''}',
      confirmLabel: 'Remove',
      destructive: true,
      typeToConfirm: widget.lost == null ? null : (all.length == 1 ? _name(all.first) : '${all.length}'),
      done: '$what removed',
      run: (client) async {
        final failed = <String>[];
        for (final j in all) {
          try {
            widget.remove != null
                ? await widget.remove!(client, j)
                : await client.delete(widget.env.kube(widget.kind!.path(_ns(j), _name(j))));
          } on SystemException catch (e) {
            if (all.length == 1) rethrow;
            failed.add('${_name(j)}: ${e.message}');
          }
        }
        if (failed.isNotEmpty) throw ClientException(failed.join('. '));
        return null;
      },
    );
    if (ok && mounted) setState(_picked.clear);
  }

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env;
    final scope = ref.watch(kubeScopeProvider((system, env.id)));
    final namespaces = watchNamespaces(ref, system, env);
    final own = systemNamespaces(namespaces);
    final split = widget.each != null && !watchAccess(ref, system).may('admin');
    final asks = !split
        ? [(widget.path, widget.query)]
        : [
            for (final n in namespaces)
              if (scope.shows(n.str('Name'), own)) widget.each!(n.str('Name')),
          ];
    final answers = [for (final (path, query) in asks) watchGet(ref, system, path, query)];
    List<J> rowsOf(Object? data) => widget.rows?.call(data) ?? jList(data);
    final value = !split
        ? answers.first.whenData(rowsOf)
        : answers.isEmpty || answers.any((a) => a.hasValue)
        ? AsyncData([
            for (final a in answers)
              if (a.hasValue) ...rowsOf(a.value),
          ])
        : answers.first.whenData(rowsOf);
    Future<void> refresh() => Future.wait([for (final (path, query) in asks) refreshGet(ref, system, path, query)]);
    final picking = _picked.isNotEmpty;
    return Scaffold(
      floatingActionButton: widget.add == null || picking
          ? null
          : CreateButton(label: widget.addLabel ?? 'Add', onPressed: () => widget.add!(context)),
      bottomNavigationBar: !picking
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(Space.x3),
                child: Row(
                  children: [
                    Expanded(child: Text('${_picked.length} picked', style: context.text.bodyMedium)),
                    TextButton(onPressed: () => setState(_picked.clear), child: const Text('Cancel')),
                    const SizedBox(width: Space.x2),
                    FilledButton.icon(
                      onPressed: _remove,
                      icon: const Icon(Ic.trash2, size: 16),
                      label: const Text('Remove'),
                    ),
                  ],
                ),
              ),
            ),
      body: SystemBody(
        system: system,
        value: value,
        onRetry: refresh,
        builder: (context, data) {
          final all = [
            for (final j in data)
              if ((widget.namespaceKey.isEmpty || scope.shows(_ns(j), own)) &&
                  (scope.system || !(widget.isSystem?.call(j) ?? false)))
                j,
          ];
          final q = _filter.toLowerCase();
          final shown = [
            for (final j in all)
              if (q.isEmpty || _id(j).toLowerCase().contains(q)) j,
          ];
          final groups = <String, List<J>>{};
          for (final j in shown) {
            groups.putIfAbsent(_ns(j), () => []).add(j);
          }
          final names = groups.keys.toList()..sort();
          for (final g in groups.values) {
            g.sort((a, b) => _name(a).compareTo(_name(b)));
          }
          return RefreshIndicator(
            onRefresh: refresh,
            child: ListView(
              padding: pagePadding.copyWith(left: 0, right: 0, top: 0),
              children: [
                if (all.length > 8)
                  ListFilterField(hint: 'Find ${widget.what}', onChanged: (t) => setState(() => _filter = t)),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: Space.x4),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: Space.x3),
                      ...widget.top,
                      if (all.isEmpty)
                        NothingHere(
                          'No ${widget.what}',
                          message: scope.namespace.isEmpty ? null : 'None in the namespace ${scope.namespace}',
                        )
                      else if (shown.isEmpty)
                        const NoMatches(),
                      for (final n in names) ...[
                        if (n.isNotEmpty && scope.namespace.isEmpty) PageHeader(n),
                        _Rows(
                          rows: [for (final j in groups[n]!) (_id(j), widget.row(context, j), widget.glyph?.call(j))],
                          picked: _picked.keys.toSet(),
                          onPick: widget.kind == null
                              ? null
                              : (id) {
                                  final j = groups[n]!.firstWhere((j) => _id(j) == id);
                                  if (widget.locked?.call(j) ?? false) return;
                                  setState(() => _picked.containsKey(id) ? _picked.remove(id) : _picked[id] = j);
                                },
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows({required this.rows, required this.picked, required this.onPick});

  final List<(String, LinkRow, Widget?)> rows;
  final Set<String> picked;
  final void Function(String id)? onPick;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, (id, r, glyph)) in rows.indexed) ...[
            if (i > 0) Divider(indent: Space.x4 + (glyph == null ? 34 : 56)),
            ListTile(
              contentPadding: const EdgeInsets.only(left: Space.x4, right: Space.x3),
              leading: picked.contains(id)
                  ? Icon(Ic.circleCheck, size: 18, color: p.textPrimary)
                  : glyph ??
                        Icon(r.icon, size: 18, color: r.tone == null ? p.textSecondary : toneColor(context, r.tone!)),
              minLeadingWidth: 18,
              selected: picked.contains(id),
              title: Text(r.title, style: context.text.bodyMedium),
              subtitle: r.subtitle == null || r.subtitle!.isEmpty
                  ? null
                  : Text(
                      r.subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.text.bodySmall!.copyWith(
                        color: r.tone == null ? null : toneColor(context, r.tone!),
                      ),
                    ),
              trailing: r.trailing == null
                  ? null
                  : ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 130),
                      child: Text(
                        r.trailing!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: monoStyle(context, size: 12, color: p.textSecondary),
                      ),
                    ),
              onTap: picked.isNotEmpty && onPick != null ? () => onPick!(id) : r.onTap,
              onLongPress: onPick == null ? null : () => onPick!(id),
            ),
          ],
        ],
      ),
    );
  }
}

/// `3 pods`, for the end of a line, or nothing.
String? some(int n, String one, [String? several]) => n == 0 ? null : many(n, one, several);

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../proxmox/words.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'models.dart';

enum BulkKind {
  start('Start', 'start', 'startall'),
  shutdown('Shut down', 'shutdown', 'stopall'),
  suspend('Suspend', 'suspend', 'suspendall'),
  migrate('Migrate', 'migrate', 'migrateall');

  const BulkKind(this.label, this.cluster, this.node);
  final String label;

  /// Its last word under `/cluster/bulk-action/guest`, and for one node.
  final String cluster;
  final String node;
}

/// Starts, shuts down, suspends or moves many guests at once, picked one by
/// one or by a search for a name, a tag or a pool.
class BulkScreen extends ConsumerStatefulWidget {
  const BulkScreen({super.key, required this.system, this.kind = BulkKind.start, this.node, this.filter = ''});

  final String system;
  final BulkKind kind;

  /// Only guests of this node.
  final String? node;
  final String filter;

  @override
  ConsumerState<BulkScreen> createState() => _BulkScreenState();
}

class _BulkScreenState extends ConsumerState<BulkScreen> {
  late BulkKind _kind = widget.kind;
  late String _filter = widget.filter;
  final _off = <int>{};
  final _timeout = TextEditingController(text: '180');
  final _workers = TextEditingController();

  /// `qemu`, `lxc` or both.
  String? _type;
  bool _force = true;
  bool _localDisks = true;
  String? _target;
  bool _busy = false;

  @override
  void dispose() {
    _timeout.dispose();
    _workers.dispose();
    super.dispose();
  }

  bool _fits(Guest g) => switch (_kind) {
    BulkKind.start => !g.running && !g.template,
    BulkKind.shutdown => g.running,
    BulkKind.suspend => g.running && g.isVm,
    BulkKind.migrate => g.node != _target,
  };

  Future<void> _run(List<Guest> guests, bool hasClusterCall) async {
    setState(() => _busy = true);
    final ids = [for (final g in guests) g.vmid];
    final values = <String, Object?>{
      if (int.tryParse(_workers.text) case final n? when n > 0) 'max-workers': n,
      if (_kind == BulkKind.shutdown) ...{'force-stop': _force, 'timeout': int.tryParse(_timeout.text) ?? 180},
      if (_kind == BulkKind.migrate) ...{
        'target': _target,
        'with-local-disks': _localDisks,
        if (hasClusterCall) 'online': true,
      },
      if (_kind == BulkKind.start && !hasClusterCall) 'force': true,
    };
    var ok = true;
    final text = switch (_kind) {
      BulkKind.start => '${guests.length} guests are started, in their start order',
      BulkKind.shutdown =>
        _force
            ? '${guests.length} guests are shut down. One that isn’t off after ${_timeout.text} seconds is cut off, and loses '
                  'what it hadn’t saved'
            : '${guests.length} guests are asked to shut down',
      BulkKind.suspend => '${guests.length} VMs stand still until you resume them',
      BulkKind.migrate =>
        '${guests.length} guests move to $_target. Running containers are stopped here and started there',
    };
    if (hasClusterCall) {
      ok = await runCall(
        context,
        system: widget.system,
        verb: 'POST',
        path: '/cluster/bulk-action/guest/${_kind.cluster}',
        label: '${_kind.label} ${guests.length} guests',
        confirm: text,
        destructive: _kind == BulkKind.shutdown && _force,
        // Without this list the server takes every guest there is.
        values: {'vms': ids, ...values},
      );
    } else {
      final byNode = <String, List<int>>{};
      for (final g in guests) {
        byNode.putIfAbsent(g.node, () => []).add(g.vmid);
      }
      for (final (i, e) in byNode.entries.indexed) {
        if (!mounted) return;
        ok = await runCall(
          context,
          system: widget.system,
          verb: 'POST',
          path: '/nodes/${e.key}/${_kind.node}',
          label: '${_kind.label} ${e.value.length} guests on ${e.key}',
          confirm: i == 0 ? text : null,
          destructive: _kind == BulkKind.shutdown && _force,
          values: {'vms': e.value.join(','), ...values},
        );
        if (!ok) break;
      }
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (ok) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final access = watchAccess(ref, widget.system);
    final value = watchGet(ref, widget.system, '/cluster/resources');
    final resources = value.hasValue ? ClusterResources(value.value) : null;
    final words = _filter.split(' ').where((w) => w.isNotEmpty);
    final shown = [
      for (final g in resources?.guests ?? const <Guest>[])
        if (_fits(g) && (widget.node == null || g.node == widget.node))
          if ((_type == null || g.kind == _type) &&
              matchesWords('${g.vmid} ${g.name} ${g.node} ${g.pool} ${g.tags.join(' ')}', words))
            g,
    ];
    final picked = [
      for (final g in shown)
        if (!_off.contains(g.vmid)) g,
    ];
    final hasCluster = access.schema?.has('POST', '/cluster/bulk-action/guest/start') ?? false;
    final nodes = [
      for (final n in resources?.nodes ?? const <NodeRow>[])
        if (n.online && n.name != widget.node) n.name,
    ];
    return Scaffold(
      appBar: AppBar(title: Text(widget.node == null ? 'Bulk actions' : 'Bulk actions on ${widget.node}')),
      body: SystemBody(
        system: widget.system,
        value: value,
        onRetry: () => refreshGet(ref, widget.system, '/cluster/resources'),
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
              child: Row(
                children: [
                  for (final k in BulkKind.values)
                    if (k != BulkKind.migrate || (resources?.nodes.length ?? 0) > 1)
                      Padding(
                        padding: const EdgeInsets.only(right: Space.x2),
                        child: ChoiceChip(
                          label: Text(k.label),
                          selected: _kind == k,
                          onSelected: (_) => setState(() {
                            _kind = k;
                            _off.clear();
                          }),
                        ),
                      ),
                ],
              ),
            ),
            if (_kind == BulkKind.shutdown)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
                child: Row(
                  children: [
                    Expanded(
                      child: FormText(
                        controller: _timeout,
                        label: 'Wait this many seconds',
                        keyboard: TextInputType.number,
                      ),
                    ),
                    const SizedBox(width: Space.x3),
                    const Text('Then cut off'),
                    Switch(value: _force, onChanged: (v) => setState(() => _force = v)),
                  ],
                ),
              ),
            if (_kind == BulkKind.migrate)
              Padding(
                padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
                child: Column(
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: _target,
                      items: [for (final n in nodes) DropdownMenuItem(value: n, child: Text(n))],
                      onChanged: (v) => setState(() => _target = v),
                      decoration: const InputDecoration(labelText: 'To node'),
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Take disks along that only this node has'),
                      value: _localDisks,
                      onChanged: (v) => setState(() => _localDisks = v),
                    ),
                  ],
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, 0),
              child: Row(
                children: [
                  for (final (label, type) in const [('All', null), ('VMs', 'qemu'), ('Containers', 'lxc')])
                    Padding(
                      padding: const EdgeInsets.only(right: Space.x2),
                      child: ChoiceChip(
                        label: Text(label),
                        selected: _type == type,
                        onSelected: (_) => setState(() => _type = type),
                      ),
                    ),
                  Expanded(
                    child: FormText(controller: _workers, label: 'At a time', keyboard: TextInputType.number),
                  ),
                ],
              ),
            ),
            ListFilterField(
              hint: 'Name, tag, pool or node, -word to leave out',
              onChanged: (v) => setState(() => _filter = v.toLowerCase().trim()),
            ),
            Expanded(
              child: shown.isEmpty
                  ? const NoMatches()
                  : ListView.builder(
                      itemCount: shown.length,
                      itemBuilder: (context, i) {
                        final g = shown[i];
                        return CheckboxListTile(
                          value: !_off.contains(g.vmid),
                          onChanged: (v) => setState(() => (v ?? false) ? _off.remove(g.vmid) : _off.add(g.vmid)),
                          title: Text('${g.vmid} ${g.name}'),
                          subtitle: Row(
                            children: [
                              StatusLabel('', text: g.words, tone: g.tone, dense: true),
                              const SizedBox(width: Space.x2),
                              Text(g.node, style: monoStyle(context, size: 11.5, color: context.palette.textMuted)),
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: EditorBar(
        dirty: false,
        busy: _busy,
        status: '${picked.length} of ${shown.length} guests picked',
        primaryLabel: _kind.label,
        onPrimary: picked.isEmpty || (_kind == BulkKind.migrate && _target == null)
            ? null
            : () => _run(picked, hasCluster),
      ),
    );
  }
}

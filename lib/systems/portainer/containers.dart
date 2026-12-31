import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/json.dart';
import '../../state/actions.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/forms.dart';
import '../../ui/widgets/list_tools.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import '../areas/area_screens.dart' show pickChoicesFrom;
import '../core/system_client.dart';
import '../proxmox/words.dart';
import '../state/system_actions.dart';
import '../state/system_api.dart';
import '../ui/pages.dart';
import 'container_form.dart';
import 'container_screen.dart';
import 'docker_screen.dart' show allContainers;
import 'models.dart';

/// What can be done with a container, by the word its call has.
enum BoxStep {
  start('Start', Ic.play),
  stop('Stop', Ic.square),
  restart('Restart', Ic.rotateCw),
  pause('Pause', Ic.pause),
  unpause('Resume', Ic.play),
  kill('Kill', Ic.zap),
  remove('Remove', Ic.trash2);

  const BoxStep(this.label, this.icon);
  final String label;
  final IconData icon;

  bool fits(Box b) => switch (this) {
    start => !b.running && !b.paused,
    stop || restart || kill => b.running || b.paused,
    pause => b.running,
    unpause => b.paused,
    remove => true,
  };

  bool get destructive => this == kill || this == remove;

  String? ask(List<Box> of, {bool? volumes}) {
    final what = of.length == 1 ? '“${of.first.name}”' : '${of.length} containers';
    return switch (this) {
      kill => '$what: the program is ended at once, without a chance to save anything',
      stop => of.length == 1 ? null : '$what are stopped',
      remove =>
        '$what: everything written inside is lost with it. '
            '${switch (volumes) {
              true => 'The volumes without a name and all data in them are removed too. Named volumes and folders of the host are kept',
              false => 'All its volumes are kept, the ones without a name as well',
              null => 'Volumes and folders of the host are kept',
            }}',
      _ => null,
    };
  }
}

/// Runs [step] on [boxes], one after the other.
Future<bool> runBoxStep(BuildContext context, String system, Env env, BoxStep step, List<Box> boxes) async {
  bool? volumes;
  if (step == BoxStep.remove && boxes.any((b) => b.nameless > 0)) {
    final how = await pickChoicesFrom(
      context,
      'It has ${many(boxes.fold(0, (n, b) => n + b.nameless), 'volume')} without a name',
      const {'keep': 'Remove it, keep the data', 'all': 'Remove it with the data in them'},
    );
    if (how == null || !context.mounted) return false;
    volumes = how == 'all';
  }
  final name = boxes.length == 1 ? boxes.first.name : '${boxes.length} containers';
  return runSystemAction(
    context,
    SystemAction(
      system: system,
      id: '${step.name}:${boxes.map((b) => b.id).join(',')}',
      label: '${step.label} $name',
      confirm: step.ask(boxes, volumes: volumes),
      confirmLabel: step.label,
      destructive: step.destructive,
      done: switch (step) {
        BoxStep.start => '$name started',
        BoxStep.stop => '$name stopped',
        BoxStep.restart => '$name restarted',
        BoxStep.pause => '$name paused',
        BoxStep.unpause => '$name resumed',
        BoxStep.kill => '$name ended',
        BoxStep.remove => '$name removed',
      },
      run: (client) async {
        final failed = <String>[];
        for (final b in boxes) {
          try {
            await sendBoxStep(client, env, step, b, volumes: volumes ?? false);
          } on SystemException catch (e) {
            if (boxes.length == 1) rethrow;
            failed.add('${b.name}: ${e.message}');
          }
        }
        if (failed.isNotEmpty) throw ClientException(failed.join('. '));
        return null;
      },
    ),
  );
}

Future<void> sendBoxStep(SystemClient client, Env env, BoxStep step, Box b, {bool volumes = false}) async {
  try {
    if (step == BoxStep.remove) {
      await client.delete(env.docker('/containers/${b.id}'), query: {'v': volumes, 'force': true, ...b.at});
    } else {
      // Docker gives a program ten seconds to stop by itself.
      await client.send(
        'POST',
        env.docker('/containers/${b.id}/${step.name}'),
        query: b.at,
        timeout: const Duration(seconds: 90),
      );
    }
  } on ServerException catch (e) {
    // It is that way already.
    if (e.status != 304) rethrow;
  } on ProtocolException {
    // Docker's 304 reads like a redirect.
    if (step == BoxStep.remove || step == BoxStep.kill) rethrow;
  }
}

/// One container in a list.
class BoxTile extends StatelessWidget {
  const BoxTile({
    super.key,
    required this.system,
    required this.env,
    required this.box,
    this.selected,
    this.onSelect,
    this.showStack = true,
  });

  final String system;
  final Env env;
  final Box box;

  /// Whether it is ticked, or null when nothing is being picked.
  final bool? selected;
  final VoidCallback? onSelect;
  final bool showStack;

  @override
  Widget build(BuildContext context) {
    final p = context.palette, b = box;
    final (words, tone) = b.state;
    return Panel(
      onTap: selected != null ? onSelect : () => openContainer(context, system, env, b),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onLongPress: onSelect,
        child: Row(
          children: [
            if (selected != null)
              Padding(
                padding: const EdgeInsets.only(right: Space.x3),
                child: Icon(
                  selected! ? Ic.squareCheck : Ic.square,
                  size: 20,
                  color: selected! ? p.ink : p.textMuted,
                  semanticLabel: selected! ? 'Picked' : 'Not picked',
                ),
              )
            else
              RowGlyph.container(b.look),
            const SizedBox(width: Space.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    b.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodyMedium!.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    dots([
                      if (showStack) b.stack,
                      b.node,
                      b.image,
                      if (b.ports.isNotEmpty) b.ports.take(3).map((p) => ':${p.$1}').join(' '),
                    ]),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.text.bodySmall!.copyWith(color: p.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: Space.x2),
            StatusLabel('', text: words, tone: tone, dense: true),
          ],
        ),
      ),
    );
  }
}

enum _Show { all, running, stopped, trouble }

/// Every container of an environment, with steps for one or several.
class ContainersView extends ConsumerStatefulWidget {
  const ContainersView({super.key, required this.system, required this.env, required this.info});

  final String system;
  final Env env;
  final J info;

  @override
  ConsumerState<ContainersView> createState() => _ContainersViewState();
}

class _ContainersViewState extends ConsumerState<ContainersView> {
  String _filter = '';
  _Show _show = _Show.all;
  final _picked = <String>{};
  bool _picking = false;

  void _toggle(Box b) {
    if (b.isPortainer) return showMessage(context, 'This is Portainer itself');
    setState(() {
      _picking = true;
      if (!_picked.remove(b.id)) _picked.add(b.id);
      if (_picked.isEmpty) _picking = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final system = widget.system, env = widget.env;
    final path = env.docker('/containers/json');
    final value = watchGet(ref, system, path, allContainers);
    final access = watchAccess(ref, system);
    final running = ref.watch(runningProvider);
    return SystemBody(
      system: system,
      value: value,
      onRetry: () => refreshGet(ref, system, path, allContainers),
      builder: (context, data) {
        final all = jList(data).map(Box.new).toList()
          ..sort((a, b) {
            final sick = (a.state.$2 == Tone.danger ? 0 : 1).compareTo(b.state.$2 == Tone.danger ? 0 : 1);
            return sick != 0 ? sick : a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
        final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
        final shown = [
          for (final b in all)
            if (words.every('${b.name} ${b.image} ${b.stack} ${b.node}'.toLowerCase().contains) &&
                switch (_show) {
                  _Show.all => true,
                  _Show.running => b.running,
                  _Show.stopped => !b.running,
                  _Show.trouble => b.state.$2 == Tone.danger,
                })
              b,
        ];
        final picked = all.where((b) => _picked.contains(b.id)).toList();
        final busy = running.any((k) => picked.any((b) => k.contains(b.id)));
        return Scaffold(
          floatingActionButton: _picking || !access.can('POST', '/endpoints/{env}/docker/containers/create')
              ? null
              : CreateButton(
                  label: 'New container',
                  onPressed: () =>
                      openPage<void>(context, ContainerFormScreen(system: system, env: env, info: widget.info)),
                ),
          bottomNavigationBar: !_picking
              ? null
              : _PickBar(
                  count: picked.length,
                  onClose: () => setState(() {
                    _picking = false;
                    _picked.clear();
                  }),
                  steps: [
                    for (final s in BoxStep.values)
                      if (picked.any(s.fits))
                        (
                          s.label,
                          s.icon,
                          busy
                              ? null
                              : () async {
                                  final ok = await runBoxStep(context, system, env, s, picked.where(s.fits).toList());
                                  if (ok && mounted) {
                                    setState(() {
                                      _picking = false;
                                      _picked.clear();
                                    });
                                  }
                                },
                        ),
                  ],
                ),
          body: RefreshIndicator(
            onRefresh: () => refreshGet(ref, system, path, allContainers),
            child: ListView(
              padding: pagePadding,
              children: [
                ListFilterField(hint: 'Name, image or stack', onChanged: (v) => setState(() => _filter = v)),
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final s in _Show.values) ...[
                        FilterChip(
                          showCheckmark: false,
                          label: Text(switch (s) {
                            _Show.all => 'All ${all.length}',
                            _Show.running => 'Running ${all.where((b) => b.running).length}',
                            _Show.stopped => 'Stopped ${all.where((b) => !b.running).length}',
                            _Show.trouble => 'In trouble ${all.where((b) => b.state.$2 == Tone.danger).length}',
                          }),
                          selected: _show == s,
                          onSelected: (_) => setState(() => _show = s),
                        ),
                        const SizedBox(width: Space.x2),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: Space.x2),
                if (all.isEmpty)
                  const EmptyState(icon: Ic.container, title: 'No containers', message: 'Nothing runs here yet'),
                if (all.isNotEmpty && shown.isEmpty) const NoMatches(),
                for (final b in shown)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Space.x2),
                    child: BoxTile(
                      system: system,
                      env: env,
                      box: b,
                      selected: _picking ? _picked.contains(b.id) : null,
                      onSelect: () => _toggle(b),
                    ),
                  ),
                if (all.length > 1 && !_picking)
                  Text('Hold one down to pick several', textAlign: TextAlign.center, style: context.text.bodySmall),
                if (access.can('POST', '/endpoints/{env}/docker/containers/prune') && all.any((b) => !b.running))
                  Padding(
                    padding: const EdgeInsets.only(top: Space.x3),
                    child: Center(
                      child: TextButton.icon(
                        icon: const Icon(Ic.trash2, size: 16),
                        label: const Text('Remove every stopped container'),
                        onPressed: () {
                          final off = all.where((b) => !b.running && !b.paused).toList();
                          runCall(
                            context,
                            system: system,
                            verb: 'POST',
                            path: env.docker('/containers/prune'),
                            label: 'Remove stopped containers',
                            confirm:
                                'These ${off.length} are removed with everything written inside them: '
                                '${off.take(12).map((b) => b.name).join(', ')}${off.length > 12 ? ' and more' : ''}',
                            confirmLabel: 'Remove',
                            destructive: true,
                            typeToConfirm: env.name,
                            done: 'Stopped containers removed',
                          );
                        },
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _PickBar extends StatelessWidget {
  const _PickBar({required this.count, required this.onClose, required this.steps});

  final int count;
  final VoidCallback onClose;
  final List<(String, IconData, VoidCallback?)> steps;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.background,
        border: Border(top: BorderSide(color: p.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Row(
          children: [
            IconButton(tooltip: 'Stop picking', onPressed: onClose, icon: const Icon(Ic.x, size: 20)),
            Text('$count', style: monoStyle(context)),
            const SizedBox(width: Space.x3),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (label, icon, onTap) in steps)
                      TextButton.icon(onPressed: onTap, icon: Icon(icon, size: 16), label: Text(label)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

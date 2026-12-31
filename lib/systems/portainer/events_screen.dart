import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/util/format.dart';
import '../../core/util/json.dart';
import '../../ui/icons.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/list_tools.dart';
import '../proxmox/words.dart';
import '../state/systems.dart';
import '../ui/json_screen.dart';
import '../ui/pages.dart';
import 'models.dart';

/// What the engine did in the last hours. Docker keeps only the newest
/// thousand events.
class EventsScreen extends ConsumerStatefulWidget {
  const EventsScreen({super.key, required this.system, required this.env});

  final String system;
  final Env env;

  @override
  ConsumerState<EventsScreen> createState() => _EventsScreenState();
}

class _EventsScreenState extends ConsumerState<EventsScreen> {
  static const _spans = {1: 'Hour', 24: 'Day', 168: 'Week'};
  int _hours = 24;
  bool _quiet = true;
  String _filter = '';
  List<J>? _events;
  Object? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    final hours = _hours, now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    try {
      final client = await ref.read(systemClientProvider(widget.system).future);
      final bytes = await client.getBytes(
        widget.env.docker('/events'),
        // Without an end it would wait for more forever.
        query: {'since': now - hours * 3600, 'until': now},
      );
      final all = <J>[];
      for (final line in utf8.decode(bytes, allowMalformed: true).split('\n')) {
        if (line.trim().isEmpty) continue;
        try {
          all.add(J.of(jsonDecode(line)));
        } on FormatException {
          continue;
        }
      }
      if (!mounted || hours != _hours) return;
      setState(() {
        _events = all.reversed.toList();
        _error = null;
      });
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  static String _words(J e) {
    final what = e.str('Action').split(':').first, a = e.obj('Actor').strMap('Attributes');
    final name = a['name'] ?? shortId(e.obj('Actor').str('ID'));
    final doing = switch (what) {
      'die' => 'ended${a['exitCode'] == null ? '' : ' with ${a['exitCode']}'}',
      'oom' => 'ran out of memory',
      'destroy' || 'delete' || 'remove' => 'removed',
      'create' => 'made',
      'start' => 'started',
      'stop' => 'stopped',
      'kill' => 'was sent signal ${a['signal'] ?? ''}'.trim(),
      'connect' => 'joined by ${shortId(a['container'] ?? '')}',
      'disconnect' => 'left by ${shortId(a['container'] ?? '')}',
      'pull' => 'pulled',
      'untag' => 'lost its name',
      'tag' => 'got a name',
      'health_status' => 'is ${e.str('Action').split(':').last.trim()}',
      'exec_create' || 'exec_start' => 'ran ${e.str('Action').split(':').skip(1).join(':').trim()}',
      'exec_die' => 'finished a command',
      final s => s.replaceAll('_', ' '),
    };
    return '$name $doing';
  }

  /// Health checks and what they run come every few seconds.
  static bool _noise(J e) => e.str('Action').startsWith('exec_') || e.str('Action').startsWith('top');

  @override
  Widget build(BuildContext context) {
    final words = _filter.toLowerCase().split(' ').where((w) => w.isNotEmpty);
    final shown = [
      for (final e in _events ?? const <J>[])
        if (!(_quiet && _noise(e)) && words.every('${_words(e)} ${e.str('Type')}'.toLowerCase().contains)) e,
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Events'),
        actions: [IconButton(tooltip: 'Reload', onPressed: _load, icon: const Icon(Ic.rotateCw, size: 20))],
      ),
      body: _error != null && _events == null
          ? SystemError(system: widget.system, error: _error!, onRetry: _load)
          : _events == null
          ? const Center(child: CircularProgressIndicator(strokeWidth: 1.5))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: pagePadding,
                children: [
                  ListFilterField(hint: 'Find an event', onChanged: (v) => setState(() => _filter = v)),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final e in _spans.entries)
                          Padding(
                            padding: const EdgeInsets.only(right: Space.x2),
                            child: ChoiceChip(
                              label: Text(e.value),
                              selected: _hours == e.key,
                              onSelected: (_) {
                                setState(() => _hours = e.key);
                                unawaited(_load());
                              },
                            ),
                          ),
                        FilterChip(
                          label: const Text('With commands'),
                          showCheckmark: false,
                          selected: !_quiet,
                          onSelected: (v) => setState(() => _quiet = !v),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: Space.x2),
                  if (shown.isEmpty) const NothingHere('Nothing happened'),
                  if (shown.isNotEmpty)
                    LinkPanel([
                      for (final e in shown.take(400))
                        LinkRow(
                          switch (e.str('Type')) {
                            'image' => Ic.disc3,
                            'network' => Ic.network,
                            'volume' => Ic.hardDrive,
                            'container' => Ic.container,
                            _ => Ic.activity,
                          },
                          _words(e),
                          null,
                          subtitle: dots([Fmt.dateTime(e.integer('time') * 1000), e.str('Type')]),
                        ),
                    ]),
                ],
              ),
            ),
    );
  }
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/api/api_exception.dart';
import '../../core/models/resources.dart';
import '../../core/util/json.dart';
import '../../state/data.dart';
import '../../state/session.dart';
import '../../state/settings.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import 'past.dart';
import 'update_row.dart';

enum _Result { all, failed, running }

const _targetTypes = ['Server', 'Stack', 'Deployment', 'Build', 'Repo', 'Procedure', 'Action', 'ResourceSync'];

/// Everything that ran on Komodo, newest first, grouped by day. Pages load
/// as the list scrolls; live Updates join at the top.
class UpdatesScreen extends ConsumerStatefulWidget {
  const UpdatesScreen({super.key});

  @override
  ConsumerState<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends ConsumerState<UpdatesScreen> {
  _Result _result = _Result.all;
  String? _type;

  List<UpdateItem> _items = const [];

  /// What worked lately, which the list of failures doesn't hold.
  List<UpdateItem> _worked = const [];
  int? _nextPage;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  Object? _moreError;

  /// Bumped on every reload, so answers for an older filter are dropped.
  int _generation = 0;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    ref.listenManual(updateEventsProvider, (_, next) {
      final event = next.value;
      if (event != null) _mergeLive(event);
    });
    ref.listenManual(settingsProvider.select((s) => s.refreshSeconds), (_, seconds) {
      _timer?.cancel();
      if (seconds > 0) _timer = Timer.periodic(Duration(seconds: seconds), (_) => _refreshTop());
    }, fireImmediately: true);
    unawaited(Future.microtask(_reload));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Map<String, dynamic> _params(int page) {
    final query = <String, dynamic>{
      if (_type != null) 'target.type': _type,
      if (_result == _Result.failed) ...{'success': false, 'status': 'Complete'},
      if (_result == _Result.running) 'status': {r'$ne': 'Complete'},
    };
    return {if (query.isNotEmpty) 'query': query, 'page': page};
  }

  bool _matches(UpdateItem u) {
    if (_type != null && u.targetType != _type) return false;
    return switch (_result) {
      _Result.all => true,
      _Result.failed => !u.inProgress && !u.success,
      _Result.running => u.inProgress,
    };
  }

  Future<J> _fetch(int page) async => J.of(await ref.read(clientProvider).read('ListUpdates', _params(page)));

  List<UpdateItem> _parse(J res) =>
      [for (final u in res.objs('updates')) UpdateItem(u)].where((u) => u.id.isNotEmpty).toList();

  Future<void> _reload() async {
    final gen = ++_generation;
    setState(() {
      _loading = _items.isEmpty;
      _moreError = null;
    });
    try {
      final res = await _fetch(0);
      if (!mounted || gen != _generation) return;
      setState(() {
        _items = _parse(res);
        _nextPage = res.intOrNull('next_page');
        _error = null;
        _loading = false;
        _loadingMore = false;
      });
      if (_result == _Result.failed && _items.any(canRepeat)) unawaited(_loadWorked(gen));
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    }
  }

  Future<void> _loadWorked(int gen) async {
    try {
      final res = J.of(
        await ref.read(clientProvider).read('ListUpdates', {
          'query': {if (_type != null) 'target.type': _type, 'success': true, 'status': 'Complete'},
          'page': 0,
        }),
      );
      if (mounted && gen == _generation) setState(() => _worked = _parse(res));
    } on KomodoException {
      // Without it the failures just stay red.
    }
  }

  Future<void> _loadMore() async {
    final page = _nextPage;
    if (_loadingMore || page == null || _loading) return;
    final gen = _generation;
    setState(() {
      _loadingMore = true;
      _moreError = null;
    });
    try {
      final res = await _fetch(page);
      if (!mounted || gen != _generation) return;
      final seen = {for (final u in _items) u.id};
      setState(() {
        _items = [..._items, ..._parse(res).where((u) => !seen.contains(u.id))];
        _nextPage = res.intOrNull('next_page');
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _moreError = e;
        _loadingMore = false;
      });
    }
  }

  /// Reads the first page again and folds it into the list without losing
  /// the pages already loaded: new entries go on top, changed ones are
  /// replaced in place.
  Future<void> _refreshTop() async {
    if (_loading || !mounted || !ref.read(foregroundProvider)) return;
    final gen = _generation;
    try {
      final fresh = _parse(await _fetch(0));
      if (!mounted || gen != _generation) return;
      final known = {for (final u in _items) u.id};
      final byId = {for (final u in fresh) u.id: u};
      setState(() {
        _items = [...fresh.where((u) => !known.contains(u.id)), for (final u in _items) byId[u.id] ?? u];
        _error = null;
      });
    } catch (e) {
      if (mounted && gen == _generation) setState(() => _error = e);
    }
  }

  void _mergeLive(UpdateItem event) {
    // Some Core versions wrap the item in {update: ...}.
    final u = event.json.has('update') ? UpdateItem(event.json.obj('update')) : event;
    if (u.id.isEmpty || !mounted) return;
    final i = _items.indexWhere((x) => x.id == u.id);
    final keep = _matches(u);
    setState(() {
      if (i >= 0) {
        final next = [..._items];
        if (keep) {
          next[i] = u;
        } else {
          next.removeAt(i);
        }
        _items = next;
      } else if (keep) {
        _items = [u, ..._items];
      }
    });
  }

  void _setFilter({_Result? result, String? type, bool clearType = false}) {
    setState(() {
      if (result != null) _result = result;
      if (type != null) _type = type;
      if (clearType) _type = null;
      _items = const [];
      _nextPage = null;
      _error = null;
    });
    unawaited(_reload());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Updates')),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _filters(context),
          Expanded(
            child: RefreshIndicator(onRefresh: _reload, child: _body(context)),
          ),
        ],
      ),
    );
  }

  Widget _filters(BuildContext context) {
    final p = context.palette;
    final typeLabel = _type == null ? 'All types' : (ResourceKind.ofType(_type!)?.singular ?? _type!);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Space.x4),
      child: Row(
        children: [
          for (final (r, label) in [
            (_Result.all, 'All'),
            (_Result.failed, 'Failed'),
            (_Result.running, 'Running'),
          ]) ...[
            ChoiceChip(
              label: Text(label),
              selected: _result == r,
              showCheckmark: false,
              labelStyle: context.text.labelMedium!.copyWith(color: _result == r ? p.onInk : p.textPrimary),
              onSelected: (_) {
                if (_result != r) _setFilter(result: r);
              },
            ),
            const SizedBox(width: Space.x2),
          ],
          PopupMenuButton<String>(
            tooltip: 'Resource type',
            initialValue: _type ?? '',
            onSelected: (v) => v.isEmpty ? _setFilter(clearType: true) : _setFilter(type: v),
            itemBuilder: (context) => [
              const PopupMenuItem(value: '', child: Text('All types')),
              for (final t in _targetTypes) PopupMenuItem(value: t, child: Text(ResourceKind.ofType(t)?.singular ?? t)),
            ],
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: Space.x3, vertical: Space.x2 - 1),
                  decoration: BoxDecoration(
                    color: _type == null ? p.surface : p.ink,
                    border: Border.all(color: p.hairlineStrong),
                    borderRadius: Radii.controlAll,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        typeLabel,
                        style: context.text.labelMedium!.copyWith(color: _type == null ? p.textPrimary : p.onInk),
                      ),
                      const SizedBox(width: Space.x1),
                      Icon(Ic.chevronDown, size: 14, color: _type == null ? p.textSecondary : p.onInk),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(BuildContext context) {
    if (_loading && _items.isEmpty) return const SkeletonList(rows: 8);
    if (_error != null && _items.isEmpty) {
      return LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: c.maxHeight,
            child: ErrorView(_error!, onRetry: _reload),
          ),
        ),
      );
    }
    if (_items.isEmpty) {
      final filtered = _result != _Result.all || _type != null;
      return LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: SizedBox(
            height: c.maxHeight,
            child: EmptyState(
              icon: Ic.history,
              title: filtered ? 'Nothing matches these filters' : 'Nothing has run yet',
              message: filtered
                  ? 'Try another type or result'
                  : 'Deploys, builds and every other step Komodo runs show up here',
            ),
          ),
        ),
      );
    }

    final groups = _groupByDay(_items);
    return NotificationListener<ScrollNotification>(
      onNotification: (n) {
        if (n.metrics.extentAfter < 600) unawaited(_loadMore());
        return false;
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          if (_error != null)
            SliverToBoxAdapter(
              child: InlineNotice("Couldn't refresh: ${describeError(_error!).$1}. Showing the last data"),
            ),
          for (final (day, items) in groups) ...[
            SliverToBoxAdapter(child: SectionHeader(day)),
            SliverPadding(
              padding: const EdgeInsets.symmetric(horizontal: Space.x4),
              sliver: SliverToBoxAdapter(
                child: Panel(
                  padding: EdgeInsets.zero,
                  child: Column(
                    children: [
                      for (final (i, u) in items.indexed) ...[
                        if (i > 0) const Divider(indent: Space.x4),
                        UpdateRow(key: ValueKey(u.id), update: u, among: _items.followedBy(_worked)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
          SliverToBoxAdapter(child: _footer(context)),
        ],
      ),
    );
  }

  Widget _footer(BuildContext context) {
    final p = context.palette;
    final Widget child;
    if (_loadingMore) {
      child = const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 1.5));
    } else if (_moreError != null) {
      child = Column(
        children: [
          Text("Couldn't load older updates: ${describeError(_moreError!).$1}", style: context.text.bodySmall),
          const SizedBox(height: Space.x2),
          OutlinedButton.icon(
            onPressed: _loadMore,
            icon: const Icon(Ic.rotateCw, size: 16),
            label: const Text('Try again'),
          ),
        ],
      );
    } else if (_nextPage != null) {
      child = TextButton(onPressed: _loadMore, child: const Text('Load older updates'));
    } else {
      child = Text('That’s everything', style: context.text.bodySmall!.copyWith(color: p.textMuted));
    }
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x5, Space.x4, Space.x10),
      child: Center(child: child),
    );
  }
}

/// Splits updates, newest first, into days: "Today", "Yesterday", then dates.
List<(String, List<UpdateItem>)> _groupByDay(List<UpdateItem> items) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final sorted = [...items]..sort((a, b) => b.startTs.compareTo(a.startTs));
  final out = <(String, List<UpdateItem>)>[];
  String? current;
  for (final u in sorted) {
    final t = DateTime.fromMillisecondsSinceEpoch(u.startTs);
    final day = DateTime(t.year, t.month, t.day);
    final diff = today.difference(day).inDays;
    final label = switch (diff) {
      0 => 'Today',
      1 => 'Yesterday',
      _ => t.year == now.year ? DateFormat.MMMEd().format(t) : DateFormat.yMMMEd().format(t),
    };
    if (label != current) {
      out.add((label, <UpdateItem>[]));
      current = label;
    }
    out.last.$2.add(u);
  }
  return out;
}

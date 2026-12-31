import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/files/device_files.dart';
import '../../core/files/text_file.dart';
import '../../state/actions.dart';
import '../../state/data.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import 'log_source.dart';

export 'log_source.dart';

/// One line of output, from stdout or stderr.
class _Line {
  const _Line(this.text, {this.error = false});
  final String text;
  final bool error;
}

final _ansi = RegExp(r'\x1B\[[0-9;?]*[ -/]*[@-~]');
final _control = RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F\x7F]');

/// Turns a log into lines: stdout first, then stderr, without
/// colour codes or other terminal control characters.
List<_Line> _parse(LogText log) {
  final out = <_Line>[];
  void add(String text, {required bool error}) {
    if (text.isEmpty) return;
    final parts = text.replaceAll(_ansi, '').split('\n');
    if (parts.isNotEmpty && parts.last.trim().isEmpty) parts.removeLast();
    for (var line in parts) {
      // A carriage return redraws the line in a terminal; keep what was
      // drawn last.
      if (line.contains('\r')) {
        line = line.split('\r').lastWhere((s) => s.isNotEmpty, orElse: () => '');
      }
      out.add(_Line(line.replaceAll('\t', '    ').replaceAll(_control, ''), error: error));
    }
  }

  for (final (text, error) in log) {
    add(text, error: error);
  }
  return out;
}

List<String> _terms(String query) => query.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();

/// The output of a container, a deployment or a stack's services, with
/// tail length, timestamps, wrapping, follow and search.
class LogScreen extends ConsumerStatefulWidget {
  const LogScreen({super.key, required this.source});

  final LogSource source;

  @override
  ConsumerState<LogScreen> createState() => _LogScreenState();
}

class _LogScreenState extends ConsumerState<LogScreen> {
  static const _tails = [100, 500, 1000, 5000];
  static final _spans = <Duration?, String>{
    null: 'Any time',
    const Duration(minutes: 10): 'Last 10 minutes',
    const Duration(hours: 1): 'Last hour',
    const Duration(hours: 4): 'Last 4 hours',
    const Duration(days: 1): 'Last day',
    const Duration(days: 7): 'Last week',
  };
  static const _followEvery = Duration(seconds: 3);

  final _searchController = TextEditingController();
  final _scroll = ScrollController();

  int _tail = 500;
  bool _timestamps = false;
  bool _wrap = true;
  bool _follow = false;
  Duration? _since;

  /// The search that is applied, which may differ from what is typed.
  String _search = '';

  bool _loading = true;
  Object? _error;
  List<_Line> _lines = const [];
  int _longest = 0;

  Timer? _timer;
  int _generation = 0;
  bool _inFlight = false;
  bool _awayFromEnd = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _load();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    // The list is reversed, so offset 0 is the newest line.
    final away = _scroll.hasClients && _scroll.offset > 160;
    if (away != _awayFromEnd) setState(() => _awayFromEnd = away);
  }

  Future<void> _load({bool quiet = false}) async {
    if (quiet && _inFlight) return;
    final gen = ++_generation;
    _inFlight = true;
    if (!quiet) setState(() => _loading = true);
    final terms = _terms(_search), whole = widget.source.searches;
    try {
      final text = await widget.source.read(
        ref,
        _tail,
        timestamps: _timestamps,
        terms: whole ? terms : const [],
        since: _since,
      );
      if (!mounted || gen != _generation) return;
      final small = whole ? const <String>[] : [for (final t in terms) t.toLowerCase()];
      final lines = [
        for (final l in _parse(text))
          if (small.every(l.text.toLowerCase().contains)) l,
      ];
      setState(() {
        _lines = lines;
        _longest = lines.fold(0, (m, l) => math.max(m, l.text.length));
        _error = null;
        _loading = false;
      });
      if (!quiet) _jumpToEnd();
    } catch (e) {
      if (!mounted || gen != _generation) return;
      setState(() {
        _error = e;
        _loading = false;
      });
    } finally {
      if (gen == _generation) _inFlight = false;
    }
  }

  void _jumpToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(0);
    });
  }

  void _setFollow(bool on) {
    setState(() => _follow = on);
    _timer?.cancel();
    _timer = null;
    if (!on) return;
    _jumpToEnd();
    unawaited(_load(quiet: true));
    _timer = Timer.periodic(_followEvery, (_) {
      if (!mounted || !ref.read(foregroundProvider)) return;
      _load(quiet: true);
    });
  }

  void _applySearch(String value) {
    final next = value.trim();
    if (next == _search) return;
    setState(() => _search = next);
    _load();
  }

  Future<void> _save() async {
    try {
      final name = await DeviceFiles.save(
        '${widget.source.title.replaceAll(RegExp('[^A-Za-z0-9._-]+'), '-')}.log',
        Stream.value(utf8.encode('${_lines.map((l) => l.text).join('\n')}\n')),
      );
      if (name != null) showAppMessage('Saved $name');
    } on TextFileException catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  void _clearSearch() {
    _searchController.clear();
    _applySearch('');
  }

  @override
  Widget build(BuildContext context) {
    final canSearch = widget.source.searches;
    final terms = _terms(_search);
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.source.title, maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: [
          IconButton(
            tooltip: _wrap ? 'Don’t wrap lines' : 'Wrap lines',
            isSelected: _wrap,
            onPressed: () => setState(() => _wrap = !_wrap),
            icon: const Icon(Ic.wrapText, size: 20),
          ),
          IconButton(
            tooltip: 'Copy all',
            onPressed: _lines.isEmpty
                ? null
                : () => copyToClipboard(context, _lines.map((l) => l.text).join('\n'), what: 'Log'),
            icon: const Icon(Ic.copy, size: 20),
          ),
          IconButton(
            tooltip: 'Save as a file',
            onPressed: _lines.isEmpty ? null : _save,
            icon: const Icon(Ic.download, size: 20),
          ),
          IconButton(tooltip: 'Reload', onPressed: _loading ? null : _load, icon: const Icon(Ic.rotateCw, size: 20)),
        ],
      ),
      floatingActionButton: _awayFromEnd && _lines.isNotEmpty
          ? FloatingActionButton.small(
              tooltip: 'Jump to the newest line',
              elevation: 0,
              highlightElevation: 0,
              onPressed: () => _scroll.animateTo(
                0,
                duration: MediaQuery.of(context).disableAnimations ? const Duration(milliseconds: 1) : Motion.base,
                curve: Motion.ease,
              ),
              child: const Icon(Ic.arrowDownToLine, size: 18),
            )
          : null,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _searchField(context, whole: canSearch),
          _controls(context, matching: terms.isNotEmpty, searching: canSearch && terms.isNotEmpty),
          SizedBox(
            height: 2,
            child: _loading && _lines.isNotEmpty
                ? const LinearProgressIndicator(minHeight: 2)
                : const SizedBox.shrink(),
          ),
          if (_error != null && _lines.isNotEmpty)
            InlineNotice('Couldn’t refresh: ${describeError(_error!).$1}. Showing the last output'),
          Expanded(child: _body(context, terms)),
        ],
      ),
    );
  }

  Widget _searchField(BuildContext context, {required bool whole}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
      child: ValueListenableBuilder<TextEditingValue>(
        valueListenable: _searchController,
        builder: (context, v, _) => TextField(
          controller: _searchController,
          autocorrect: false,
          enableSuggestions: false,
          textInputAction: TextInputAction.search,
          onSubmitted: _applySearch,
          style: mono(context),
          decoration: InputDecoration(
            hintText: whole ? 'Search the whole log' : 'Search these lines',
            prefixIcon: const Icon(Ic.search, size: 18),
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(vertical: Space.x3),
            suffixIcon: v.text.isEmpty && _search.isEmpty
                ? null
                : IconButton(tooltip: 'Clear search', onPressed: _clearSearch, icon: const Icon(Ic.x, size: 18)),
          ),
        ),
      ),
    );
  }

  Widget _controls(BuildContext context, {required bool matching, required bool searching}) {
    final p = context.palette;
    final summary = matching
        ? '${_lines.length} matching ${_lines.length == 1 ? 'line' : 'lines'}'
        : '${_lines.length} ${_lines.length == 1 ? 'line' : 'lines'}';
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.symmetric(horizontal: Space.x4, vertical: Space.x1),
      child: Row(
        children: [
          MenuAnchor(
            builder: (context, controller, _) => ActionChip(
              avatar: const Icon(Ic.listFilter, size: 16),
              label: Text('Last $_tail lines'),
              onPressed: searching ? null : () => controller.isOpen ? controller.close() : controller.open(),
            ),
            menuChildren: [
              for (final t in _tails)
                MenuItemButton(
                  leadingIcon: t == _tail ? const Icon(Ic.check, size: 16) : const SizedBox(width: 16),
                  onPressed: () {
                    if (t == _tail) return;
                    setState(() => _tail = t);
                    _load();
                  },
                  child: Text('Last $t lines'),
                ),
            ],
          ),
          if (widget.source.dates) ...[
            const SizedBox(width: Space.x2),
            MenuAnchor(
              builder: (context, controller, _) => ActionChip(
                avatar: const Icon(Ic.clock, size: 16),
                label: Text(_spans[_since]!),
                onPressed: () => controller.isOpen ? controller.close() : controller.open(),
              ),
              menuChildren: [
                for (final e in _spans.entries)
                  MenuItemButton(
                    leadingIcon: e.key == _since ? const Icon(Ic.check, size: 16) : const SizedBox(width: 16),
                    onPressed: () {
                      if (e.key == _since) return;
                      setState(() => _since = e.key);
                      _load();
                    },
                    child: Text(e.value),
                  ),
              ],
            ),
          ],
          const SizedBox(width: Space.x2),
          FilterChip(
            label: const Text('Timestamps'),
            selected: _timestamps,
            showCheckmark: false,
            onSelected: searching
                ? null
                : (v) {
                    setState(() => _timestamps = v);
                    _load();
                  },
          ),
          const SizedBox(width: Space.x2),
          FilterChip(
            avatar: _follow ? const Icon(Ic.radio, size: 16) : null,
            label: const Text('Follow'),
            selected: _follow,
            showCheckmark: false,
            tooltip: 'Fetches new output every 3 seconds',
            onSelected: _setFollow,
          ),
          const SizedBox(width: Space.x3),
          Text(summary, style: monoStyle(context, size: 11.5, color: p.textMuted)),
        ],
      ),
    );
  }

  Widget _body(BuildContext context, List<String> terms) {
    if (_lines.isEmpty) {
      if (_loading) return const Center(child: CircularProgressIndicator(strokeWidth: 1.5));
      if (_error != null) return ErrorView(_error!, onRetry: _load);
      return terms.isEmpty
          ? const EmptyState(icon: Ic.scrollText, title: 'No output', message: 'Nothing was written to the log yet')
          : const EmptyState(icon: Ic.searchX, title: 'No lines match', message: 'Try fewer or other words');
    }

    final p = context.palette;
    final base = mono(context, size: 12);
    final errorStyle = base.copyWith(color: p.tones.danger);
    final mark = p.tones.warning.withValues(alpha: p.isDark ? 0.30 : 0.22);
    final lower = [for (final t in terms) t.toLowerCase()];
    final count = _lines.length;

    Widget line(BuildContext context, int i) {
      final l = _lines[count - 1 - i];
      final style = l.error ? errorStyle : base;
      final text = l.text.isEmpty ? ' ' : l.text;
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: lower.isEmpty
            ? Text(text, style: style, softWrap: _wrap)
            : Text.rich(_highlight(text, lower, style, mark), softWrap: _wrap),
      );
    }

    const pad = EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x12);
    final list = SelectionArea(
      child: ListView.builder(controller: _scroll, reverse: true, padding: pad, itemCount: count, itemBuilder: line),
    );
    if (_wrap) return list;

    return LayoutBuilder(
      builder: (context, constraints) {
        final charWidth = _charWidth(context, base);
        final width = math.max(constraints.maxWidth, math.min(_longest, 4000) * charWidth + pad.horizontal + Space.x2);
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(width: width, child: list),
        );
      },
    );
  }

  double? _cachedCharWidth;

  double _charWidth(BuildContext context, TextStyle style) {
    if (_cachedCharWidth != null) return _cachedCharWidth!;
    final tp = TextPainter(
      text: TextSpan(text: 'M' * 20, style: style),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
    )..layout();
    final w = tp.width / 20;
    tp.dispose();
    return _cachedCharWidth = w;
  }

  /// Marks every place a search word appears in [text].
  TextSpan _highlight(String text, List<String> terms, TextStyle style, Color mark) {
    final lower = text.toLowerCase();
    final hits = <(int, int)>[];
    for (final t in terms) {
      var from = 0;
      while (true) {
        final at = lower.indexOf(t, from);
        if (at < 0) break;
        hits.add((at, at + t.length));
        from = at + t.length;
      }
    }
    if (hits.isEmpty) return TextSpan(text: text, style: style);
    hits.sort((a, b) => a.$1.compareTo(b.$1));
    final spans = <TextSpan>[];
    var pos = 0;
    for (final (start, end) in hits) {
      if (end <= pos) continue;
      final s = math.max(start, pos);
      if (s > pos) spans.add(TextSpan(text: text.substring(pos, s)));
      spans.add(
        TextSpan(
          text: text.substring(s, end),
          style: TextStyle(backgroundColor: mark),
        ),
      );
      pos = end;
    }
    if (pos < text.length) spans.add(TextSpan(text: text.substring(pos)));
    return TextSpan(style: style, children: spans);
  }
}

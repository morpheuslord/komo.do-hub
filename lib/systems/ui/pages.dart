import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/api/api_exception.dart';
import '../../router.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';
import 'whereabouts.dart';

/// The app's own navigator, for messages that outlive their screen. Set by
/// the router.
NavigatorState? Function()? appNavigator;

Future<T?> openPage<T>(BuildContext context, Widget page) =>
    Navigator.of(context, rootNavigator: true).push<T>(MaterialPageRoute(builder: Whereabouts.carry(context, page)));

/// Opens [page] above whatever is on screen now.
void openAnywhere(Widget page) => unawaited(appNavigator?.call()?.push<void>(MaterialPageRoute(builder: (_) => page)));

/// Loading, error and data of something read from a connection, like
/// `AsyncBody` does for Komodo. A sign-in or certificate problem leads to
/// the connection's own settings.
class SystemBody<T> extends ConsumerWidget {
  const SystemBody({
    super.key,
    required this.system,
    required this.value,
    required this.builder,
    this.onRetry,
    this.loading,
  });

  final String system;
  final AsyncValue<T> value;
  final Widget Function(BuildContext context, T data) builder;
  final VoidCallback? onRetry;
  final Widget? loading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (value.hasValue) {
      final child = builder(context, value.value as T);
      if (!value.hasError) return child;
      final (title, _) = describeError(value.error!);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InlineNotice('Couldn’t refresh: $title. Showing the last data'),
          Expanded(child: child),
        ],
      );
    }
    if (value.hasError) return SystemError(system: system, error: value.error!, onRetry: onRetry);
    return loading ?? const SkeletonList();
  }
}

/// A full area error of a connection, with the way to fix it.
class SystemError extends StatelessWidget {
  const SystemError({super.key, required this.system, required this.error, this.onRetry});

  final String system;
  final Object error;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final e = error;
    final label = switch (e) {
      AuthException(isPermission: false) => 'Sign in again',
      UntrustedCertificateException() || PinMismatchException() => 'Review certificate',
      _ => null,
    };
    return ErrorView(
      e,
      onRetry: onRetry,
      extra: label == null
          ? null
          : FilledButton(onPressed: () => context.push(Routes.editSystem(system)), child: Text(label)),
    );
  }
}

/// One row that leads somewhere.
class LinkRow {
  const LinkRow(this.icon, this.title, this.onTap, {this.subtitle, this.trailing, this.tone});
  final IconData? icon;
  final String title;
  final VoidCallback? onTap;
  final String? subtitle;
  final String? trailing;
  final Tone? tone;
}

/// Rows that lead somewhere, in one hairline panel.
class LinkPanel extends StatelessWidget {
  const LinkPanel(this.rows, {super.key});
  final List<LinkRow> rows;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, r) in rows.indexed) ...[
            if (i > 0) Divider(indent: r.icon == null ? Space.x4 : Space.x4 + 34),
            ListTile(
              contentPadding: const EdgeInsets.only(left: Space.x4, right: Space.x3),
              leading: r.icon == null
                  ? null
                  : Icon(r.icon, size: 18, color: r.tone == null ? p.textSecondary : toneColor(context, r.tone!)),
              minLeadingWidth: 18,
              title: Text(r.title, style: context.text.bodyMedium),
              subtitle: r.subtitle == null
                  ? null
                  : Text(r.subtitle!, maxLines: 2, overflow: TextOverflow.ellipsis, style: context.text.bodySmall),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (r.trailing != null)
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 140),
                      child: Text(
                        r.trailing!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: monoStyle(context, size: 12, color: p.textSecondary),
                      ),
                    ),
                  if (r.onTap != null)
                    Padding(
                      padding: const EdgeInsets.only(left: Space.x1),
                      child: Icon(Ic.chevronRight, size: 18, color: p.textMuted),
                    ),
                ],
              ),
              onTap: r.onTap,
            ),
          ],
        ],
      ),
    );
  }
}

/// Labels with their values in one panel. Empty values are left out.
class FactsPanel extends StatelessWidget {
  const FactsPanel(this.facts, {super.key, this.mono = const {}});

  final List<(String, String)> facts;

  /// The labels whose values are ids or addresses: shown in the figures'
  /// type and copied with a tap.
  final Set<String> mono;

  @override
  Widget build(BuildContext context) {
    final rows = [
      for (final (k, v) in facts)
        if (v.isNotEmpty) KeyValueRow(k, v, mono: mono.contains(k), copyable: mono.contains(k)),
    ];
    if (rows.isEmpty) return const SizedBox.shrink();
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, r) in rows.indexed) ...[if (i > 0) const Divider(indent: Space.x4), r],
        ],
      ),
    );
  }
}

/// A heading with the space around it that pages of connections use, whose
/// list brings the side margins itself.
class PageHeader extends StatelessWidget {
  const PageHeader(this.title, {super.key, this.trailing});
  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => SectionHeader(
    title,
    trailing: trailing,
    padding: const EdgeInsets.only(top: Space.x5, bottom: Space.x2),
  );
}

const pagePadding = EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x12);

/// Asks for one line of text. Null when the person went back.
Future<String?> askText(
  BuildContext context, {
  required String title,
  String? hint,
  String? help,
  String initial = '',
  String action = 'OK',
}) => showDialog<String>(
  context: context,
  builder: (_) => _TextDialog(title: title, hint: hint, help: help, initial: initial, action: action),
);

class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.hint,
    required this.help,
    required this.initial,
    required this.action,
  });

  final String title;
  final String? hint;
  final String? help;
  final String initial;
  final String action;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _done() => Navigator.of(context).pop(_text.text.trim());

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _text,
      autofocus: true,
      autocorrect: false,
      onSubmitted: (_) => _done(),
      decoration: InputDecoration(hintText: widget.hint, helperText: widget.help, helperMaxLines: 3),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
      TextButton(onPressed: _done, child: Text(widget.action)),
    ],
  );
}

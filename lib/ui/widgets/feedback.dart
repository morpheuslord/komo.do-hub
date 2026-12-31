import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/api/api_exception.dart';
import '../../core/files/text_file.dart';
import '../icons.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';

/// The title and message for any error, in words a person can act on.
(String, String) describeError(Object error) {
  if (error is KomodoException) return (error.title, error.message);
  if (error is FormatException) return ('Not valid', error.message);
  if (error is TextFileException) return ('File trouble', error.message);
  if (error is IOException) return ('Connection lost', 'The connection broke off. Try again');
  // Never the error itself: Dart puts the text it couldn't use in it, and
  // that can be a password or an address with one.
  return ('Something went wrong', 'The app couldn’t use what it got. Try again');
}

/// A full-area error with a way to try again.
class ErrorView extends StatelessWidget {
  const ErrorView(this.error, {super.key, this.onRetry, this.extra});

  final Object error;
  final VoidCallback? onRetry;
  final Widget? extra;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final (title, message) = describeError(error);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Space.x8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Ic.circleAlert, size: 28, color: p.tones.danger),
            const SizedBox(height: Space.x4),
            Text(title, style: context.text.titleMedium, textAlign: TextAlign.center),
            const SizedBox(height: Space.x2),
            Text(
              message,
              style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: Space.x5),
            Wrap(
              spacing: Space.x2,
              runSpacing: Space.x2,
              alignment: WrapAlignment.center,
              children: [
                if (onRetry != null)
                  OutlinedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Ic.rotateCw, size: 16),
                    label: const Text('Try again'),
                  ),
                ?extra,
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A one line notice above content, for a refresh that failed while older
/// data is still on screen.
class InlineNotice extends StatelessWidget {
  const InlineNotice(
    this.message, {
    super.key,
    this.tone = NoticeTone.warning,
    this.action,
    this.margin = const EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, 0),
  });

  final String message;
  final NoticeTone tone;
  final Widget? action;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final color = switch (tone) {
      NoticeTone.warning => p.tones.warning,
      NoticeTone.danger => p.tones.danger,
      NoticeTone.info => p.textSecondary,
    };
    final icon = switch (tone) {
      NoticeTone.warning => Ic.triangleAlert,
      NoticeTone.danger => Ic.circleAlert,
      NoticeTone.info => Ic.info,
    };
    return Container(
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: Space.x3, vertical: Space.x2 + 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: p.isDark ? 0.12 : 0.07),
        borderRadius: Radii.controlAll,
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: Space.x2),
          Expanded(
            child: Text(message, style: context.text.bodySmall!.copyWith(color: p.textPrimary)),
          ),
          ?action,
        ],
      ),
    );
  }
}

enum NoticeTone { warning, danger, info }

/// Asks before a step that stops, removes or changes something.
///
/// With [typeToConfirm], the person types that text first, for steps that
/// can't be undone, like destroying a container or pruning a server.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  bool destructive = false,
  String? typeToConfirm,
  String? where,
}) async {
  unawaited(HapticFeedback.lightImpact());
  final result = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (context) => _ConfirmSheet(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      destructive: destructive,
      // A thing without a name still takes a word, not nothing.
      typeToConfirm: typeToConfirm != null && typeToConfirm.trim().isEmpty ? 'yes' : typeToConfirm,
      where: where,
    ),
  );
  return result ?? false;
}

class _ConfirmSheet extends StatefulWidget {
  const _ConfirmSheet({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.destructive,
    this.typeToConfirm,
    this.where,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final bool destructive;
  final String? typeToConfirm;

  /// The server it happens on, for apps with several.
  final String? where;

  @override
  State<_ConfirmSheet> createState() => _ConfirmSheetState();
}

class _ConfirmSheetState extends State<_ConfirmSheet> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  bool get _ready => widget.typeToConfirm == null || _controller.text.trim() == widget.typeToConfirm;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final danger = p.tones.danger;
    return Padding(
      padding: EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x5 + MediaQuery.of(context).viewInsets.bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(widget.title, style: context.text.titleLarge),
          if ((widget.where ?? '').isNotEmpty) ...[
            const SizedBox(height: Space.x1),
            Text(widget.where!, style: context.text.labelMedium!.copyWith(color: p.textPrimary)),
          ],
          const SizedBox(height: Space.x2),
          Text(widget.message, style: context.text.bodyMedium!.copyWith(color: p.textSecondary)),
          if (widget.typeToConfirm != null) ...[
            const SizedBox(height: Space.x4),
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'Type '),
                  TextSpan(
                    text: widget.typeToConfirm,
                    style: mono(context, size: 13.5, weight: FontWeight.w700),
                  ),
                  const TextSpan(text: ' to confirm'),
                ],
              ),
              style: context.text.bodySmall,
            ),
            const SizedBox(height: Space.x2),
            TextField(
              controller: _controller,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              style: mono(context),
              onChanged: (_) => setState(() {}),
            ),
          ],
          const SizedBox(height: Space.x5),
          FilledButton(
            style: widget.destructive
                ? FilledButton.styleFrom(backgroundColor: danger, foregroundColor: Colors.white)
                : null,
            onPressed: _ready ? () => Navigator.of(context).pop(true) : null,
            child: Text(widget.confirmLabel),
          ),
          const SizedBox(height: Space.x2),
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: const Text('Cancel')),
        ],
      ),
    );
  }
}

void showMessage(BuildContext context, String message, {SnackBarAction? action, Duration? duration}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message), action: action, duration: duration ?? const Duration(seconds: 4)));
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/app_name.dart';
import '../../ui/drawings/looks.dart';
import '../../ui/drawings/servers.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/status.dart';
import '../../ui/widgets/surfaces.dart';

/// What one connection comes to, in the app's grey and red rule: grey is
/// what the person turned off, red what they didn't.
@immutable
class ConnectionStatus {
  const ConnectionStatus(this.tone, this.label, {this.detail, this.link = Link.unknown, this.needsSignIn = false});

  final Tone tone;
  final String label;
  final String? detail;
  final Link link;
  final bool needsSignIn;

  static const off = ConnectionStatus(Tone.idle, 'Turned off', link: Link.disabled);

  /// Reads one look at a connection. What was seen before a failed refresh
  /// doesn't count: it can't be reached now.
  static ConnectionStatus of<T>(
    AsyncValue<T> look, {
    required String Function(T value) summary,
    required List<String> Function(T value) problems,
    String? Function(T value)? note,
  }) {
    if (look.hasError) {
      final error = look.error!;
      return switch (error) {
        AuthException(isPermission: false) => ConnectionStatus(
          Tone.warning,
          'Sign-in needed',
          detail: error.message,
          needsSignIn: true,
        ),
        UntrustedCertificateException() || PinMismatchException() => ConnectionStatus(
          Tone.danger,
          (error as SystemException).title,
          detail: error.message,
          link: Link.lost,
        ),
        NetworkException() => ConnectionStatus(Tone.danger, 'Unreachable', detail: error.message, link: Link.lost),
        SystemException() => ConnectionStatus(Tone.danger, error.title, detail: error.message, link: Link.lost),
        _ => ConnectionStatus(Tone.danger, describeError(error).$1, detail: describeError(error).$2, link: Link.lost),
      };
    }
    if (!look.hasValue) return const ConnectionStatus(Tone.busy, 'Connecting');
    final value = look.value as T;
    final wrong = problems(value);
    if (wrong.isNotEmpty) {
      return ConnectionStatus(
        Tone.danger,
        wrong.length == 1 ? wrong.first : '${wrong.length} problems',
        detail: wrong.length == 1 ? summary(value) : '${wrong.take(3).join(', ')}. ${summary(value)}',
        link: Link.ok,
      );
    }
    final said = note?.call(value);
    return ConnectionStatus(Tone.success, 'Connected', detail: [summary(value), ?said].join('. '), link: Link.ok);
  }
}

class ConnectionMenu {
  const ConnectionMenu(this.label, this.onTap, {this.color});
  final String label;
  final VoidCallback onTap;
  final Color? color;
}

/// One connection in the control center.
class ConnectionTile extends StatelessWidget {
  const ConnectionTile({
    super.key,
    required this.name,
    required this.kind,
    required this.icon,
    required this.address,
    required this.facts,
    required this.state,
    required this.tags,
    required this.picked,
    required this.onTap,
    required this.menu,
    this.busy = false,
  });

  final String name;
  final String kind;
  final IconData icon;
  final String address;
  final List<String> facts;
  final ConnectionStatus state;
  final List<Widget> tags;
  final bool picked;
  final bool busy;
  final VoidCallback? onTap;
  final List<ConnectionMenu> menu;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Semantics(
      selected: picked,
      child: Panel(
        onTap: busy ? null : onTap,
        padding: const EdgeInsets.fromLTRB(Space.x3, Space.x3, Space.x1, Space.x3),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            RowGlyph.server(state.link),
            const SizedBox(width: Space.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(name, style: context.text.titleSmall, maxLines: 1, overflow: TextOverflow.ellipsis),
                      ),
                      const SizedBox(width: Space.x2),
                      Icon(icon, size: 13, color: p.textMuted),
                      const SizedBox(width: Space.x1),
                      Text(kind, style: context.text.labelSmall!.copyWith(color: p.textMuted)),
                    ],
                  ),
                  const SizedBox(height: Space.x1),
                  StatusLabel('', text: state.label, tone: state.tone, dense: true),
                  if (state.detail != null) ...[
                    const SizedBox(height: Space.x1),
                    Text(state.detail!, style: context.text.bodySmall, maxLines: 3, overflow: TextOverflow.ellipsis),
                  ],
                  const SizedBox(height: Space.x1),
                  Text(
                    address,
                    style: monoStyle(context, size: 11.5, color: p.textMuted),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 2),
                  Text(facts.join(' · '), style: context.text.bodySmall),
                  if (tags.isNotEmpty) ...[
                    const SizedBox(height: Space.x2),
                    Wrap(spacing: Space.x1, runSpacing: Space.x1, children: tags),
                  ],
                ],
              ),
            ),
            if (busy)
              const Padding(
                padding: EdgeInsets.all(Space.x4),
                child: SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 1.5)),
              )
            else
              PopupMenuButton<ConnectionMenu>(
                tooltip: 'More for $name',
                icon: Icon(Ic.ellipsisVertical, size: 18, color: p.textSecondary),
                onSelected: (m) => m.onTap(),
                itemBuilder: (_) => [
                  for (final m in menu)
                    PopupMenuItem(
                      value: m,
                      child: Text(m.label, style: m.color == null ? null : TextStyle(color: m.color)),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Asks before the app stops trusting the certificate with [sha256].
Future<bool> confirmForgetPin(BuildContext context, String name, String sha256) => confirmAction(
  context,
  title: 'Forget the trusted certificate?',
  message:
      '$appName stops trusting the certificate with SHA-256 fingerprint\n\n'
      '${RegExp('..').allMatches(sha256.toUpperCase()).map((m) => m[0]).join(':')}\n\n'
      'If Android doesn’t trust the certificate $name uses, you’ll be asked to check it again on the next connection',
  confirmLabel: 'Forget certificate',
);

/// Asks before a saved sign-in goes to another address than the one it was
/// saved for, which a typing mistake could make someone else's.
Future<bool> confirmNewAddress(BuildContext context, String name, Uri from, Uri to) async {
  if (from.scheme == to.scheme && from.host == to.host && from.port == to.port && from.path == to.path) {
    return true;
  }
  return confirmAction(
    context,
    title: 'Is ${to.host} still $name?',
    message:
        'The saved sign-in is sent to $to from now on. It was saved for $from. Go on only if both are the same system',
    confirmLabel: 'Send it there',
  );
}

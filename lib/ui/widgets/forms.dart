import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/models/resources.dart';
import '../../core/util/json.dart';
import '../../state/data.dart';
import '../icons.dart';
import '../theme/theme.dart';
import '../theme/tokens.dart';
import 'feedback.dart';
import 'surfaces.dart';

/// Pieces shared by the screens that create and edit resources.

/// Picks one server of Komodo by id.
class ServerField extends ConsumerWidget {
  const ServerField({super.key, required this.value, required this.onChanged, this.label = 'Server'});

  /// The id of the chosen server, or empty for none.
  final String value;
  final ValueChanged<String> onChanged;
  final String label;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final servers = ref.watch(resourcesProvider(ResourceKind.server));
    final list = servers.value ?? const <ResourceItem>[];
    final ids = {for (final s in list) s.id};
    final items = [
      for (final s in list)
        DropdownMenuItem(
          value: s.id,
          child: Text(s.state == 'Ok' ? s.name : '${s.name} (${s.state})', overflow: TextOverflow.ellipsis),
        ),
      // A server the list doesn't have, like one this account can't see.
      if (value.isNotEmpty && !ids.contains(value))
        DropdownMenuItem(
          value: value,
          child: Text(value, style: monoStyle(context, size: 13)),
        ),
    ];
    return DropdownButtonFormField<String>(
      // Rebuilds with the list, so the choice shows once servers load.
      key: ValueKey('server:${ids.length}:$value'),
      initialValue: value.isEmpty ? null : value,
      isExpanded: true,
      icon: const Icon(Ic.chevronDown, size: 18),
      items: items,
      onChanged: servers.hasValue ? (v) => onChanged(v ?? '') : null,
      validator: (v) => v == null || v.isEmpty ? 'Choose a server' : null,
      decoration: InputDecoration(
        labelText: label,
        prefixIcon: const Icon(Ic.server, size: 18),
        helperText: servers.hasError && !servers.hasValue ? 'Servers aren’t available' : null,
      ),
    );
  }
}

/// A one line text field in the style of the app's forms.
class FormText extends StatelessWidget {
  const FormText({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.helper,
    this.icon,
    this.mono = false,
    this.validator,
    this.onChanged,
    this.keyboard,
    this.maxLines = 1,
    this.autofocus = false,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final String? helper;
  final IconData? icon;
  final bool mono;
  final String? Function(String?)? validator;
  final ValueChanged<String>? onChanged;
  final TextInputType? keyboard;
  final int maxLines;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      autofocus: autofocus,
      keyboardType: keyboard ?? (maxLines > 1 ? TextInputType.multiline : null),
      autocorrect: false,
      enableSuggestions: !mono,
      enableIMEPersonalizedLearning: false,
      maxLines: maxLines,
      minLines: 1,
      onChanged: onChanged,
      validator: validator,
      style: mono ? monoStyle(context, size: 14) : null,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        helperText: helper,
        helperMaxLines: 3,
        prefixIcon: icon == null ? null : Icon(icon, size: 18),
      ),
    );
  }
}

/// One switch of a [SwitchesPanel].
class SwitchRow {
  const SwitchRow(this.title, this.value, this.onChanged, {this.subtitle});

  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;
}

/// Switches in one hairline panel.
class SwitchesPanel extends StatelessWidget {
  const SwitchesPanel({super.key, required this.rows});

  final List<SwitchRow> rows;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: EdgeInsets.zero,
      child: Column(
        children: [
          for (final (i, r) in rows.indexed) ...[
            if (i > 0) const Divider(indent: Space.x4),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: Space.x4),
              title: Text(r.title, style: context.text.bodyMedium),
              subtitle: r.subtitle == null ? null : Text(r.subtitle!, style: context.text.bodySmall),
              value: r.value,
              onChanged: r.onChanged,
            ),
          ],
        ],
      ),
    );
  }
}

/// Asks before leaving a screen with changes that aren't saved.
class UnsavedChangesGuard extends StatelessWidget {
  const UnsavedChangesGuard({super.key, required this.dirty, required this.child});

  final bool dirty;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return PopScope<Object?>(
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final leave = await confirmAction(
          context,
          title: 'Discard changes?',
          message: 'You have changes that aren’t saved. Leaving throws them away',
          confirmLabel: 'Discard',
          destructive: true,
        );
        if (leave && context.mounted) Navigator.of(context).pop();
      },
      child: child,
    );
  }
}

/// The save steps at the bottom of an editor, with whether anything changed.
class EditorBar extends StatelessWidget {
  const EditorBar({
    super.key,
    required this.dirty,
    required this.busy,
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
    this.status,
  });

  final bool dirty;
  final bool busy;
  final String primaryLabel;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  /// Overrides the unsaved changes line.
  final String? status;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final line = status ?? (dirty ? 'Unsaved changes' : 'No changes');
    return DecoratedBox(
      decoration: BoxDecoration(
        color: p.background,
        border: Border(top: BorderSide(color: p.hairline)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(Space.x4, Space.x3, Space.x4, Space.x3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: dirty ? p.tones.warning : p.hairlineStrong,
                    ),
                  ),
                  const SizedBox(width: Space.x2),
                  Expanded(child: Text(line, style: context.text.labelSmall)),
                ],
              ),
              const SizedBox(height: Space.x2),
              Row(
                children: [
                  if (secondaryLabel != null) ...[
                    Expanded(
                      child: OutlinedButton(onPressed: busy ? null : onSecondary, child: Text(secondaryLabel!)),
                    ),
                    const SizedBox(width: Space.x2),
                  ],
                  Expanded(
                    child: FilledButton(
                      onPressed: busy ? null : onPrimary,
                      child: busy
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 1.5, color: p.onInk),
                            )
                          : Text(primaryLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// A floating button that starts creating a resource, in the app's ink.
class CreateButton extends StatelessWidget {
  const CreateButton({super.key, required this.label, required this.onPressed});

  final String label;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return FloatingActionButton.extended(
      heroTag: label,
      onPressed: onPressed,
      elevation: 0,
      highlightElevation: 0,
      backgroundColor: context.palette.ink,
      foregroundColor: context.palette.onInk,
      icon: const Icon(Ic.plus, size: 18),
      label: Text(label),
    );
  }
}

/// The id of a resource as Core answers a create request: `{_id: {$oid}}`.
String createdId(Object? res) {
  final j = J.of(res);
  final oid = j.oid();
  return oid.isNotEmpty ? oid : j.str('id');
}

/// Allows sending credentials over plain HTTP, with what that means.
class InsecureHttpToggle extends StatelessWidget {
  const InsecureHttpToggle({super.key, required this.value, required this.onChanged});

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Container(
      decoration: BoxDecoration(
        color: p.tones.warning.withValues(alpha: p.isDark ? 0.12 : 0.07),
        borderRadius: Radii.controlAll,
        border: Border.all(color: p.tones.warning.withValues(alpha: 0.3)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: CheckboxListTile(
          value: value,
          onChanged: (v) => onChanged(v ?? false),
          controlAffinity: ListTileControlAffinity.leading,
          title: Text('Allow unencrypted HTTP', style: context.text.titleSmall),
          subtitle: Text(
            'Anyone on the network can read your credentials over http://. Only use it on a network you trust',
            style: context.text.bodySmall,
          ),
        ),
      ),
    );
  }
}

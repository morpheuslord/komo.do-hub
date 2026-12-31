import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../core/app_name.dart';
import '../../state/actions.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../core/system_profile.dart';
import '../core/system_type.dart';
import '../registry.dart';
import '../state/systems.dart';
import 'session_access.dart';

/// Offers to make a token for this app on [profile], so later sign-ins need
/// no password or code. Nothing is added to the system unless the person
/// agrees here. Returns whether one was made.
Future<bool> offerToken(BuildContext context, SystemProfile profile, {bool asked = false}) async {
  final maker = systemType(profile.type)?.tokens;
  if (maker == null) return false;
  final made = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _TokenSheet(profile: profile, maker: maker, asked: asked),
  );
  return made ?? false;
}

/// Deletes the token this app made for [profile] from its system. Returns
/// whether it is gone.
Future<bool> deleteAppToken(BuildContext context, SystemProfile profile) async {
  final c = ProviderScope.containerOf(context, listen: false);
  final type = systemType(profile.type)!;
  final saved = await c.read(systemsProvider.notifier).credentials(profile.id);
  if (saved == null || !saved.hasToken || type.tokens == null) return true;
  final client = type.client(profile, saved);
  try {
    await type.tokens!.delete(client, saved);
    return true;
  } on AuthException {
    // Systems don't let every token delete itself.
  } on SystemException catch (e) {
    showAppMessage('The token wasn’t deleted: ${e.message}');
    return false;
  } finally {
    client.close();
  }
  if (!context.mounted) return false;
  final done = await withSession(
    context,
    profile.id,
    why: '${type.name} doesn’t let this token delete itself, so it needs your own sign-in',
    run: (session) async {
      try {
        await type.tokens!.delete(session, saved);
        return true;
      } on SystemException catch (e) {
        showAppMessage('The token wasn’t deleted: ${e.message}');
        return false;
      }
    },
  );
  return done ?? false;
}

/// Deletes the token this app made earlier, [before], once [now] signs in to
/// [profile] in its place. One that can't be deleted keeps working there, so
/// the person hears of it.
Future<void> retireAppToken(SystemProfile profile, SystemCredentials before, SystemCredentials now) async {
  if (!before.tokenMadeHere || before.tokenId == now.tokenId) return;
  final type = systemType(profile.type)!;
  final client = type.client(profile, now);
  try {
    await type.tokens!.delete(client, before);
  } on SystemException {
    tellTokenStays(profile.name);
  } finally {
    client.close();
  }
}

void tellTokenStays(String server) => showAppMessage(
  'The token this app made earlier still works on $server. Delete it there, among the tokens of your account',
);

class _TokenSheet extends ConsumerStatefulWidget {
  const _TokenSheet({required this.profile, required this.maker, required this.asked});

  final SystemProfile profile;
  final TokenMaker maker;

  /// The person opened this themselves, so it needn't say why it came up.
  final bool asked;

  @override
  ConsumerState<_TokenSheet> createState() => _TokenSheetState();
}

class _TokenSheetState extends ConsumerState<_TokenSheet> {
  late TokenAccess _access = widget.maker.levels.first;
  late final _name = TextEditingController(
    text: '$appSlug-${List.generate(4, (_) => Random.secure().nextInt(16).toRadixString(16)).join()}',
  );
  // It ends by itself some time after a phone is lost or the app is gone.
  int _days = 365;
  bool _busy = false, _keepsPassword = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_look());
  }

  Future<void> _look() async {
    final saved = await ref.read(systemsProvider.notifier).credentials(widget.profile.id);
    if (mounted) setState(() => _keepsPassword = saved?.hasPassword ?? false);
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    final name = _name.text.trim();
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9._-]{1,63}$').hasMatch(name)) {
      setState(() => _error = 'Use letters, digits, dot, dash and underscore for the name, starting with a letter');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final controller = ref.read(systemsProvider.notifier);
    try {
      final saved = await controller.credentials(widget.profile.id);
      if (saved == null || !mounted) return;
      final credentials = await withSession(
        context,
        widget.profile.id,
        why: 'Making a token needs your own sign-in',
        run: (session) => widget.maker.make(
          session,
          name: name,
          access: _access,
          expires: _days == 0 ? null : DateTime.now().add(Duration(days: _days)),
          password: session.credentials.password ?? saved.password,
        ),
      );
      if (credentials == null) return;
      // The password stays saved, for the steps that refuse tokens.
      await controller.replaceCredentials(
        widget.profile.id,
        credentials.copyWith(password: saved.password, tokenMadeHere: true),
      );
      if (mounted) Navigator.of(context).pop(true);
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final levels = widget.maker.levels;
    final product = systemType(widget.profile.type)!.name;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x5 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Sign in without a code from now on?', style: context.text.titleLarge),
          const SizedBox(height: Space.x2),
          Text(
            'The app can add an API token to ${widget.profile.username ?? 'your account'} on ${widget.profile.name} and '
            'use it instead of your password and code. It is kept encrypted on this phone, and you can delete it '
            'in $product at any time.${_keepsPassword ? ' Your password stays saved too, encrypted, for the few steps that take no token' : ''}',
            style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
          ),
          if (levels.length > 1) ...[
            const SizedBox(height: Space.x4),
            Text('What the token may do', style: context.text.labelMedium),
            const SizedBox(height: Space.x1),
            RadioGroup<TokenAccess>(
              groupValue: _access,
              onChanged: (v) {
                if (!_busy && v != null) setState(() => _access = v);
              },
              child: Column(
                children: [
                  for (final level in levels)
                    RadioListTile<TokenAccess>(
                      value: level,
                      contentPadding: EdgeInsets.zero,
                      title: Text(level.label),
                      subtitle: Text(level.detail),
                    ),
                ],
              ),
            ),
          ] else ...[
            const SizedBox(height: Space.x3),
            Text(levels.first.detail, style: context.text.bodyMedium),
          ],
          const SizedBox(height: Space.x3),
          TextField(
            controller: _name,
            autocorrect: false,
            style: mono(context),
            decoration: const InputDecoration(labelText: 'Name of the token', prefixIcon: Icon(Ic.key, size: 18)),
          ),
          if (widget.maker.canExpire) ...[
            const SizedBox(height: Space.x3),
            DropdownButtonFormField<int>(
              initialValue: _days,
              decoration: const InputDecoration(labelText: 'Ends', prefixIcon: Icon(Ic.calendarClock, size: 18)),
              items: const [
                DropdownMenuItem(value: 0, child: Text('Never')),
                DropdownMenuItem(value: 30, child: Text('In 30 days')),
                DropdownMenuItem(value: 90, child: Text('In 90 days')),
                DropdownMenuItem(value: 365, child: Text('In a year')),
              ],
              onChanged: _busy ? null : (v) => setState(() => _days = v ?? 0),
            ),
          ],
          if (_error != null)
            InlineNotice(
              _error!,
              tone: NoticeTone.danger,
              margin: const EdgeInsets.only(top: Space.x3),
            ),
          const SizedBox(height: Space.x5),
          FilledButton(
            onPressed: _busy ? null : _make,
            child: _busy
                ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 1.5, color: p.onInk))
                : const Text('Make a token'),
          ),
          const SizedBox(height: Space.x2),
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(false),
            child: Text(widget.asked ? 'Cancel' : 'Not now'),
          ),
        ],
      ),
    );
  }
}

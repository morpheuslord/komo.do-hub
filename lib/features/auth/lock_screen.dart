import 'package:flutter/material.dart';

import '../../core/security/app_lock.dart';
import '../../ui/icons.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/surfaces.dart';

/// Covers the app until the person unlocks it with their fingerprint, face
/// or screen lock.
class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.onUnlocked, this.auth});

  final VoidCallback onUnlocked;
  final AppLockAuth? auth;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  late final AppLockAuth _auth = widget.auth ?? AppLockAuth();
  bool _busy = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _unlock());
  }

  Future<void> _unlock() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _failed = false;
    });
    final ok = await _auth.unlock();
    if (!mounted) return;
    if (ok) {
      widget.onUnlocked();
    } else {
      setState(() {
        _busy = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    return Material(
      color: p.background,
      child: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(Space.x8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const KomodoMark(size: 56),
                const SizedBox(height: Space.x6),
                Text('Komodo Hub is locked', style: context.text.titleLarge),
                const SizedBox(height: Space.x2),
                Text(
                  _failed ? "That didn't unlock it. Try again" : 'Unlock to see your servers',
                  style: context.text.bodyMedium!.copyWith(color: p.textSecondary),
                ),
                const SizedBox(height: Space.x6),
                FilledButton.icon(
                  onPressed: _busy ? null : _unlock,
                  icon: const Icon(Ic.fingerprint, size: 18),
                  label: const Text('Unlock'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

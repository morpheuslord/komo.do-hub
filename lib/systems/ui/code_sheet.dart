import 'package:flutter/material.dart';

import '../../core/api/api_exception.dart';
import '../../ui/theme/theme.dart';
import '../../ui/theme/tokens.dart';
import '../../ui/widgets/feedback.dart';
import '../../ui/widgets/surfaces.dart';
import '../core/system_profile.dart';
import '../core/system_type.dart';

/// Asks for a second factor and finishes the sign-in with it. Returns null
/// when the person closed it.
Future<SystemCredentials?> askForCode(BuildContext context, SignInNeedsCode step, {required String name, String? why}) {
  return showModalBottomSheet<SystemCredentials>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _CodeSheet(step: step, name: name, why: why),
  );
}

/// What to do when an account only has factors that need a browser.
String browserFactorHelp(String name, List<String> others) =>
    'This account confirms sign-ins with ${others.join(' or ')}. Android only lets a browser use those for $name, '
    'not this app. Add a recovery key or an authenticator app to the account, or make an API token in $name and '
    'sign in with that';

class _CodeSheet extends StatefulWidget {
  const _CodeSheet({required this.step, required this.name, this.why});

  final SignInNeedsCode step;
  final String name;
  final String? why;

  @override
  State<_CodeSheet> createState() => _CodeSheetState();
}

class _CodeSheetState extends State<_CodeSheet> {
  final _code = TextEditingController();
  late SecondFactor? _factor = widget.step.factors.firstOrNull;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final code = _code.text.trim();
    if (code.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final credentials = await widget.step.answer(_factor!, code);
      if (mounted) Navigator.of(context).pop(credentials);
    } on AuthException {
      if (mounted) {
        setState(() => _error = 'That code was refused. Try a new one, or close this and sign in again');
      }
    } on SystemException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        _code.clear();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final factors = widget.step.factors;
    final factor = _factor;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(Space.x5, 0, Space.x5, Space.x5 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Second factor for ${widget.name}', style: context.text.titleLarge),
          if (widget.why != null) ...[
            const SizedBox(height: Space.x2),
            Text(widget.why!, style: context.text.bodyMedium!.copyWith(color: p.textSecondary)),
          ],
          const SizedBox(height: Space.x4),
          if (factor == null)
            InlineNotice(
              browserFactorHelp(widget.name, widget.step.others),
              tone: NoticeTone.info,
              margin: EdgeInsets.zero,
            )
          else ...[
            if (factors.length > 1) ...[
              Wrap(
                spacing: Space.x2,
                children: [
                  for (final f in factors)
                    ChoiceChip(
                      label: Text(f.label),
                      selected: f == factor,
                      onSelected: _busy ? null : (_) => setState(() => _factor = f),
                    ),
                ],
              ),
              const SizedBox(height: Space.x3),
            ],
            TextField(
              key: ValueKey(factor),
              controller: _code,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              enableIMEPersonalizedLearning: false,
              keyboardType: factor == SecondFactor.totp ? TextInputType.number : TextInputType.visiblePassword,
              style: monoStyle(context, size: 16),
              decoration: InputDecoration(
                labelText: factor.label,
                hintText: factor.hint,
                errorText: _error,
                errorMaxLines: 3,
              ),
              onSubmitted: (_) => _submit(),
            ),
            if (factor == SecondFactor.recovery) ...[
              const SizedBox(height: Space.x2),
              Text('Each recovery key works once', style: context.text.bodySmall),
            ],
          ],
          const SizedBox(height: Space.x5),
          if (factor != null) ...[
            FilledButton(
              onPressed: _busy ? null : _submit,
              child: _busy
                  ? SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 1.5, color: p.onInk))
                  : const Text('Verify code'),
            ),
            const SizedBox(height: Space.x2),
          ],
          TextButton(onPressed: _busy ? null : () => Navigator.of(context).pop(), child: const Text('Close')),
        ],
      ),
    );
  }
}

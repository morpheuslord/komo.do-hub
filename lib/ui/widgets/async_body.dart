import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/api/api_exception.dart';
import '../../features/auth/certificate_sheet.dart';
import '../theme/tokens.dart';
import 'feedback.dart';
import 'surfaces.dart';

/// Shows the loading, error and data states of an [AsyncValue] the same way
/// on every screen.
///
/// While older data is on screen, a failed refresh shows as a one line
/// notice above it instead of replacing it.
class AsyncBody<T> extends ConsumerWidget {
  const AsyncBody({
    super.key,
    required this.value,
    required this.builder,
    this.onRetry,
    this.loading,
  });

  final AsyncValue<T> value;
  final Widget Function(BuildContext context, T data, Widget? staleNotice) builder;
  final VoidCallback? onRetry;
  final Widget? loading;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (value.hasValue) {
      final notice = value.hasError ? _staleNotice(context, value.error!) : null;
      return builder(context, value.value as T, notice);
    }
    if (value.hasError) {
      final error = value.error!;
      return ErrorView(
        error,
        onRetry: onRetry,
        extra: error is UntrustedCertificateException || error is PinMismatchException
            ? FilledButton(
                onPressed: () => reviewCertificateForActiveServer(context, ref),
                child: const Text('Review certificate'),
              )
            : null,
      );
    }
    return loading ?? const SkeletonList();
  }

  Widget _staleNotice(BuildContext context, Object error) {
    final (title, _) = describeError(error);
    return InlineNotice("Couldn't refresh: $title. Showing the last data", tone: NoticeTone.warning);
  }
}

/// Standard list padding, leaving room above the navigation bar.
const listPadding = EdgeInsets.fromLTRB(Space.x4, Space.x2, Space.x4, Space.x8);

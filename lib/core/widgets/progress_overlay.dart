import 'package:flutter/material.dart';

/// Modal progress overlay supporting deterministic step-by-step progress.
class ProgressOverlay extends StatelessWidget {
  const ProgressOverlay({
    super.key,
    required this.message,
    this.current,
    this.total,
  });

  final String message;
  final int? current;
  final int? total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final double? fraction =
        (current != null && total != null && total! > 0)
        ? (current! / total!).clamp(0.0, 1.0)
        : null;

    return Container(
      color: Colors.black.withValues(alpha: 0.45),
      child: Center(
        child: Card(
          margin: const EdgeInsets.symmetric(horizontal: 32),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 300),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (fraction != null) ...[
                    LinearProgressIndicator(
                      value: fraction,
                      minHeight: 7,
                      borderRadius: BorderRadius.circular(999),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      '${(fraction * 100).round()}%',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: theme.colorScheme.primary,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ] else ...[
                    const CircularProgressIndicator(),
                    const SizedBox(height: 16),
                  ],
                  Text(
                    message,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleSmall,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

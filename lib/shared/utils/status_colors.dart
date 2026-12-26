import 'package:flutter/material.dart';

class StatusColors {
  const StatusColors._();

  /// Success / completed (green).
  static Color success(BuildContext context) =>
      _pick(context, Colors.green.shade800, Colors.green.shade300);

  /// In-progress / warning (amber). Amber itself is too pale on a light
  /// surface, hence the brown.
  static Color warning(BuildContext context) =>
      _pick(context, const Color(0xFF8A5A00), Colors.amber.shade300);

  /// Rating stars, same reasoning as [warning].
  static Color rating(BuildContext context) => warning(context);

  /// Informational / available (blue).
  static Color info(BuildContext context) =>
      _pick(context, Colors.blue.shade800, Colors.blue.shade300);

  /// Queued / waiting (purple).
  static Color pending(BuildContext context) =>
      _pick(context, Colors.purple.shade700, Colors.purple.shade300);

  /// Error / failed
  static Color error(BuildContext context) =>
      Theme.of(context).colorScheme.error;

  /// Neutral / inactive
  static Color neutral(BuildContext context) =>
      Theme.of(context).colorScheme.onSurfaceVariant;

  static Color _pick(BuildContext context, Color light, Color dark) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

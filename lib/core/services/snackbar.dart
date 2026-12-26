import 'package:calibre_web_companion/core/utils/friendly_error.dart';
import 'package:calibre_web_companion/core/utils/network_error.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

extension SnackBarExtension on BuildContext {
  void showSnackBar(
    String message, {
    bool isError = false,
    Duration duration = const Duration(seconds: 3),
  }) {
    if (isError && isNetworkErrorMessage(message)) return;

    final scheme = Theme.of(this).colorScheme;
    ScaffoldMessenger.of(this).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: TextStyle(color: isError ? scheme.onError : scheme.onPrimary),
        ),
        backgroundColor: isError ? scheme.error : scheme.primary,
        duration: duration,
      ),
    );
  }

  /// Shows [error] in the user's language. Losing the connection stays silent
  /// unless [showNetworkErrors] is set, because offline mode reports it.
  void showErrorSnackBar(
    Object? error, {
    String? fallback,
    bool serverReason = false,
    bool showNetworkErrors = false,
  }) {
    if (!showNetworkErrors && isNetworkErrorMessage(error?.toString())) return;
    showSnackBar(
      friendlyError(
        AppLocalizations.of(this)!,
        error,
        fallback: fallback,
        serverReason: serverReason,
      ),
      isError: true,
      duration: const Duration(seconds: 5),
    );
  }
}

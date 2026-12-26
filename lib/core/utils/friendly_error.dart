import 'package:calibre_web_companion/core/utils/network_error.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';

final _statusCode = RegExp(
  r'(?:\(|status(?: code)?:? |returned |http |error: |failed: |token: )(\d{3})\b',
  caseSensitive: false,
);

final _technical = RegExp(
  r"exception|^error\b|^(failed|upload error|could not)\b|error: |type '|[<{]|https?://",
  caseSensitive: false,
);

/// Turns a raw exception text into a sentence for the user. Set
/// [serverReason] where the server explains refusals in its own words, so that
/// explanation is shown instead of [fallback].
String friendlyError(
  AppLocalizations localizations,
  Object? error, {
  String? fallback,
  bool serverReason = false,
}) {
  final generic = fallback ?? localizations.unknownError;
  final text = (error?.toString() ?? '').replaceAll(
    RegExp(r'^(Exception: )+'),
    '',
  );
  final lower = text.toLowerCase();
  if (lower.trim().isEmpty || lower == 'null') return generic;

  if (lower.contains('certificate') || lower.contains('handshake')) {
    return localizations.errorCertificate;
  }
  if (lower.contains('timeoutexception') || lower.contains('timed out')) {
    return localizations.errorTimeout;
  }
  if (isNetworkErrorMessage(text)) return localizations.loginErrorUnreachable;
  if (lower.contains('login page')) return localizations.errorLoginPage;
  if (lower.contains('shelf with this name already exists')) {
    return localizations.shelfNameExists;
  }
  if (lower.contains('configure a download folder')) {
    return localizations.pleaseSetDefaultDownloadFolderFirst;
  }
  if (lower.contains('no books found matching')) {
    return localizations.noBooksFound;
  }
  if (lower.contains('authentication required') ||
      lower.contains('authentication failed') ||
      lower.contains('invalid credentials') ||
      lower.contains('invalid username')) {
    return localizations.errorSignInAgain;
  }

  final code = int.tryParse(_statusCode.firstMatch(text)?.group(1) ?? '');
  switch (code) {
    case 401:
      return localizations.errorSignInAgain;
    case 403:
      return localizations.errorForbidden;
    case 404:
      return localizations.errorNotFoundOnServer;
    case != null && >= 500 && < 600:
      return localizations.errorServer;
  }

  if (serverReason && text.length <= 300 && !_technical.hasMatch(text)) {
    return text.trim();
  }
  return generic;
}

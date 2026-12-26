import 'package:calibre_web_companion/core/exceptions/ereader_send_exception.dart';
import 'package:calibre_web_companion/core/utils/friendly_error.dart';
import 'package:calibre_web_companion/l10n/app_localizations_en.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final l10n = AppLocalizationsEn();

  test('known problems get their own sentence', () {
    final cases = {
      "Exception: Failed to load books: SocketException: Failed host lookup: 'x'":
          l10n.loginErrorUnreachable,
      'Exception: Failed to load stats: TimeoutException after 0:00:10':
          l10n.errorTimeout,
      'HandshakeException: CERTIFICATE_VERIFY_FAILED': l10n.errorCertificate,
      'Exception: Failed to load books: Exception: Server error: 503':
          l10n.errorServer,
      'Exception: Failed to delete book (403)': l10n.errorForbidden,
      'Exception: Server returned 404': l10n.errorNotFoundOnServer,
      'Exception: Request failed with status 401': l10n.errorSignInAgain,
      'Exception: Session not accepted by the server (received a login page instead of data).':
          l10n.errorLoginPage,
      'Shelf with this name already exists': l10n.shelfNameExists,
    };
    cases.forEach((raw, expected) {
      expect(friendlyError(l10n, raw), expected, reason: raw);
    });
  });

  test('anything else becomes the fallback, never the raw text', () {
    const raw =
        "Exception: Failed to load shelves: type 'Null' is not a String";
    expect(friendlyError(l10n, raw, fallback: 'Nope'), 'Nope');
    expect(
      friendlyError(l10n, raw, fallback: 'Nope', serverReason: true),
      'Nope',
    );
    expect(friendlyError(l10n, null), l10n.unknownError);
  });

  test('digits that are no status code are left alone', () {
    expect(
      friendlyError(l10n, 'Exception: Book 404 is locked', fallback: 'Nope'),
      'Nope',
    );
  });

  test('the reason given by the server is kept', () {
    const reason = 'Please configure the SMTP mail settings first...';
    expect(
      friendlyError(
        l10n,
        const EReaderSendException(reason),
        fallback: 'Nope',
        serverReason: true,
      ),
      reason,
    );
  });
}

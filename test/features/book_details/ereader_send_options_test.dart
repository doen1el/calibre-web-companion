import 'package:calibre_web_companion/features/book_details/data/datasources/book_details_remote_datasource.dart';
import 'package:calibre_web_companion/features/book_details/data/models/ereader_send_options.dart';
import 'package:calibre_web_companion/features/book_details/presentation/widgets/ereader_email_options.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

String _modal(String emails) => '''
<form id="emailSelectForm">
  <input type="checkbox" id="selectAllEmails" checked>
  $emails
  <select name="format_selection">
    <option value="Epub" data-convert="0"> Send Epub to eReader </option>
    <option value="Pdf" data-convert="0"> Send Pdf to eReader </option>
  </select>
</form>''';

Widget _app(Widget child) => MaterialApp(
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: Scaffold(body: SingleChildScrollView(child: child)),
);

void main() {
  test('reads the dialog of Calibre-Web Automated 4.0.8', () {
    final options =
        EReaderSendOptions.fromDetailPage(
          _modal(
            '''
<label for="email-1"><input type="checkbox" name="selected_emails" value="a@kindle.com" checked> a@kindle.com </label>
<label for="email-2"><input type="checkbox" name="selected_emails" value="b@kindle.com" checked> b@kindle.com </label>''',
          ),
        )!;
    expect(options.recipients, const [
      EReaderRecipient(address: 'a@kindle.com'),
      EReaderRecipient(address: 'b@kindle.com'),
    ]);
    expect(options.formats.first.format, 'Epub');
    expect(options.formats.last.label, 'Send Pdf to eReader');
  });

  test('keeps labels, and other users stay unselected (NextGen)', () {
    final options =
        EReaderSendOptions.fromDetailPage(
          _modal(
            '''
<label><input name="selected_emails" value="a@kindle.com" checked> Paperwhite <small>a@kindle.com</small></label>
<label><input name="selected_emails" value="c@kindle.com"> Oggy <span>(c@kindle.com)</span></label>''',
          ),
        )!;
    expect(options.recipients, const [
      EReaderRecipient(address: 'a@kindle.com', label: 'Paperwhite'),
      EReaderRecipient(
        address: 'c@kindle.com',
        label: 'Oggy',
        preselected: false,
      ),
    ]);
  });

  test('reads the direct send button of restricted accounts', () {
    final options =
        EReaderSendOptions.fromDetailPage(
          '<button id="sendToEReaderBtn" data-direct-send="true" '
          'data-book-format="Epub" data-convert="1" '
          'data-selected-emails="Mia &lt;a@kindle.com&gt;, b@kindle.com">',
        )!;
    expect(options.recipients, const [
      EReaderRecipient(address: 'a@kindle.com', label: 'Mia'),
      EReaderRecipient(address: 'b@kindle.com'),
    ]);
    expect(options.formats.single.conversion, 1);
  });

  test('plain Calibre-Web has no recipient selection', () {
    expect(
      EReaderSendOptions.fromDetailPage('<a id="sendbtn">Send</a>'),
      isNull,
    );
  });

  test('a refusal with status 200 is recognized', () {
    expect(
      BookDetailsRemoteDatasource.sendFailureMessage(
        '[{"type": "danger", "message": "No SMTP"}]',
      ),
      'No SMTP',
    );
    expect(
      BookDetailsRemoteDatasource.sendFailureMessage(
        '[{"type": "success", "message": "ok"}]',
      ),
      isNull,
    );
    expect(BookDetailsRemoteDatasource.sendFailureMessage('<html>'), isNull);
  });

  testWidgets('sends only to ticked addresses, never to none', (tester) async {
    EReaderEmailSelection? selection;
    await tester.pumpWidget(
      _app(
        EReaderEmailOptions(
          loadOptions:
              () async => const EReaderSendOptions(
                recipients: [
                  EReaderRecipient(address: 'a@kindle.com'),
                  EReaderRecipient(address: 'b@kindle.com'),
                ],
                formats: [
                  EReaderSendFormat(format: 'Epub', conversion: 0, label: 'E'),
                ],
              ),
          onChanged: (value) => selection = value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(selection!.recipients, ['a@kindle.com', 'b@kindle.com']);

    await tester.tap(find.text('a@kindle.com'));
    await tester.pump();
    expect(selection!.recipients, ['b@kindle.com']);

    await tester.tap(find.text('b@kindle.com'));
    await tester.pump();
    expect(selection, isNull);
  });

  testWidgets('a failed load blocks sending until a retry works', (
    tester,
  ) async {
    EReaderEmailSelection? selection;
    var calls = 0;
    await tester.pumpWidget(
      _app(
        EReaderEmailOptions(
          loadOptions: () async {
            if (calls++ == 0) throw Exception('offline');
            return null;
          },
          onChanged: (value) => selection = value,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(selection, isNull);

    await tester.tap(find.text('Try again'));
    await tester.pumpAndSettle();
    expect(selection, isNotNull);
    expect(selection!.recipients, isNull);
  });
}

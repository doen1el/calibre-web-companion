import 'package:equatable/equatable.dart';
import 'package:html/parser.dart' as html_parser;

class EReaderRecipient extends Equatable {
  final String address;
  final String label;
  final bool preselected;

  const EReaderRecipient({
    required this.address,
    this.label = '',
    this.preselected = true,
  });

  @override
  List<Object?> get props => [address, label, preselected];
}

class EReaderSendFormat extends Equatable {
  final String format;
  final int conversion;
  final String label;

  const EReaderSendFormat({
    required this.format,
    required this.conversion,
    required this.label,
  });

  @override
  List<Object?> get props => [format, conversion, label];
}

/// What the "Send to eReader" dialog of Calibre-Web Automated and NextGen
/// offers for a book. Plain Calibre-Web has no such dialog.
class EReaderSendOptions extends Equatable {
  final List<EReaderRecipient> recipients;
  final List<EReaderSendFormat> formats;

  const EReaderSendOptions({required this.recipients, required this.formats});

  @override
  List<Object?> get props => [recipients, formats];

  static final _labelledAddress = RegExp(r'^([^<>]*?)\s*<([^<>]+)>$');

  /// Returns null when the page has no recipient selection.
  static EReaderSendOptions? fromDetailPage(String html) {
    final document = html_parser.parse(html);
    final recipients = <String, EReaderRecipient>{};
    final formats = <EReaderSendFormat>[];

    void addRecipient(String address, String label, bool preselected) {
      if (address.isEmpty) return;
      recipients.putIfAbsent(
        address.toLowerCase(),
        () => EReaderRecipient(
          address: address,
          label: label == address ? '' : label,
          preselected: preselected,
        ),
      );
    }

    final form = document.querySelector('#emailSelectForm');
    if (form != null) {
      for (final input in form.querySelectorAll(
        'input[name="selected_emails"]',
      )) {
        final address = input.attributes['value']?.trim() ?? '';
        final text =
            (input.parent?.text ?? '').replaceAll(RegExp(r'\s+'), ' ').trim();
        addRecipient(
          address,
          text.replaceAll('($address)', '').replaceAll(address, '').trim(),
          input.attributes.containsKey('checked'),
        );
      }
      for (final option in form.querySelectorAll(
        'select[name="format_selection"] option',
      )) {
        final format = option.attributes['value']?.trim() ?? '';
        if (format.isEmpty) continue;
        formats.add(
          EReaderSendFormat(
            format: format,
            conversion:
                int.tryParse(option.attributes['data-convert'] ?? '') ?? 0,
            label: option.text.replaceAll(RegExp(r'\s+'), ' ').trim(),
          ),
        );
      }
    } else {
      // Accounts without permission for additional addresses get a plain
      // button that carries the configured addresses.
      final button = document.querySelector(
        '#sendToEReaderBtn[data-selected-emails]',
      );
      if (button == null) return null;
      for (final raw in button.attributes['data-selected-emails']!.split(',')) {
        final entry = raw.trim();
        final match = _labelledAddress.firstMatch(entry);
        addRecipient(
          match?.group(2)?.trim() ?? entry,
          match?.group(1)?.trim() ?? '',
          true,
        );
      }
      final format = button.attributes['data-book-format']?.trim() ?? '';
      if (format.isNotEmpty) {
        formats.add(
          EReaderSendFormat(
            format: format,
            conversion:
                int.tryParse(button.attributes['data-convert'] ?? '') ?? 0,
            label: format.toUpperCase(),
          ),
        );
      }
    }

    if (recipients.isEmpty || formats.isEmpty) return null;
    return EReaderSendOptions(
      recipients: recipients.values.toList(),
      formats: formats,
    );
  }
}

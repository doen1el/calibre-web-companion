import 'package:calibre_web_companion/features/book_details/data/models/ereader_send_options.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

class EReaderEmailSelection {
  final String format;
  final int conversion;

  /// Null sends to every address configured on the server.
  final List<String>? recipients;

  const EReaderEmailSelection({
    this.format = 'epub',
    this.conversion = 0,
    this.recipients,
  });
}

/// Reports null through [onChanged] while there is nothing valid to send.
class EReaderEmailOptions extends StatefulWidget {
  final Future<EReaderSendOptions?> Function() loadOptions;
  final ValueChanged<EReaderEmailSelection?> onChanged;

  const EReaderEmailOptions({
    super.key,
    required this.loadOptions,
    required this.onChanged,
  });

  @override
  State<EReaderEmailOptions> createState() => _EReaderEmailOptionsState();
}

class _EReaderEmailOptionsState extends State<EReaderEmailOptions> {
  bool _loading = true;
  bool _failed = false;
  EReaderSendOptions? _options;
  EReaderSendFormat? _format;
  final Set<String> _selected = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final options = await widget.loadOptions();
      if (!mounted) return;
      setState(() {
        _loading = false;
        _options = options;
        _format = options?.formats.first;
        _selected
          ..clear()
          ..addAll([
            for (final recipient in options?.recipients ?? const [])
              if (recipient.preselected) recipient.address,
          ]);
      });
      _report();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  void _retry() {
    setState(() {
      _loading = true;
      _failed = false;
    });
    _load();
  }

  void _report() {
    final options = _options;
    if (options == null) {
      widget.onChanged(const EReaderEmailSelection());
      return;
    }
    if (_selected.isEmpty) {
      widget.onChanged(null);
      return;
    }
    widget.onChanged(
      EReaderEmailSelection(
        format: _format!.format,
        conversion: _format!.conversion,
        recipients: [
          for (final recipient in options.recipients)
            if (_selected.contains(recipient.address)) recipient.address,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    final theme = Theme.of(context);

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    if (_failed) {
      return Column(
        children: [
          Text(
            localizations.eReaderAddressesFailed,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          TextButton.icon(
            onPressed: _retry,
            icon: const Icon(Icons.refresh_rounded),
            label: Text(localizations.tryAgain),
          ),
        ],
      );
    }

    final options = _options;
    if (options == null) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(localizations.eReaderSendsToAllAddresses),
          const SizedBox(height: 12),
          Text(
            localizations.makeSureEmailSettingsAreConfigured,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          localizations.eReaderRecipients,
          style: theme.textTheme.titleSmall,
        ),
        for (final recipient in options.recipients)
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: _selected.contains(recipient.address),
            title: Text(
              recipient.label.isEmpty ? recipient.address : recipient.label,
            ),
            subtitle: recipient.label.isEmpty ? null : Text(recipient.address),
            onChanged: (checked) {
              setState(() {
                if (checked ?? false) {
                  _selected.add(recipient.address);
                } else {
                  _selected.remove(recipient.address);
                }
              });
              _report();
            },
          ),
        if (options.formats.length > 1) ...[
          const SizedBox(height: 12),
          DropdownButtonFormField<EReaderSendFormat>(
            initialValue: _format,
            isExpanded: true,
            decoration: InputDecoration(labelText: localizations.chooseFormat),
            items: [
              for (final format in options.formats)
                DropdownMenuItem(
                  value: format,
                  child: Text(format.label, overflow: TextOverflow.ellipsis),
                ),
            ],
            onChanged: (format) {
              if (format == null) return;
              setState(() => _format = format);
              _report();
            },
          ),
        ],
      ],
    );
  }
}

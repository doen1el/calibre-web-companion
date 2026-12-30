import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';

Future<bool> showRemoveFromDeviceDialog(
  BuildContext context,
  String title,
) async {
  final localizations = AppLocalizations.of(context)!;
  final confirmed = await showDialog<bool>(
    context: context,
    builder:
        (dialogContext) => AlertDialog(
          title: Text(localizations.removeFromDevice),
          content: Text(localizations.removeFromDeviceConfirm(title)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(false),
              child: Text(localizations.cancel),
            ),
            FilledButton(
              onPressed: () => Navigator.of(dialogContext).pop(true),
              child: Text(localizations.remove),
            ),
          ],
        ),
  );
  return confirmed ?? false;
}

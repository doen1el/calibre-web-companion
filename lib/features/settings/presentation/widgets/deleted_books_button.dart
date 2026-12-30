import 'package:calibre_web_companion/core/services/snackbar.dart';
import 'package:calibre_web_companion/features/offline/data/services/local_copy_service.dart';
import 'package:calibre_web_companion/features/sync/data/services/deleted_books_service.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:get_it/get_it.dart';

class DeletedBooksButton extends StatefulWidget {
  const DeletedBooksButton({super.key});

  @override
  State<DeletedBooksButton> createState() => _DeletedBooksButtonState();
}

class _DeletedBooksButtonState extends State<DeletedBooksButton> {
  bool _busy = false;

  Future<void> _run() async {
    final localizations = AppLocalizations.of(context)!;
    setState(() => _busy = true);
    try {
      final result = await GetIt.instance<DeletedBooksService>().find();
      if (!mounted) return;

      if (result.books.isEmpty) {
        context.showSnackBar(
          result.uncheckedCount > 0
              ? localizations.deletedBooksUnchecked(result.uncheckedCount)
              : localizations.noDeletedBooksFound,
          isError: result.uncheckedCount > 0,
        );
        return;
      }

      final selected = await showDialog<Set<String>>(
        context: context,
        builder: (_) => DeletedBooksDialog(result: result),
      );
      if (selected == null || selected.isEmpty) return;

      final localCopies = GetIt.instance<LocalCopyService>();
      var failed = 0;
      for (final uuid in selected) {
        try {
          await localCopies.remove(uuid);
        } catch (_) {
          failed++;
        }
      }
      if (!mounted) return;
      context.showSnackBar(
        failed > 0
            ? localizations.deletedBooksRemoveFailed(failed)
            : localizations.deletedBooksRemoved(selected.length),
        isError: failed > 0,
      );
    } catch (_) {
      if (mounted) {
        context.showSnackBar(
          localizations.deletedBooksCheckFailed,
          isError: true,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!GetIt.instance<DeletedBooksService>().isSupported) {
      return const SizedBox.shrink();
    }

    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: _busy ? null : _run,
          icon:
              _busy
                  ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                  : const Icon(Icons.delete_sweep_outlined),
          label: Text(AppLocalizations.of(context)!.findDeletedBooks),
        ),
      ),
    );
  }
}

class DeletedBooksDialog extends StatefulWidget {
  const DeletedBooksDialog({super.key, required this.result});

  final DeletedBooksResult result;

  @override
  State<DeletedBooksDialog> createState() => _DeletedBooksDialogState();
}

class _DeletedBooksDialogState extends State<DeletedBooksDialog> {
  late final Set<String> _selected = {
    for (final book in widget.result.books)
      if (book.originConfirmed) book.uuid,
  };

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    final books = widget.result.books;
    final unchecked = widget.result.uncheckedCount;

    return AlertDialog(
      title: Text(localizations.deletedBooksTitle),
      content: SizedBox(
        width: double.maxFinite,
        child: ListView(
          shrinkWrap: true,
          children: [
            Text(localizations.deletedBooksDescription),
            if (books.any((book) => !book.originConfirmed)) ...[
              const SizedBox(height: 8),
              Text(localizations.deletedBooksUnknownOrigin),
            ],
            if (unchecked > 0) ...[
              const SizedBox(height: 8),
              Text(localizations.deletedBooksUnchecked(unchecked)),
            ],
            const SizedBox(height: 8),
            for (final book in books)
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _selected.contains(book.uuid),
                title: Text(book.title),
                subtitle: book.authors.isEmpty ? null : Text(book.authors),
                onChanged:
                    (checked) => setState(() {
                      if (checked ?? false) {
                        _selected.add(book.uuid);
                      } else {
                        _selected.remove(book.uuid);
                      }
                    }),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(localizations.cancel),
        ),
        FilledButton(
          onPressed:
              _selected.isEmpty
                  ? null
                  : () => Navigator.of(context).pop(_selected),
          child: Text(localizations.removeFromDevice),
        ),
      ],
    );
  }
}

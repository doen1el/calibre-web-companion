import 'dart:async';

import 'package:calibre_web_companion/core/services/snackbar.dart';
import 'package:calibre_web_companion/core/utils/friendly_error.dart';
import 'package:calibre_web_companion/features/login/data/models/magic_link.dart';
import 'package:calibre_web_companion/features/login/data/repositories/login_repository.dart';
import 'package:calibre_web_companion/l10n/app_localizations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get_it/get_it.dart';
import 'package:url_launcher/url_launcher.dart';

/// Pops `true` once the link was approved in a browser.
class MagicLinkLoginPage extends StatefulWidget {
  final String baseUrl;

  const MagicLinkLoginPage({super.key, required this.baseUrl});

  @override
  State<MagicLinkLoginPage> createState() => _MagicLinkLoginPageState();
}

enum _Phase { starting, waiting, expired, disabled, failed }

class _MagicLinkLoginPageState extends State<MagicLinkLoginPage> {
  static const _pollInterval = Duration(seconds: 3);

  final _repository = GetIt.instance<LoginRepository>();
  _Phase _phase = _Phase.starting;
  MagicLinkTicket? _ticket;
  String? _error;
  Timer? _pollTimer;
  bool _polling = false;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void dispose() {
    _pollTimer?.cancel();
    super.dispose();
  }

  Future<void> _start() async {
    _pollTimer?.cancel();
    setState(() {
      _phase = _Phase.starting;
      _error = null;
    });
    try {
      final ticket = await _repository.startMagicLinkLogin(widget.baseUrl);
      if (!mounted) return;
      setState(() {
        _ticket = ticket;
        _phase = _Phase.waiting;
      });
      _pollTimer = Timer.periodic(_pollInterval, (_) => _poll());
      unawaited(_openInBrowser());
    } on MagicLinkDisabledException {
      if (mounted) setState(() => _phase = _Phase.disabled);
    } catch (e) {
      if (mounted) {
        setState(() {
          _phase = _Phase.failed;
          _error = e.toString();
        });
      }
    }
  }

  Future<void> _poll() async {
    final ticket = _ticket;
    if (_polling || ticket == null) return;
    _polling = true;
    try {
      final status = await _repository.pollMagicLinkLogin(ticket);
      if (!mounted) return;
      switch (status) {
        case MagicLinkStatus.pending:
          break;
        case MagicLinkStatus.approved:
          _pollTimer?.cancel();
          Navigator.of(context).pop(true);
        case MagicLinkStatus.expired:
          _pollTimer?.cancel();
          setState(() => _phase = _Phase.expired);
      }
    } on MagicLinkDisabledException {
      _pollTimer?.cancel();
      if (mounted) setState(() => _phase = _Phase.disabled);
    } catch (_) {
      // A dropped poll is retried on the next tick.
    } finally {
      _polling = false;
    }
  }

  Future<void> _openInBrowser() async {
    final ticket = _ticket;
    if (ticket == null) return;
    await launchUrl(
      Uri.parse(ticket.verifyUrl),
      mode: LaunchMode.externalApplication,
    );
  }

  Future<void> _copyLink(AppLocalizations localizations) async {
    final ticket = _ticket;
    if (ticket == null) return;
    await Clipboard.setData(ClipboardData(text: ticket.verifyUrl));
    if (mounted) context.showSnackBar(localizations.magicLinkCopied);
  }

  @override
  Widget build(BuildContext context) {
    final localizations = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(localizations.magicLinkLogin)),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: switch (_phase) {
            _Phase.starting => const Padding(
              padding: EdgeInsets.only(top: 48),
              child: Center(child: CircularProgressIndicator()),
            ),
            _Phase.waiting => _buildWaiting(context, localizations),
            _Phase.expired => _buildProblem(
              context,
              localizations,
              localizations.magicLinkExpired,
            ),
            _Phase.disabled => _buildProblem(
              context,
              localizations,
              localizations.magicLinkDisabled,
            ),
            _Phase.failed => _buildProblem(
              context,
              localizations,
              _error == null
                  ? localizations.magicLinkExpired
                  : friendlyError(
                    localizations,
                    _error,
                    fallback: localizations.failedToLognIn,
                  ),
            ),
          },
        ),
      ),
    );
  }

  Widget _buildWaiting(BuildContext context, AppLocalizations localizations) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          localizations.magicLinkDescription,
          style: theme.textTheme.bodyLarge,
        ),
        const SizedBox(height: 24),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SelectableText(
              _ticket!.verifyUrl,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: _openInBrowser,
          icon: const Icon(Icons.open_in_browser_rounded),
          label: Text(localizations.magicLinkOpenBrowser),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => _copyLink(localizations),
          icon: const Icon(Icons.copy_rounded),
          label: Text(localizations.magicLinkCopy),
        ),
        const SizedBox(height: 32),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            ),
            const SizedBox(width: 12),
            Flexible(child: Text(localizations.magicLinkWaiting)),
          ],
        ),
      ],
    );
  }

  Widget _buildProblem(
    BuildContext context,
    AppLocalizations localizations,
    String message,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Icon(
          Icons.link_off_rounded,
          size: 48,
          color: Theme.of(context).colorScheme.error,
        ),
        const SizedBox(height: 16),
        Text(
          message,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.bodyLarge,
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _start, child: Text(localizations.tryAgain)),
      ],
    );
  }
}

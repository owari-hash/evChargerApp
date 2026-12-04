import 'package:flutter/material.dart';

import '../content/legal_content.dart';
import '../models/auth_user.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import 'app_toast.dart';

/// Non-dismissible Terms of Service acceptance modal shown to any signed-in
/// driver (new or existing) who has not accepted the current terms version.
class TermsAcceptanceDialog extends StatefulWidget {
  const TermsAcceptanceDialog({super.key, required this.authService});

  final AuthService authService;

  static bool _isShowing = false;

  /// Shows the modal if the current user has not accepted the latest terms.
  /// Returns true when accepted (or no user signed in), false if signed out.
  static Future<bool> ensureAccepted(
    BuildContext context, {
    AuthService? authService,
  }) async {
    final AuthService auth = authService ?? AuthService.instance;
    final AuthUser? user = auth.currentUser.value;
    if (user == null) return false;
    if (user.termsAccepted) return true;
    if (_isShowing) return false;

    _isShowing = true;
    try {
      final bool? accepted = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (BuildContext dialogContext) =>
            TermsAcceptanceDialog(authService: auth),
      );
      return accepted == true || (auth.currentUser.value?.termsAccepted == true);
    } finally {
      _isShowing = false;
    }
  }

  @override
  State<TermsAcceptanceDialog> createState() => _TermsAcceptanceDialogState();
}

class _TermsAcceptanceDialogState extends State<TermsAcceptanceDialog> {
  bool _showFullTerms = false;
  bool _checked = false;
  bool _submitting = false;
  bool _loggingOut = false;

  Future<void> _accept() async {
    if (!_checked || _submitting) return;
    setState(() => _submitting = true);
    try {
      await widget.authService.acceptTerms();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } catch (err) {
      if (!mounted) return;
      AppToast.show(
        context,
        err.toString(),
        kind: ToastKind.error,
      );
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Future<void> _signOut() async {
    if (_loggingOut || _submitting) return;
    setState(() => _loggingOut = true);
    try {
      await widget.authService.signOut();
      if (!mounted) return;
      Navigator.of(context).pop(false);
    } finally {
      if (mounted) setState(() => _loggingOut = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final LegalDocument doc = LegalContent.terms(AppLanguage.mn);

    return PopScope(
      canPop: false,
      child: Dialog(
        backgroundColor: palette.card,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(24),
          side: BorderSide(color: palette.border),
        ),
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: MediaQuery.of(context).size.height * 0.88,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: palette.accent.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Icon(
                        Icons.description_outlined,
                        color: palette.accent,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            kLegalBrand,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: palette.accent,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            kTermsShortTitle,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: palette.ink,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: palette.border),
              Flexible(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: palette.border),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Column(
                          children: <Widget>[
                            for (int i = 0; i < kTermsSummaryRows.length; i++)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  border: i == 0
                                      ? null
                                      : Border(
                                          top: BorderSide(color: palette.border),
                                        ),
                                ),
                                child: Row(
                                  children: <Widget>[
                                    Expanded(
                                      child: Text(
                                        kTermsSummaryRows[i].$1,
                                        style: TextStyle(
                                          fontSize: 13,
                                          color: palette.inkMuted,
                                        ),
                                      ),
                                    ),
                                    Text(
                                      kTermsSummaryRows[i].$2,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w700,
                                        color: palette.ink,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      Text(
                        kTermsSummaryNote,
                        style: TextStyle(
                          fontSize: 12,
                          color: palette.inkMuted,
                        ),
                      ),
                      const SizedBox(height: 12),
                      InkWell(
                        onTap: () =>
                            setState(() => _showFullTerms = !_showFullTerms),
                        borderRadius: BorderRadius.circular(8),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              Text(
                                kTermsReadFullLabel,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: palette.accent,
                                ),
                              ),
                              const SizedBox(width: 4),
                              Icon(
                                _showFullTerms
                                    ? Icons.keyboard_arrow_up_rounded
                                    : Icons.keyboard_arrow_down_rounded,
                                size: 18,
                                color: palette.accent,
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (_showFullTerms) ...<Widget>[
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: palette.bg,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: palette.border),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                doc.title,
                                style: TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w800,
                                  color: palette.ink,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                doc.intro,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  height: 1.5,
                                  color: palette.inkMuted,
                                ),
                              ),
                              const SizedBox(height: 14),
                              for (int i = 0; i < doc.sections.length; i++) ...<Widget>[
                                Text(
                                  '${i + 1}. ${doc.sections[i].heading}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: palette.ink,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                for (final String p in doc.sections[i].paragraphs)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Text(
                                      p,
                                      style: TextStyle(
                                        fontSize: 12.5,
                                        height: 1.5,
                                        color: palette.inkMuted,
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 6),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              Divider(height: 1, color: palette.border),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: <Widget>[
                    InkWell(
                      onTap: () => setState(() => _checked = !_checked),
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 4,
                          vertical: 6,
                        ),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: <Widget>[
                            SizedBox(
                              width: 24,
                              height: 24,
                              child: Checkbox(
                                value: _checked,
                                onChanged: (bool? v) =>
                                    setState(() => _checked = v ?? false),
                                activeColor: palette.accent,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                kTermsCheckboxLabel,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  height: 1.35,
                                  fontWeight: FontWeight.w500,
                                  color: palette.ink,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: _checked && !_submitting ? _accept : null,
                      style: FilledButton.styleFrom(
                        backgroundColor: palette.accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(12),
                        ),
                      ),
                      child: Text(
                        _submitting
                            ? 'Бүртгэж байна...'
                            : kTermsAcceptButtonLabel,
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    const SizedBox(height: 6),
                    TextButton(
                      onPressed: _loggingOut || _submitting ? null : _signOut,
                      child: Text(
                        _loggingOut ? 'Гарч байна...' : 'Бүртгэлээс гарах',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: palette.inkMuted,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

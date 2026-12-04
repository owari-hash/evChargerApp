import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/auth_user.dart';
import '../services/account_service.dart';
import '../services/api_client.dart';
import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import '../utils/app_strings.dart';
import '../widgets/account_widgets.dart';
import '../widgets/guided_step.dart';
import 'contact_screen.dart';
import 'login_register_screen.dart';
import 'security_screen.dart';
import 'sessions_screen.dart';
import 'wallet_screen.dart';

/// The account hub, mirroring `/account` in the kiosk web app: who you are
/// signed in as, your details, your charge tags, and the way through to the
/// wallet, security and history pages.
class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, this.authService, this.accountService});

  final AuthService? authService;
  final AccountService? accountService;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  AuthService get _auth => widget.authService ?? AuthService.instance;
  AccountService get _account =>
      widget.accountService ?? AccountService.instance;

  late final TextEditingController _vehicleBrand = TextEditingController(
    text: _auth.currentUser.value?.vehicleBrand ?? '',
  );
  late final TextEditingController _vehicleModel = TextEditingController(
    text: _auth.currentUser.value?.vehicleModel ?? '',
  );

  bool _savingVehicle = false;

  late final TextEditingController _ebarimtCode = TextEditingController(
    text: _auth.currentUser.value?.ebarimtCustomerNo ?? '',
  );
  bool _savingEbarimt = false;
  bool _findingEbarimt = false;

  /// Inline under the code field: what the lookup found, or why a save failed.
  String? _ebarimtNote;
  bool _ebarimtNoteIsError = false;

  @override
  void dispose() {
    _vehicleBrand.dispose();
    _vehicleModel.dispose();
    _ebarimtCode.dispose();
    super.dispose();
  }

  void _setEbarimtNote(String? note, {bool error = false}) {
    setState(() {
      _ebarimtNote = note;
      _ebarimtNoteIsError = error;
    });
  }

  /// Saves [code] as the e-Barimt customer code; an empty string turns
  /// хялбар бүртгэл off.
  Future<void> _saveEbarimt(String code) async {
    if (_savingEbarimt) return;
    FocusScope.of(context).unfocus();
    if (code.isNotEmpty && !RegExp(r'^\d{8,9}$').hasMatch(code)) {
      _setEbarimtNote(AppStrings.get('acct_ebarimt_invalid'), error: true);
      return;
    }
    setState(() {
      _savingEbarimt = true;
      _ebarimtNote = null;
    });
    try {
      await _account.updateEbarimtCustomerNo(code);
      if (!mounted) return;
      _ebarimtCode.text = code;
      setState(() => _savingEbarimt = false);
      showSnack(
        context,
        AppStrings.get(code.isEmpty ? 'acct_ebarimt_cleared' : 'acct_ebarimt_saved'),
      );
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _savingEbarimt = false);
      _setEbarimtNote(error.message, error: true);
    }
  }

  /// Fills the field from e-Barimt by the driver's own phone number. Does not
  /// save: the driver sees the code first and confirms with Save.
  Future<void> _findEbarimt() async {
    if (_findingEbarimt) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _findingEbarimt = true;
      _ebarimtNote = null;
    });
    try {
      final EbarimtLookup? found = await _account.lookupEbarimtCustomerNo();
      if (!mounted) return;
      setState(() => _findingEbarimt = false);
      final String? code = found?.customerNo;
      if (found == null) {
        _setEbarimtNote(AppStrings.get('acct_ebarimt_not_found'), error: true);
      } else if (code == null) {
        _setEbarimtNote(
          AppStrings.get('acct_ebarimt_masked')
              .replaceAll('{code}', found.masked ?? ''),
        );
      } else {
        _ebarimtCode.text = code;
        _setEbarimtNote(
          AppStrings.get('acct_ebarimt_found').replaceAll('{code}', code),
        );
      }
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _findingEbarimt = false);
      _setEbarimtNote(error.message, error: true);
    }
  }

  Future<void> _saveVehicle() async {
    if (_savingVehicle) return;
    FocusScope.of(context).unfocus();
    setState(() => _savingVehicle = true);

    try {
      await _account.updateVehicle(
        brand: _vehicleBrand.text,
        model: _vehicleModel.text,
      );
      if (!mounted) return;
      setState(() => _savingVehicle = false);
      showSnack(context, AppStrings.get('acct_vehicle_saved'));
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() => _savingVehicle = false);
      showApiSnack(context, error);
    }
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    return ValueListenableBuilder<AuthUser?>(
      valueListenable: _auth.currentUser,
      builder: (BuildContext context, AuthUser? user, Widget? _) {
        // The account tab is where a guest signs in, so it shows the sign-in
        // screen itself rather than an empty pane. Every other tab stays
        // reachable behind it — this is a tab, not a wall.
        if (user == null) {
          return LoginRegisterScreen(
            authService: widget.authService,
            onLoginSuccess: () {},
          );
        }

        return ListView(
          padding: const EdgeInsets.fromLTRB(18, 4, 18, 120),
          children: <Widget>[
            _identityHeader(palette, user),
            const SizedBox(height: 16),
            // Email and phone, and whether each is verified, live on the
            // security page with the actions for them; repeating them here
            // put the same address on screen twice.
            _navCard(palette),
            const SizedBox(height: 12),
            _vehicleCard(palette),
            const SizedBox(height: 12),
            _ebarimtCard(palette, user),
            // The charge tag is the system's own identifier for the driver;
            // it is issued with the account and drivers never need to see it.
          ],
        );
      },
    );
  }

  Widget _identityHeader(AppPalette palette, AuthUser user) {
    return Row(
      children: <Widget>[
        Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: palette.accent.withValues(alpha: 0.15),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: palette.accent.withValues(alpha: 0.35)),
          ),
          child: Text(
            user.displayName.characters.first.toUpperCase(),
            style: TextStyle(
              color: palette.accent,
              fontSize: 22,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              Text(
                user.name.trim().isEmpty ? user.displayName : user.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: palette.ink,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                user.email ?? user.phone ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: palette.inkMuted, fontSize: 12.5),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _navCard(AppPalette palette) {
    return SectionCard(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        children: <Widget>[
          _navRow(
            palette,
            Icons.account_balance_wallet_rounded,
            AppStrings.get('acct_nav_wallet'),
            AppStrings.get('acct_nav_wallet_sub'),
            () => _open(const WalletScreen()),
          ),
          Divider(color: palette.border, height: 1, indent: 60),
          _navRow(
            palette,
            Icons.receipt_long_rounded,
            AppStrings.get('acct_nav_sessions'),
            AppStrings.get('acct_nav_sessions_sub'),
            () => _open(const SessionsScreen()),
          ),
          Divider(color: palette.border, height: 1, indent: 60),
          _navRow(
            palette,
            Icons.shield_rounded,
            AppStrings.get('acct_nav_security'),
            AppStrings.get('acct_nav_security_sub'),
            () => _open(const SecurityScreen()),
          ),
          Divider(color: palette.border, height: 1, indent: 60),
          _navRow(
            palette,
            Icons.headset_mic_rounded,
            'Холбоо барих',
            'Утас, и-мэйл болон сошиал хаяг',
            () => _open(const ContactScreen()),
          ),
          Divider(color: palette.border, height: 1, indent: 60),
          // Replays the home-screen walkthrough. Never tells the server: a
          // replay is not the first run, and it is fine to watch it twice.
          _navRow(
            palette,
            Icons.tips_and_updates_outlined,
            AppStrings.get('guide_replay'),
            AppStrings.get('guide_replay_sub'),
            GuidedStep.trigger,
          ),
        ],
      ),
    );
  }

  void _open(Widget screen) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute<void>(builder: (BuildContext context) => screen));
  }

  Widget _navRow(
    AppPalette palette,
    IconData icon,
    String title,
    String subtitle,
    VoidCallback onTap,
  ) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
        child: Row(
          children: <Widget>[
            Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: palette.accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 19, color: palette.accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: palette.ink,
                      fontSize: 14.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: palette.inkMuted, fontSize: 11.5),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              size: 20,
              color: palette.inkMuted,
            ),
          ],
        ),
      ),
    );
  }

  Widget _vehicleCard(AppPalette palette) {
    return SectionCard(
      title: AppStrings.get('acct_vehicle_title'),
      subtitle: AppStrings.get('acct_vehicle_body'),
      child: Column(
        children: <Widget>[
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Expanded(
                child: AccountField(
                  controller: _vehicleBrand,
                  label: AppStrings.get('acct_vehicle_brand'),
                  icon: Icons.directions_car_filled_rounded,
                  helper: AppStrings.get('acct_vehicle_brand_hint'),
                  enabled: !_savingVehicle,
                  textInputAction: TextInputAction.next,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: AccountField(
                  controller: _vehicleModel,
                  label: AppStrings.get('acct_vehicle_model'),
                  helper: AppStrings.get('acct_vehicle_model_hint'),
                  enabled: !_savingVehicle,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _saveVehicle(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          PrimaryAction(
            label: AppStrings.get('acct_vehicle_save'),
            busy: _savingVehicle,
            onPressed: _saveVehicle,
          ),
        ],
      ),
    );
  }

  Widget _ebarimtCard(AppPalette palette, AuthUser user) {
    final String? saved = user.ebarimtCustomerNo;
    final bool busy = _savingEbarimt || _findingEbarimt;

    return SectionCard(
      title: AppStrings.get('acct_ebarimt_title'),
      subtitle: AppStrings.get('acct_ebarimt_body'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          if (saved != null) ...<Widget>[
            Container(
              padding: const EdgeInsets.fromLTRB(12, 4, 4, 4),
              decoration: BoxDecoration(
                color: AppTheme.sageGreen.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(
                children: <Widget>[
                  const Icon(
                    Icons.verified_rounded,
                    size: 18,
                    color: AppTheme.sageGreen,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      AppStrings.get('acct_ebarimt_active')
                          .replaceAll('{code}', saved),
                      style: TextStyle(
                        color: palette.ink,
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  TextButton(
                    key: const ValueKey<String>('acct-ebarimt-remove'),
                    onPressed: busy ? null : () => _saveEbarimt(''),
                    style: TextButton.styleFrom(
                      foregroundColor: AppTheme.errorRed,
                    ),
                    child: Text(AppStrings.get('acct_ebarimt_remove')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          AccountField(
            key: const ValueKey<String>('acct-ebarimt-code'),
            controller: _ebarimtCode,
            label: AppStrings.get('acct_ebarimt_label'),
            icon: Icons.receipt_long_rounded,
            helper: AppStrings.get('acct_ebarimt_hint'),
            enabled: !busy,
            keyboardType: TextInputType.number,
            inputFormatters: <TextInputFormatter>[
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(9),
            ],
            textInputAction: TextInputAction.done,
            onChanged: (_) {
              if (_ebarimtNote != null) _setEbarimtNote(null);
            },
            onSubmitted: (String v) => _saveEbarimt(v.trim()),
          ),
          const SizedBox(height: 6),
          Text(
            _ebarimtNote ?? AppStrings.get('acct_ebarimt_helper'),
            style: TextStyle(
              fontSize: 12,
              color: _ebarimtNote == null
                  ? palette.inkMuted
                  : (_ebarimtNoteIsError
                        ? AppTheme.errorRed
                        : AppTheme.sageGreen),
              fontWeight: _ebarimtNote == null
                  ? FontWeight.w500
                  : FontWeight.w600,
            ),
          ),
          if (user.phone != null) ...<Widget>[
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                key: const ValueKey<String>('acct-ebarimt-find'),
                onPressed: busy ? null : _findEbarimt,
                icon: _findingEbarimt
                    ? SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: palette.accent,
                        ),
                      )
                    : const Icon(Icons.search_rounded, size: 18),
                label: Text(AppStrings.get('acct_ebarimt_find')),
                style: TextButton.styleFrom(
                  foregroundColor: palette.accent,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
              ),
            ),
          ],
          const SizedBox(height: 8),
          PrimaryAction(
            label: AppStrings.get('acct_ebarimt_save'),
            busy: _savingEbarimt,
            onPressed: () => _saveEbarimt(_ebarimtCode.text.trim()),
          ),
        ],
      ),
    );
  }
}

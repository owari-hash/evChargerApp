import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'models/app_update.dart';
import 'models/auth_user.dart';
import 'models/charging_session.dart';
import 'models/wallet.dart';
import 'screens/account_screen.dart';
import 'screens/home_dashboard_screen.dart';
import 'screens/mongolia_map_screen.dart';

import 'screens/sessions_screen.dart';
import 'screens/trips_stations_screen.dart';
import 'services/announcement_service.dart';
import 'services/announcement_watcher_service.dart';
import 'services/app_update_service.dart';
import 'services/auth_service.dart';
import 'services/sessions_service.dart';
import 'services/stations_service.dart';
import 'services/notifications_store.dart';
import 'services/session_watcher_service.dart';
import 'services/wallet_watcher_service.dart';
import 'utils/money.dart';
import 'widgets/glass.dart';
import 'theme/app_theme.dart';
import 'utils/app_info.dart';
import 'utils/app_strings.dart';
import 'widgets/app_update_dialog.dart';
import 'widgets/announcement_dialog.dart';
import 'widgets/terms_acceptance_dialog.dart';
import 'widgets/assistant_sheet.dart';
import 'widgets/draggable_assistant_button.dart';
import 'widgets/charge_notifications.dart';
import 'widgets/guided_step.dart';
import 'widgets/notifications_sheet.dart';
import 'services/topup_return.dart';
import 'services/connector_link.dart';
import 'widgets/app_toast.dart';

void main() async {
  // The bundle version is read over a platform channel, so the binding has to
  // exist first. It is awaited rather than fired off, because the sign-in
  // footer renders the version on the very first frame.
  WidgetsFlutterBinding.ensureInitialized();
  await AppInfo.load();
  // Catches the bank page's "back to the app" link after a card top-up.
  TopUpReturn.start();
  // A sticker scanned with the phone camera opens the app on that gun.
  ConnectorLink.start();
  runApp(const EvChargerApp());
}

class EvChargerApp extends StatelessWidget {
  const EvChargerApp({super.key, this.authService, this.startupPrompts});

  /// Injectable so tests can run the app against a stubbed driver API.
  final AuthService? authService;

  /// Replaces the cold-start update and announcement prompts. Tests only.
  final Future<void> Function(BuildContext context)? startupPrompts;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeController.mode,
      builder: (BuildContext context, ThemeMode mode, Widget? _) {
        return ValueListenableBuilder<AppLanguage>(
          valueListenable: LanguageController.language,
          builder: (BuildContext context, AppLanguage _, Widget? _) {
            return MaterialApp(
              title: 'Eplug',
              debugShowCheckedModeBanner: false,
              theme: AppTheme.lightTheme,
              darkTheme: AppTheme.darkTheme,
              themeMode: mode,
              home: MainAppFrame(
                authService: authService,
                startupPrompts: startupPrompts,
              ),
            );
          },
        );
      },
    );
  }
}

class MainAppFrame extends StatefulWidget {
  const MainAppFrame({super.key, this.authService, this.startupPrompts});

  final AuthService? authService;

  /// Replaces the cold-start update and announcement prompts. Tests only.
  final Future<void> Function(BuildContext context)? startupPrompts;

  @override
  State<MainAppFrame> createState() => _MainAppFrameState();
}

/// A pop-up held back while the first-run guide is on screen.
class _QueuedBanner {
  const _QueuedBanner({required this.show, this.transactionId});

  final VoidCallback show;

  /// Set for a charge's pop-up, so a finish queued behind its own start
  /// replaces it instead of the driver getting both, stale, afterwards.
  final int? transactionId;
}

class _MainAppFrameState extends State<MainAppFrame>
    with WidgetsBindingObserver {
  /// Per-tab counters behind [EntranceReplay]; see `build`.
  final List<int> _tabEpochs = List<int>.filled(5, 0);
  int? _shownTab;

  AuthService get _auth => widget.authService ?? AuthService.instance;

  /// True until a session saved on a previous launch has been checked, so the
  /// app does not flash the sign-in screen at a driver who is already signed in.
  bool _bootstrapping = true;

  /// Guards the update prompt to one attempt per process.
  bool _updateChecked = false;

  /// 0: Home, 1: Map, 2: Quick Controls, 3: Stations, 4: Account.
  ///
  /// The map is where the app opens, for a guest and a signed-in driver alike:
  /// finding a charger is the reason the app gets opened, and it is the part
  /// that needs no account.
  int _activeTabIndex = _mapTab;

  static const int _homeTab = 0;
  static const int _mapTab = 1;
  static const int _accountTab = 4;

  /// The server's id for this app's walkthrough in `pendingGuides`.
  static const String _appGuide = 'app';

  /// Four steps on the dashboard, the last on the bottom bar.
  static const int _navGuideStep = 4;

  final AppGuideController _guide = AppGuideController(totalSteps: 5);

  /// Whether a driver was signed in at the last auth change, so the guide is
  /// considered on a sign-in and not on every profile update.
  bool _wasSignedIn = false;

  /// False until the cold-start update and announcement prompts are done, so
  /// a sign-in cannot start the guide underneath one of them.
  bool _startupPromptsDone = false;

  bool get _isLoggedIn => _auth.isSignedIn;

  /// Pop-ups waiting for the guide to close.
  final List<_QueuedBanner> _queuedBanners = <_QueuedBanner>[];

  /// When a charge's end was last put in front of the driver — a «Цэнэглэлт
  /// дууслаа» pop-up or the dashboard's receipt. The wallet debit for that
  /// same charge lands a moment later and says nothing new, so it only goes
  /// in the bell.
  DateTime? _chargeEndShownAt;

  /// When the wallet watcher last popped up a charge debit, so a «Цэнэглэлт
  /// дууслаа» right behind it replaces it instead of stacking.
  DateTime? _debitShownAt;

  static const Duration _sameChargeWindow = Duration(minutes: 2);

  /// The newest unseen Мэдээ, waiting for a moment it can be shown in.
  Announcement? _pendingAnnouncement;
  bool _announcementShowing = false;
  Timer? _announcementRetry;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _wasSignedIn = _isLoggedIn;
    _auth.currentUser.addListener(_onAuthChanged);
    _guide.addListener(_onGuideChanged);
    _guide.onFinished = _onGuideFinished;
    GuidedStep.onTriggerGuide = _replayGuide;
    StationsService.instance.targetStation.addListener(_onTargetStationChanged);
    _restoreSession();
    if (_isLoggedIn) _startWatchers();
    ConnectorLink.pending.addListener(_onConnectorLink);
    // The link that cold-started the app may already be waiting.
    WidgetsBinding.instance.addPostFrameCallback((_) => _onConnectorLink());
  }

  /// A sticker link opened the app: straight to that gun's start panel.
  void _onConnectorLink() {
    if (!mounted || ConnectorLink.pending.value == null) return;
    final String? code = ConnectorLink.consume();
    if (code == null) return;
    // Close any sheet or dialog left open, so the scanner is on top.
    Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
    unawaited(showQrScannerSheet(context, initialCode: code));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    ConnectorLink.pending.removeListener(_onConnectorLink);
    _auth.currentUser.removeListener(_onAuthChanged);
    _guide.removeListener(_onGuideChanged);
    StationsService.instance.targetStation.removeListener(
      _onTargetStationChanged,
    );
    _guide.dispose();
    if (GuidedStep.onTriggerGuide == _replayGuide) {
      GuidedStep.onTriggerGuide = null;
    }
    WalletWatcherService.instance.stop();
    SessionWatcherService.instance.stop();
    AnnouncementWatcherService.instance.stop();
    _announcementRetry?.cancel();
    super.dispose();
  }

  void _onTargetStationChanged() {
    if (StationsService.instance.targetStation.value != null && mounted) {
      setState(() {
        _activeTabIndex = _mapTab;
      });
    }
  }

  /// Polling only while the app is in front; coming back checks straight
  /// away, so a charge that finished in the meantime is reported then.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        if (_isLoggedIn) _startWatchers();
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
        WalletWatcherService.instance.stop();
        SessionWatcherService.instance.stop();
        AnnouncementWatcherService.instance.stop();
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
        break;
    }
  }

  /// The bottom-bar step lives here, the rest on the dashboard.
  void _onGuideChanged() {
    if (mounted) setState(() {});
    if (!_guideOnScreen) _flushBanners();
  }

  /// Requested counts too: the dashboard starts it a moment later, and a
  /// pop-up raised in between would sit on top of its first step.
  bool get _guideOnScreen => _guide.isActive || _guide.requested;

  /// Shows [show] now, or once the guide has closed — a SnackBar over the
  /// guide covers the step it is pointing at.
  void _presentBanner(VoidCallback show, {int? transactionId}) {
    if (!_guideOnScreen) {
      show();
      return;
    }
    if (transactionId != null) {
      _queuedBanners.removeWhere(
        (_QueuedBanner b) => b.transactionId == transactionId,
      );
    }
    _queuedBanners.add(_QueuedBanner(show: show, transactionId: transactionId));
  }

  void _flushBanners() {
    if (_queuedBanners.isEmpty || !mounted) return;
    final List<_QueuedBanner> queued = List<_QueuedBanner>.of(_queuedBanners);
    _queuedBanners.clear();
    // ScaffoldMessenger shows them one after another.
    for (final _QueuedBanner banner in queued) {
      banner.show();
    }
  }

  /// Shows the walkthrough to a driver the server still lists it for — a new
  /// account. Runs after a launch with a saved session and after a sign-in or
  /// sign-up; a guest never gets here.
  void _maybeStartGuide() {
    if (!mounted || !_isLoggedIn) return;
    if (_auth.shouldShowGuide(_appGuide)) {
      _startGuide(replay: false);
    } else {
      // A "done" that failed offline earlier gets another go.
      unawaited(_auth.retryGuideDone(_appGuide));
    }
  }

  /// From «Аппын заавар үзэх»: ignores the server flag and never writes it.
  void _replayGuide() {
    if (!mounted || !_isLoggedIn) return;
    _startGuide(replay: true);
  }

  /// The steps point at the dashboard, so go there first. The dashboard
  /// starts the guide itself once its first load is in and nothing modal is
  /// on top of it.
  void _startGuide({required bool replay}) {
    setState(() => _activeTabIndex = _homeTab);
    _guide.request(replay: replay);
  }

  /// Ticked «Дахиж харахгүй», or went through to «Ойлголоо»: the server is
  /// told, so it never shows again. A plain skip only hides it until the next
  /// launch or sign-in.
  void _onGuideFinished({required bool markDone}) {
    if (markDone) {
      unawaited(_auth.markGuideDone(_appGuide));
    } else {
      _auth.dismissGuideForSession(_appGuide);
    }
  }

  /// Wallet and charge watchers, and the bell's history, for whoever is
  /// signed in now. Safe to call on every auth change and every resume.
  void _startWatchers() {
    final String? userId = _auth.currentUser.value?.id;
    if (userId == null) return;
    NotificationsStore.instance.onLiveEvent = _onLiveEvent;
    unawaited(NotificationsStore.instance.setUser(userId));
    WalletWatcherService.instance.start(
      userId: userId,
      onNewEntry: _onWalletEntry,
    );
    SessionWatcherService.instance.start(
      userId: userId,
      onEvent: _onSessionEvent,
    );
    AnnouncementWatcherService.instance.start(
      userId: userId,
      accountCreatedAt: _auth.currentUser.value?.createdAt,
      onNew: _onAnnouncements,
    );
  }

  /// Signed out: nothing of this driver's may show for the next one.
  void _stopWatchersForSignOut() {
    WalletWatcherService.instance.signOut();
    SessionWatcherService.instance.signOut();
    AnnouncementWatcherService.instance.signOut();
    unawaited(NotificationsStore.instance.setUser(null));
    _queuedBanners.clear();
    _pendingAnnouncement = null;
    _announcementRetry?.cancel();
    _chargeEndShownAt = null;
    _debitShownAt = null;
  }

  /// A live event from the notification socket. The server sends every
  /// station's events to every app, so only this driver's wallet and charges
  /// are acted on; the watchers then read the real state from the API.
  void _onLiveEvent(String event, Map<String, dynamic> data) {
    final AuthUser? user = _auth.currentUser.value;
    if (user == null) return;
    switch (event) {
      case 'wallet.credited':
      case 'wallet.debited':
        if (data['ownerType'] == 'USER' &&
            data['ownerId']?.toString() == user.id) {
          unawaited(WalletWatcherService.instance.checkNow());
        }
      case 'transaction.started':
      case 'transaction.stopped':
        final Object? idTag = data['idTag'];
        // Tags are not always in the profile (one is made on the first
        // start), so without them any charge is worth one quick look.
        if (user.idTags.isEmpty || user.idTags.contains(idTag)) {
          unawaited(SessionWatcherService.instance.checkNow());
        }
    }
  }

  bool _within(DateTime? at, Duration window) =>
      at != null && DateTime.now().difference(at) <= window;

  void _onWalletEntry(WalletEntry entry) {
    final String label = _walletEntryLabel(entry);
    final String amount =
        '${entry.isCredit ? '+' : ''}${formatMntLeading(entry.amount.toDouble())}';
    unawaited(
      NotificationsStore.instance.add(
        kind: NotificationKind.wallet,
        title: label,
        body: amount,
      ),
    );
    if (!mounted) return;
    final bool isChargeDebit = entry.type == WalletEntryType.charge;
    // The charge's own pop-up or receipt already gave the cost.
    if (isChargeDebit && _within(_chargeEndShownAt, _sameChargeWindow)) return;
    _presentBanner(() {
      if (!mounted) return;
      if (isChargeDebit) _debitShownAt = DateTime.now();
      AppToast.show(
        context,
        amount,
        title: label,
        kind: entry.isCredit ? ToastKind.success : ToastKind.info,
      );
    });
  }

  void _onSessionEvent(SessionEvent event) {
    final ({String title, String body}) text = chargeNotificationText(event);
    unawaited(
      NotificationsStore.instance.add(
        kind: chargeNotificationKind(event),
        title: text.title,
        body: text.body,
        transactionId: event.session.transactionId,
      ),
    );
    final bool stopped = event.type == SessionEventType.stopped;
    if (stopped) _chargeEndShownAt = DateTime.now();
    // The QR flow's own snackbar or the dashboard's receipt already said so.
    if (event.confirmedInApp || !mounted) return;
    _presentBanner(() {
      if (!mounted) return;
      final ScaffoldMessengerState messenger = ScaffoldMessenger.of(context);
      if (stopped && _within(_debitShownAt, _sameChargeWindow)) {
        // Replaces the debit pop-up for the same charge: this one says more.
        messenger.hideCurrentSnackBar();
        _debitShownAt = null;
      }
      messenger.showSnackBar(
        chargeSnackBar(
          context,
          event,
          onView: () => _openCharge(chargeNotificationKind(event)),
        ),
      );
    }, transactionId: event.session.transactionId);
  }

  /// New Мэдээ, newest first. All of them go in the bell; the newest is put
  /// in front of the driver — after the cold-start prompts, never under the
  /// guide, and never over a sheet, dialog or page they are busy in.
  void _onAnnouncements(List<Announcement> fresh) {
    for (final Announcement a in fresh.reversed) {
      unawaited(
        NotificationsStore.instance.add(
          kind: NotificationKind.announcement,
          title: a.title,
          body: a.body,
          imageUrl: a.imageUrl,
          // Shown with when it was published, not when this phone saw it;
          // the key matches the website's, so it is filed once.
          at: a.createdAt,
          dedupeKey: 'announcement:${a.id}',
        ),
      );
    }
    _pendingAnnouncement = fresh.first;
    if (_startupPromptsDone) {
      _presentBanner(() => unawaited(_showPendingAnnouncement()));
    }
  }

  Future<void> _showPendingAnnouncement() async {
    final Announcement? announcement = _pendingAnnouncement;
    if (announcement == null || !mounted || _announcementShowing) return;
    final ModalRoute<dynamic>? route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) {
      _announcementRetry?.cancel();
      _announcementRetry = Timer(
        const Duration(seconds: 2),
        () => _presentBanner(() => unawaited(_showPendingAnnouncement())),
      );
      return;
    }
    _pendingAnnouncement = null;
    _announcementShowing = true;
    try {
      await showAnnouncementDialog(
        context,
        title: announcement.title,
        body: announcement.body,
        imageUrl: announcement.imageUrl,
      );
    } finally {
      _announcementShowing = false;
    }
  }

  /// A charge in progress is on the dashboard; a finished one is in the
  /// history, with its receipt. An announcement opens in full.
  void _openNotification(AppNotification item) {
    if (!mounted) return;
    if (item.kind == NotificationKind.announcement) {
      unawaited(
        showAnnouncementDialog(
          context,
          title: item.title,
          body: item.body,
          imageUrl: item.imageUrl,
        ),
      );
      return;
    }
    _openCharge(item.kind);
  }

  void _openCharge(NotificationKind kind) {
    if (!mounted) return;
    if (kind == NotificationKind.chargeStarted) {
      setState(() => _activeTabIndex = _homeTab);
    } else if (kind == NotificationKind.chargeStopped) {
      Navigator.of(
        context,
      ).push(MaterialPageRoute<void>(builder: (_) => const SessionsScreen()));
    }
  }

  String _walletEntryLabel(WalletEntry entry) {
    switch (entry.type) {
      case WalletEntryType.topUp:
        return AppStrings.get('wallet_entry_topup');
      case WalletEntryType.charge:
        return AppStrings.get('wallet_entry_charge');
      case WalletEntryType.refund:
        return AppStrings.get('wallet_entry_refund');
      case WalletEntryType.adjustment:
        return AppStrings.get('wallet_entry_adjustment');
      case WalletEntryType.bonus:
        return AppStrings.get('wallet_entry_bonus');
    }
  }

  Future<void> _restoreSession() async {
    await _auth.restoreSession();
    if (mounted) {
      setState(() {
        _bootstrapping = false;
        _activeTabIndex = _mapTab;
      });
      // After the splash, never during it: a dialog raised over the boot screen
      // has no Scaffold to anchor its snackbar, and a forced update shown before
      // the app has drawn looks like a crash.
      //
      // One prompt at a time, each waiting for the last to be dismissed:
      // update, then announcement, then the guide. A forced update is never
      // dismissed, so nothing is stacked on top of it.
      final Future<void> Function(BuildContext)? prompts =
          widget.startupPrompts;
      if (prompts != null) {
        await prompts(context);
      } else {
        await _checkForUpdate();
        if (_isLoggedIn && mounted) {
          await _ensureTermsAccepted();
        }
        if (_isLoggedIn && mounted) {
          await AnnouncementWatcherService.instance.checkNow();
          await _showPendingAnnouncement();
        }
      }
      if (!mounted) return;
      _startupPromptsDone = true;
      _maybeStartGuide();
    }
  }

  /// Cold start only.
  ///
  /// There is deliberately no polling and no re-check when the app returns from
  /// the background. A driver who has the app open is usually in the middle of
  /// something — plugging in, paying, watching a charge — and a modal thrown
  /// over that, a forced one above all, can leave a session running that they
  /// can no longer stop. Being one launch late with an update is cheap; an
  /// interrupted charge is not.
  ///
  /// Failure is silent by design — see AppUpdateService.
  Future<void> _checkForUpdate() async {
    if (_updateChecked) return;
    _updateChecked = true;

    final AppUpdateInfo? pending = await AppUpdateService.instance
        .pendingPrompt();
    if (pending == null || !mounted) return;

    // Even on a cold start the driver may have left a charge running. Stay out
    // of the way and ask again next launch.
    if (await _hasLiveChargingSession()) return;
    if (!mounted) return;

    await AppUpdateDialog.show(context, pending);
  }

  Future<void> _ensureTermsAccepted() async {
    if (!mounted || !_isLoggedIn) return;
    if (_auth.currentUser.value?.termsAccepted == true) return;
    await TermsAcceptanceDialog.ensureAccepted(context, authService: _auth);
  }

  /// True when a charge is running on this account right now.
  ///
  /// Errs towards "yes": if the answer cannot be established the prompt is
  /// skipped, because wrongly suppressing an update costs one launch while
  /// wrongly covering the stop button can cost a driver money.
  Future<bool> _hasLiveChargingSession() async {
    if (!_auth.isSignedIn) return false;
    try {
      final List<ChargingSession> recent = await SessionsService.instance.list(
        limit: 5,
      );
      return recent.any((ChargingSession session) => session.isActive);
    } catch (_) {
      return true;
    }
  }

  /// Signing in from a gated action swaps the tabs from their guest state to
  /// the real thing, so the frame rebuilds whenever the session changes.
  void _onAuthChanged() {
    if (!mounted) return;
    final bool justSignedIn = _isLoggedIn && !_wasSignedIn;
    _wasSignedIn = _isLoggedIn;
    if (_isLoggedIn) {
      _startWatchers();
    } else {
      _stopWatchersForSignOut();
      _guide.cancel();
    }
    setState(() {
      // Signing in on the account tab lands the driver back on the map rather
      // than leaving them looking at the profile form they just filled in.
      // A sign-in raised over a gated action is left alone: that one resumes
      // whatever the driver was already doing.
      if (_isLoggedIn && _activeTabIndex == _accountTab) {
        _activeTabIndex = _mapTab;
      }
    });
    // A saved-session launch is handled once the startup prompts are done.
    if (justSignedIn && _startupPromptsDone) {
      if (_auth.currentUser.value?.termsAccepted == false) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          if (!mounted) return;
          await _ensureTermsAccepted();
          if (mounted) _maybeStartGuide();
        });
      } else {
        _maybeStartGuide();
      }
    }
  }

  /// The camera scanner itself. This used to open the stations list in a
  /// sheet, one more tap away from the camera.
  void _openQrScannerModal(BuildContext context) {
    unawaited(showQrScannerSheet(context));
  }

  void _toggleTheme() {
    ThemeController.toggle();
    setState(() {});
  }

  /// Logging out throws away the session, so make the user mean it.
  Future<void> _confirmLogout() async {
    final bool? shouldLogOut = await showDialog<bool>(
      context: context,
      builder: (BuildContext dialogContext) {
        return AlertDialog(
          title: Text(AppStrings.get('logout_title')),
          content: Text(AppStrings.get('logout_body')),
          actionsPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          actions: <Widget>[
            // Only the destructive choice is red; backing out stays neutral.
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              style: TextButton.styleFrom(
                foregroundColor: dialogContext.palette.ink,
                backgroundColor: dialogContext.palette.ink.withValues(
                  alpha: 0.07,
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(AppStrings.get('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              style: FilledButton.styleFrom(
                backgroundColor: AppTheme.errorRed,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
              ),
              child: Text(AppStrings.get('logout')),
            ),
          ],
        );
      },
    );

    if (shouldLogOut != true) return;

    await _auth.signOut();
    if (mounted) setState(() => _activeTabIndex = _mapTab);
  }

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    if (_bootstrapping) return const _BootSplash();

    // A tab coming into view replays its screen's entrance animations.
    if (_activeTabIndex != _shownTab) {
      _shownTab = _activeTabIndex;
      _tabEpochs[_activeTabIndex]++;
    }

    // No sign-in wall. Every tab is reachable signed out; the ones that show a
    // driver's own vehicle, money or history say so and offer to sign them in.
    // App Store guideline 5.1.1(v): an app may not require an account to reach
    // features that are not account based, and finding a charger is not.
    final List<Widget> pages = [
      HomeDashboardScreen(
        authService: widget.authService,
        guide: _guide,
        onScanQr: () => _openQrScannerModal(context),
        onFindCharger: () => setState(() => _activeTabIndex = _mapTab),
        onAddVehicle: () => setState(() => _activeTabIndex = _accountTab),
      ),
      MongoliaMapScreen(onOpenQrScanner: () => _openQrScannerModal(context)),
      // Tab 2 is the QR scanner action — it opens a modal, so this
      // placeholder is never shown.
      const SizedBox.shrink(),
      TripsStationsScreen(),
      AccountScreen(authService: widget.authService),
    ];

    return Scaffold(
      backgroundColor: palette.bg,

      // Clean Top Header App Bar
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(64),
        child: Container(
          color: palette.bg,
          padding: EdgeInsets.only(
            top: MediaQuery.of(context).padding.top + 6,
            left: 20,
            right: 16,
            bottom: 6,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.asset(
                  'assets/images/ev logo.png',
                  width: 30,
                  height: 30,
                  fit: BoxFit.cover,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Eplug',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 19,
                    fontWeight: FontWeight.w900,
                    color: palette.ink,
                    letterSpacing: -0.4,
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Language, then theme, then logout.
              _LanguageAction(onChanged: () => setState(() {})),
              const SizedBox(width: 8),
              _AppBarAction(
                icon: ThemeController.isDark
                    ? Icons.light_mode_rounded
                    : Icons.dark_mode_rounded,
                tooltip: ThemeController.isDark
                    ? AppStrings.get('light_mode')
                    : AppStrings.get('dark'),
                onPressed: _toggleTheme,
              ),
              if (_isLoggedIn) ...[
                const SizedBox(width: 8),
                _NotificationBellAction(
                  onOpen: () => showNotificationsSheet(
                    context,
                    onOpen: _openNotification,
                  ),
                ),
                const SizedBox(width: 10),
                _AppBarAction(
                  icon: Icons.logout_rounded,
                  tooltip: AppStrings.get('logout'),
                  onPressed: _confirmLogout,
                ),
              ],
            ],
          ),
        ),
      ),

      body: Stack(
        children: <Widget>[
          IndexedStack(
            index: _activeTabIndex,
            children: <Widget>[
              for (int i = 0; i < pages.length; i++)
                EntranceReplay(epoch: _tabEpochs[i], child: pages[i]),
            ],
          ),
          // A button the driver can drag aside: as a fixed FAB it covered the
          // map's own controls. Hidden while the guide runs, which points at
          // the very sections it would sit over.
          if (!_guide.isActive)
            Positioned.fill(
              child: DraggableAssistantButton(
                tooltip: AppStrings.get('assistant_label'),
                onPressed: () =>
                    showAssistantSheet(context, page: _currentTabLabel()),
              ),
            ),
        ],
      ),

      // Floating Bottom Navigation Bar (Full rounded with space on all sides)
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.only(
            left: 20,
            right: 20,
            bottom: 8,
            top: 4,
          ),
          child: GuidedStep.of(
            guide: _guide,
            stepIndex: _navGuideStep,
            tag: AppStrings.get('guide_nav_tag'),
            title: AppStrings.get('guide_nav_title'),
            description: AppStrings.get('guide_nav_body'),
            icon: Icons.map_rounded,
            tipBelow: false,
            borderRadius: 36,
            child: _buildBottomNavBar(palette),
          ),
        ),
      ),
    );
  }

  /// The floating pill of five tabs, as frosted glass so the screen's soft
  /// background light shows through — the same look as the cards above it.
  Widget _buildBottomNavBar(AppPalette palette) {
    final bool isDark = ThemeController.isDark;
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(38),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: isDark
                ? Colors.black.withValues(alpha: 0.45)
                : const Color(0xFF10281C).withValues(alpha: 0.14),
            blurRadius: 30,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(38),
        // A light blur: this bar sits over the map, so it is redrawn on
        // every pan frame and a large sigma made that visibly slower.
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
          child: Container(
            height: 74,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(38),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? <Color>[
                        const Color(0xFF15281F).withValues(alpha: 0.86),
                        const Color(0xFF0A1712).withValues(alpha: 0.78),
                      ]
                    : <Color>[
                        Colors.white.withValues(alpha: 0.86),
                        Colors.white.withValues(alpha: 0.70),
                      ],
              ),
              border: Border.all(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.10)
                    : Colors.white.withValues(alpha: 0.9),
              ),
            ),
            padding: const EdgeInsets.all(6),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _buildBottomNavItem(
                  0,
                  Icons.home_rounded,
                  AppStrings.get('home'),
                ),
                _buildBottomNavItem(
                  1,
                  Icons.map_rounded,
                  AppStrings.get('map'),
                ),
                _buildBottomNavItem(2, Icons.qr_code_scanner_rounded, 'QR'),
                _buildBottomNavItem(
                  3,
                  Icons.ev_station_rounded,
                  AppStrings.get('nav_stations'),
                ),
                _buildBottomNavItem(
                  4,
                  Icons.person_rounded,
                  AppStrings.get('nav_account'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// The active tab's own label, so the assistant's system prompt can stay
  /// relevant to whatever the driver is actually looking at.
  String _currentTabLabel() {
    const keys = ['home', 'map', 'control', 'nav_stations', 'nav_account'];
    final key = keys[_activeTabIndex.clamp(0, keys.length - 1)];
    return AppStrings.get(key);
  }

  Widget _buildBottomNavItem(int index, IconData icon, String label) {
    final bool isSelected = _activeTabIndex == index;
    final AppPalette palette = context.palette;

    // Equal flex for every tab: an uneven split (extra width for whichever
    // tab is selected) shifted the whole bar's visual weight left or right
    // depending on which end was active, so it never looked centered.
    return Expanded(
      // Keyed so tests can address a tab without matching an icon that also
      // appears inside the tab's own content.
      key: ValueKey<String>('nav-tab-$index'),
      child: GestureDetector(
        onTap: () {
          if (index == 2) {
            _openQrScannerModal(context);
          } else {
            setState(() => _activeTabIndex = index);
          }
        },
        behavior: HitTestBehavior.opaque,
        // Icon over label on every tab; the selected one sits in a lighter
        // glass capsule with a lit rim, like an iOS tab bar.
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 320),
          curve: Curves.easeOutCubic,
          margin: const EdgeInsets.symmetric(horizontal: 1),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(32),
            gradient: isSelected
                ? LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: ThemeController.isDark
                        ? <Color>[
                            Colors.white.withValues(alpha: 0.16),
                            Colors.white.withValues(alpha: 0.06),
                          ]
                        : <Color>[Colors.white, const Color(0xFFEFFDF5)],
                  )
                : null,
            border: Border.all(
              color: isSelected
                  ? (ThemeController.isDark
                        ? Colors.white.withValues(alpha: 0.22)
                        : const Color(0xFF10B981).withValues(alpha: 0.28))
                  : Colors.transparent,
            ),
            boxShadow: isSelected
                ? <BoxShadow>[
                    BoxShadow(
                      color: ThemeController.isDark
                          ? Colors.black.withValues(alpha: 0.35)
                          : Colors.black.withValues(alpha: 0.08),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AnimatedScale(
                scale: isSelected ? 1.08 : 1,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutBack,
                child: Icon(
                  icon,
                  size: 24,
                  color: isSelected
                      ? (ThemeController.isDark ? Colors.white : palette.accent)
                      : palette.inkMuted,
                ),
              ),
              const SizedBox(height: 3),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    softWrap: false,
                    style: TextStyle(
                      color: isSelected ? palette.ink : palette.inkMuted,
                      fontSize: 11.5,
                      fontWeight: isSelected
                          ? FontWeight.w700
                          : FontWeight.w500,
                      letterSpacing: -0.1,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// MN | EN switch for the app bar.
class _LanguageAction extends StatelessWidget {
  const _LanguageAction({required this.onChanged});

  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;
    final bool isMn = AppStrings.currentLanguage == AppLanguage.mn;

    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: palette.card,
        borderRadius: BorderRadius.circular(19),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          _segment(context, AppLanguage.mn, isMn),
          _segment(context, AppLanguage.en, !isMn),
        ],
      ),
    );
  }

  Widget _segment(BuildContext context, AppLanguage lang, bool active) {
    final AppPalette palette = context.palette;
    return Semantics(
      button: true,
      selected: active,
      label: lang.label,
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          LanguageController.set(lang);
          onChanged();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: active ? palette.panel : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          // The inactive flag is dimmed rather than greyed out: an emoji
          // carries its own colour, so opacity is the only lever.
          child: Opacity(
            opacity: active ? 1.0 : 0.45,
            child: Text(lang.flag, style: const TextStyle(fontSize: 17)),
          ),
        ),
      ),
    );
  }
}

/// Circular action button used in the app bar.
class _AppBarAction extends StatelessWidget {
  const _AppBarAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    return Container(
      decoration: BoxDecoration(
        color: palette.card,
        shape: BoxShape.circle,
        border: Border.all(color: palette.border),
      ),
      child: IconButton(
        icon: Icon(icon, color: palette.ink, size: 20),
        onPressed: onPressed,
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

/// The bell in the app bar: wallet changes, announcements and charges
/// starting or finishing that the driver has already seen once as a SnackBar
/// or a modal, kept here so they can find them again — same role as the
/// kiosk website's bell.
class _NotificationBellAction extends StatelessWidget {
  const _NotificationBellAction({required this.onOpen});

  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final AppPalette palette = context.palette;

    return ValueListenableBuilder<int>(
      valueListenable: NotificationsStore.instance.unread,
      builder: (context, unread, _) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                color: palette.card,
                shape: BoxShape.circle,
                border: Border.all(color: palette.border),
              ),
              child: IconButton(
                icon: Icon(
                  Icons.notifications_rounded,
                  color: palette.ink,
                  size: 20,
                ),
                onPressed: onOpen,
                tooltip: AppStrings.get('notifications_label'),
                visualDensity: VisualDensity.compact,
              ),
            ),
            if (unread > 0)
              Positioned(
                right: 2,
                top: 2,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 4,
                    vertical: 1,
                  ),
                  decoration: const BoxDecoration(
                    color: Colors.red,
                    shape: BoxShape.circle,
                  ),
                  constraints: const BoxConstraints(
                    minWidth: 16,
                    minHeight: 16,
                  ),
                  child: Text(
                    unread > 9 ? '9+' : '$unread',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Shown for the moment it takes to check for a saved session.
///
/// Opens on the cream of `LaunchScreen.storyboard`, so the hand-off from the
/// native launch screen is seamless, then fades into a night scene: the Eplug
/// mark in a glowing glass bubble over streaks of light, a wordmark and a
/// loading bar. Plays once (finite, so tests that pump until settled finish).
class _BootSplash extends StatefulWidget {
  const _BootSplash();

  /// Matches the `backgroundColor` of `LaunchScreen.storyboard`.
  static const Color launchBackground = Color(0xFFFAF8F4);

  @override
  State<_BootSplash> createState() => _BootSplashState();
}

class _BootSplashState extends State<_BootSplash>
    with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  )..forward();

  static const Color _night = Color(0xFF020A07);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  double _phase(double from, double to, [Curve curve = Curves.easeOutCubic]) =>
      curve.transform(((_c.value - from) / (to - from)).clamp(0.0, 1.0));

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _c,
      builder: (BuildContext context, Widget? _) {
        final double scene = _phase(0, 0.3, Curves.easeInOut);
        final double bubble = _phase(0.12, 0.55, Curves.easeOutBack);
        final double words = _phase(0.4, 0.75);
        final double bar = _phase(0.45, 1, Curves.easeInOutCubic);

        return ColoredBox(
          color: Color.lerp(_BootSplash.launchBackground, _night, scene)!,
          child: Stack(
            fit: StackFit.expand,
            children: <Widget>[
              // Night glow and light streaks — Eplug's emerald, not Waze blue.
              Opacity(opacity: scene, child: const _SplashBackdrop()),
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Transform.scale(
                      scale: 0.6 + 0.4 * bubble,
                      child: Opacity(
                        opacity: bubble.clamp(0.0, 1.0),
                        child: GlassBubble(
                          size: 172,
                          glow: 0.6 + 0.4 * bubble,
                          child: ClipOval(
                            child: Image.asset(
                              'assets/images/logo.png',
                              width: 104,
                              height: 104,
                              fit: BoxFit.cover,
                              filterQuality: FilterQuality.medium,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 34),
                    Opacity(
                      opacity: words,
                      child: Transform.translate(
                        offset: Offset(0, 12 * (1 - words)),
                        child: Column(
                          children: <Widget>[
                            const Text(
                              'eplug',
                              style: TextStyle(
                                fontSize: 52,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -2,
                                color: Colors.white,
                                height: 1,
                              ),
                            ),
                            const SizedBox(height: 10),
                            Text(
                              AppStrings.get('splash_tagline'),
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w500,
                                color: Colors.white.withValues(alpha: 0.82),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Loading bar with a glowing head, then its caption.
              Positioned(
                left: 0,
                right: 0,
                bottom: MediaQuery.of(context).padding.bottom + 70,
                child: Opacity(
                  opacity: words,
                  child: Column(
                    children: <Widget>[
                      SizedBox(
                        width: 200,
                        height: 6,
                        child: Stack(
                          children: <Widget>[
                            Container(
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.10),
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                            FractionallySizedBox(
                              widthFactor: 0.08 + 0.92 * bar,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(3),
                                  gradient: const LinearGradient(
                                    colors: <Color>[
                                      Color(0xFF047857),
                                      Color(0xFF34D399),
                                    ],
                                  ),
                                  boxShadow: <BoxShadow>[
                                    BoxShadow(
                                      color: GlassTones.mint.withValues(
                                        alpha: 0.7,
                                      ),
                                      blurRadius: 10,
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        AppStrings.get('splash_loading'),
                        style: TextStyle(
                          fontSize: 13.5,
                          color: Colors.white.withValues(alpha: 0.75),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Emerald glow from above and horizontal streaks of light at the horizon,
/// like headlights on a wet road at night.
class _SplashBackdrop extends StatelessWidget {
  const _SplashBackdrop();

  @override
  Widget build(BuildContext context) {
    final Size size = MediaQuery.of(context).size;
    final double horizon = size.height * 0.5;

    Widget streak(
      double top,
      double left,
      double width,
      Color color,
      double alpha,
    ) {
      return Positioned(
        top: top,
        left: left,
        child: Container(
          width: width,
          height: 2.5,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            gradient: LinearGradient(
              colors: <Color>[
                color.withValues(alpha: 0),
                color.withValues(alpha: alpha),
                color.withValues(alpha: 0),
              ],
            ),
            boxShadow: <BoxShadow>[
              BoxShadow(
                color: color.withValues(alpha: alpha * 0.8),
                blurRadius: 8,
              ),
            ],
          ),
        ),
      );
    }

    return Stack(
      children: <Widget>[
        Positioned.fill(
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0, -0.35),
                radius: 1.1,
                colors: <Color>[
                  const Color(0xFF0D3B2C).withValues(alpha: 0.9),
                  const Color(0xFF020A07).withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        // Reflection band under the horizon.
        Positioned(
          top: horizon + 20,
          left: 0,
          right: 0,
          height: 160,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: <Color>[
                  GlassTones.emerald.withValues(alpha: 0.16),
                  GlassTones.emerald.withValues(alpha: 0),
                ],
              ),
            ),
          ),
        ),
        streak(horizon + 18, -40, size.width * 0.55, GlassTones.mint, 0.9),
        streak(
          horizon + 30,
          size.width * 0.5,
          size.width * 0.6,
          const Color(0xFF22D3EE),
          0.7,
        ),
        streak(horizon + 44, -20, size.width * 0.4, GlassTones.emerald, 0.6),
        streak(
          horizon + 56,
          size.width * 0.35,
          size.width * 0.7,
          const Color(0xFFF87171),
          0.45,
        ),
        streak(
          horizon + 72,
          size.width * 0.1,
          size.width * 0.5,
          GlassTones.mint,
          0.35,
        ),
      ],
    );
  }
}

import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:app_settings/app_settings.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../../services/firebase_service.dart';
import '../../services/notification_service.dart';
import '../../services/sound_service.dart';
import '../../widgets/eco_animations.dart';
import '../../widgets/ui.dart';
import '../../core/theme.dart' show wasteIcon, getRank;
import '../../widgets/notification_prompt.dart';
import 'scan_errors.dart';

/// Scanner accents sit on the camera image, so they use the bright brand yellow in both themes.
const _kScanAccent = AppPalette.sun;

/// Shared points mapping — single source of truth in this file.

/// The scan frame: a square of 65 % of the width, but no taller than 42 % of the screen and no bigger than
/// 320 dp, centred a little above the middle so the status card at the bottom never covers it (small phones)
/// and a tablet does not get a giant frame.
Rect scanWindowRect(Size area) {
  final side = [area.width * 0.65, area.height * 0.42, 320.0].reduce(math.min);
  return Rect.fromCenter(center: Offset(area.width / 2, area.height * 0.42), width: side, height: side);
}

class QRScannerScreen extends StatefulWidget {
  final String userId;
  final String username;
  /// Lifetime points before this scan, to celebrate a rank-up (display only).
  final int lifetimeBefore;
  /// Spendable balance before this scan, for the success screen's counter (display only).
  final int pointsBefore;
  /// Long-pressing the Scan button opens the scanner with the flashlight already on.
  final bool startWithTorch;
  /// Claims the code and credits the points; replaced in tests.
  final Future<ScanClaim> Function(String token, String userId) claim;
  const QRScannerScreen({super.key, required this.userId, required this.username, this.lifetimeBefore = 0,
      this.pointsBefore = 0, this.startWithTorch = false, this.claim = FirebaseService.claimScan});
  @override
  State<QRScannerScreen> createState() => _QRScannerScreenState();
}

class _QRScannerScreenState extends State<QRScannerScreen> with TickerProviderStateMixin {
  /// 0 -> 1 when a code is detected: the brackets tighten, thicken and turn white ("lock on").
  late final AnimationController _lockCtrl = AnimationController(vsync: this, duration: AppMotion.medium);
  // Not final: after a denial the package keeps the error until stop(), which is a no-op while the
  // camera is not running, so Retry needs a fresh controller (audit I).
  late MobileScannerController _controller = _newController(widget.startWithTorch);
  bool _scanned = false;
  bool _processing = false;

  // FIX 4: Torch state
  late bool _torchOn = widget.startWithTorch;

  // FIX 7: Permission denied state
  bool _permissionDenied = false;

  // FIX 5: Scan line animation
  late AnimationController _scanLineCtrl;
  late Animation<double> _scanLineAnim;

  @override
  void initState() {
    super.initState();
    _scanLineCtrl = AnimationController(
      vsync: this,
      duration: AppMotion.ambient,
    )..repeat(reverse: true);
    _scanLineAnim = _scanLineCtrl;
  }

  // The MobileScanner widget starts the controller itself; a denial arrives in value.error, start() does not throw.
  MobileScannerController _newController(bool torch) =>
      MobileScannerController(torchEnabled: torch)..addListener(_onCameraState);

  void _onCameraState() {
    final denied = _controller.value.error?.errorCode == MobileScannerErrorCode.permissionDenied;
    if (mounted && denied != _permissionDenied) setState(() => _permissionDenied = denied);
  }

  void _retryCamera() {
    final old = _controller;
    setState(() {
      _controller = _newController(_torchOn);
      _permissionDenied = false;   // remounts MobileScanner, which starts the new controller
    });
    old
      ..removeListener(_onCameraState)
      ..dispose();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (AppMotion.reduced(context)) {
      _scanLineCtrl
        ..stop()
        ..value = 0.5;   // a still line across the middle of the frame
    }
  }

  @override
  void dispose() {
    _scanLineCtrl.dispose();
    _lockCtrl.dispose();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _handleScan(String raw) async {
    if (_scanned || _processing) return;
    // Immediate feedback that the code was seen, before the network round trip.
    AppHaptics.primary();
    // Our soft blip when sounds are on; otherwise the system click (follows touch-sound settings).
    if (AppSounds.active) {
      AppSounds.play(AppSound.scan);
    } else {
      SystemSound.play(SystemSoundType.click);
    }
    setState(() => _processing = true);
    _lockCtrl.forward();
    await _controller.stop();

    final code = parseBinCode(raw);
    if (code.error != null) {
      _showError(code.error!);
      return;
    }
    final token = code.token;

    final ScanClaim claim;
    try {
      // Claim + credit are one transaction: either both happened or neither did.
      claim = await widget.claim(token, widget.userId).timeout(kScanClaimTimeout);
    } catch (e) {
      // Never show raw exception text to customers (audit M-17).
      _showError(scanErrorForException(e));
      return;
    }
    final error = scanErrorFor(claim.result);
    if (error != null) {
      _showError(error);
      return;
    }

    // From here the points are confirmed by the server; nothing below may report a failure.
    final credit = claim.credit!;
    final wasteType = claim.wasteType;
    final basePoints = claim.basePoints;
    final points = credit.pointsAwarded;   // what was credited, incl. streak bonus (audit M-11)
    final newBadges = credit.newBadges;
    if (mounted) setState(() => _scanned = true);

    try {
      await NotificationService.showPointsCredited(
          wasteType: wasteType, points: points + credit.compactBonus, basePoints: basePoints,
          multiplier: credit.multiplier);
      for (final id in newBadges) {
        // A light tap for each badge unlocked (the success pulse follows)
        AppHaptics.primary();
        final info = FirebaseService.getBadgeInfo(id);
        await NotificationService.showBadgeUnlocked(info['label'] as String, bonus: badgeBonus([id]));
      }
    } catch (_) {
      // Notifications are a bonus; the success screen below says the same thing.
    }

    // FIX 6: Haptic on successful scan just before navigation
    AppHaptics.success();

    if (mounted) {
      await Navigator.pushReplacement(
        context,
        MaterialPageRoute(
          builder: (_) => _SuccessScreen(
            wasteType: wasteType,
            points: points,
            basePoints: basePoints,
            multiplier: credit.multiplier,
            badgeBonus: credit.badgeBonus,
            compactBonus: credit.compactBonus,
            token: token,
            username: widget.username,
            newBadges: newBadges,
            lifetimeBefore: widget.lifetimeBefore,
            pointsBefore: widget.pointsBefore,
          ),
        ),
      );
    }
  }

  void _showError(ScanError e) {
    if (!mounted) return;
    setState(() => _processing = false);
    _lockCtrl.reverse();
    AppHaptics.error();
    // The dialog also closes when the whole screen is removed: then there is nothing to restart.
    showScanErrorDialog(context, e,
        onScanAgain: () { if (mounted) _controller.start(); },
        onBack: () { if (mounted) Navigator.pop(context); });
  }

  @override
  Widget build(BuildContext context) {
    final t = context.text;
    // FIX 7: Permission denied UI
    if (_permissionDenied) {
      return Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          foregroundColor: Colors.white,
          title: const Text('Scan QR code'),
          automaticallyImplyLeading: false,
          leading: const AppBackButton(onImage: true),
        ),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.xxl),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 80, height: 80,
                decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.08), shape: BoxShape.circle),
                child: const Icon(Icons.lock_rounded, color: Colors.white70, size: 40),
              ),
              const SizedBox(height: AppSpace.lg),
              Text('Camera permission required',
                  style: t.titleLarge!.copyWith(color: Colors.white),
                  textAlign: TextAlign.center),
              const SizedBox(height: AppSpace.xs),
              Text('Please allow camera access to scan QR codes',
                  style: t.bodyMedium!.copyWith(color: Colors.white70),
                  textAlign: TextAlign.center),
              const SizedBox(height: AppSpace.xl + 4),
              FilledButton.icon(
                onPressed: _retryCamera,
                icon: const Icon(Icons.camera_alt_rounded),
                label: const Text('Retry camera access'),
                style: FilledButton.styleFrom(
                  backgroundColor: _kScanAccent,
                  foregroundColor: AppPalette.navyDeep,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl, vertical: AppSpace.md - 2),
                ),
              ),
              const SizedBox(height: AppSpace.sm),
              // If access was denied with "Don't ask again", only the settings page can turn it on.
              TextButton.icon(
                onPressed: () => AppSettings.openAppSettings(),
                icon: const Icon(Icons.settings_rounded, color: Colors.white),
                label: const Text('Open settings', style: TextStyle(color: Colors.white)),
              ),
              Text('Then allow Camera and come back.',
                  style: t.bodySmall!.copyWith(color: Colors.white70), textAlign: TextAlign.center),
            ]),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Semantics(
            label: 'Camera viewfinder. Point it at the QR code on the bin.',
            child: MobileScanner(
              controller: _controller,
              // Permission denial has its own screen above; this covers a busy or missing camera.
              errorBuilder: (context, error, child) => Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.no_photography_rounded, color: Colors.white70, size: 40),
                  const SizedBox(height: AppSpace.sm),
                  Text('Camera unavailable', style: t.titleMedium!.copyWith(color: Colors.white)),
                  Text('Close the scanner and try again.', style: t.bodySmall!.copyWith(color: Colors.white70)),
                ]),
              ),
              onDetect: (capture) {
                final barcode = capture.barcodes.firstOrNull;
                if (barcode?.rawValue != null) _handleScan(barcode!.rawValue!);
              },
            ),
          ),
          // FIX 5: Animated scan line via AnimatedBuilder
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: Listenable.merge([_scanLineAnim, _lockCtrl]),
              builder: (_, __) => CustomPaint(
                painter: _ScanOverlayPainter(
                    scanProgress: _scanLineAnim.value, lock: AppMotion.spring.transform(_lockCtrl.value)),
                child: const SizedBox.expand(),
              ),
            ),
          ),
          // Framing hint just above the scan window.
          Positioned.fill(
            child: IgnorePointer(
              child: LayoutBuilder(builder: (_, box) {
                final top = scanWindowRect(box.biggest).top;
                return Padding(
                  padding: EdgeInsets.fromLTRB(AppSpace.xl, (top - 48).clamp(0.0, double.infinity), AppSpace.xl, 0),
                  child: Align(
                    alignment: Alignment.topCenter,
                    child: Text(
                      _processing ? 'Code found' : "Fit the bin's QR code inside the frame",
                      textAlign: TextAlign.center,
                      style: t.titleSmall!.copyWith(color: Colors.white, shadows: const [Shadow(blurRadius: 6)]),
                    ),
                  ),
                );
              }),
            ),
          ),
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.md),
              child: Row(
                children: [
                  const AppBackButton(onImage: true),
                  const SizedBox(width: AppSpace.sm),
                  Expanded(child: Text('Scan QR code', style: t.titleLarge!.copyWith(color: Colors.white))),
                  // FIX 4: Torch toggle with visual on/off state
                  Tap(label: _torchOn ? 'Turn flashlight off' : 'Turn flashlight on', tooltip: true, selected: _torchOn,
                    onTap: () {
                      _controller.toggleTorch();
                      setState(() => _torchOn = !_torchOn);
                    },
                    child: AnimatedContainer(
                      duration: AppMotion.of(context, AppMotion.medium),
                      width: 44, height: 44,
                      decoration: BoxDecoration(
                        color: _torchOn ? AppPalette.coin[1] : Colors.black54,
                        borderRadius: AppRadius.all(AppRadius.md),
                      ),
                      child: Icon(
                        _torchOn ? Icons.flash_on_rounded : Icons.flash_off_rounded,
                        color: _torchOn ? Colors.black : Colors.white,
                        size: 20,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              margin: const EdgeInsets.fromLTRB(AppSpace.xl, 0, AppSpace.xl, AppSpace.xxl * 2),
              padding: const EdgeInsets.all(AppSpace.lg),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.7), borderRadius: AppRadius.all(AppRadius.xl)),
              // The card morphs: it resizes smoothly while its content cross-fades and grows in.
              child: AnimatedSize(
                duration: AppMotion.of(context, AppMotion.medium),
                curve: AppMotion.standard,
                child: AnimatedSwitcher(
                  duration: AppMotion.of(context, AppMotion.medium),
                  transitionBuilder: (child, a) => FadeTransition(
                    opacity: a,
                    child: ScaleTransition(scale: Tween<double>(begin: 0.9, end: 1).animate(a), child: child),
                  ),
                  child: _processing
                      ? Column(key: const ValueKey('verifying'), mainAxisSize: MainAxisSize.min, children: [
                          const EcoLoader(size: 56, semanticLabel: 'Verifying your code'),
                          const SizedBox(height: AppSpace.xs),
                          Semantics(
                            liveRegion: true,
                            child: Text('Verifying your code…',
                                style: t.titleSmall!.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
                                textAlign: TextAlign.center),
                          ),
                        ])
                      : Column(key: const ValueKey('aim'), mainAxisSize: MainAxisSize.min, children: [
                          const Icon(Icons.recycling_rounded, color: _kScanAccent, size: 28),
                          const SizedBox(height: AppSpace.xs),
                          Text('Point your camera at the code on the ECOReward bin',
                              style: t.bodyMedium!.copyWith(color: Colors.white), textAlign: TextAlign.center),
                          const SizedBox(height: AppSpace.xxs),
                          Text('Tap the flash icon if it is dark', style: t.labelSmall!.copyWith(color: Colors.white70)),
                        ]),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The success screen, for layout tests.
@visibleForTesting
Widget successScreenPreview({
  String wasteType = 'Recyclable',
  int points = 15,
  int basePoints = 10,
  double multiplier = 1.5,
  List<String> newBadges = const [],
  int badgeBonus = 0,
  int compactBonus = 0,
  int lifetimeBefore = 0,
  int pointsBefore = 120,
}) =>
    _SuccessScreen(
      wasteType: wasteType, points: points, basePoints: basePoints, multiplier: multiplier, badgeBonus: badgeBonus,
      compactBonus: compactBonus, token: 'test-token', username: 'tester', newBadges: newBadges, lifetimeBefore: lifetimeBefore,
      pointsBefore: pointsBefore,
    );

// ── Full-screen Success Screen ────────────────────────────────────────────────
class _SuccessScreen extends StatefulWidget {
  final String wasteType;
  final int points;
  final int basePoints;
  final double multiplier;
  final String token;
  final String username;
  final List<String> newBadges;
  /// Paid for [newBadges], on top of [points] (the scan itself).
  final int badgeBonus;
  final int compactBonus;   // the item was crushed (kiosk token bonusPoints)
  final int lifetimeBefore;
  final int pointsBefore;
  const _SuccessScreen({
    this.badgeBonus = 0,
    this.compactBonus = 0,
    this.pointsBefore = 0,
    required this.wasteType,
    required this.points,
    required this.basePoints,
    this.multiplier = 1.0,
    required this.token,
    required this.username,
    this.newBadges = const [],
    this.lifetimeBefore = 0,
  });
  @override
  State<_SuccessScreen> createState() => _SuccessScreenState();
}

class _SuccessScreenState extends State<_SuccessScreen> with TickerProviderStateMixin {
  late AnimationController _animCtrl;
  late Animation<double> _fadeAnim;

  // "+N" flies from the points card into the balance counter, which then counts up.
  late final AnimationController _flyCtrl = AnimationController(vsync: this, duration: AppMotion.flight);
  final _stackKey = GlobalKey();
  final _cardKey = GlobalKey();
  final _balanceKey = GlobalKey();
  (Offset, Offset)? _flight;
  bool _landed = false;

  Offset? _centreOf(GlobalKey key) {
    final box = key.currentContext?.findRenderObject() as RenderBox?;
    final stack = _stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || stack == null || !box.hasSize) return null;
    return stack.globalToLocal(box.localToGlobal(box.size.center(Offset.zero)));
  }

  void _startFlight() {
    if (!mounted) return;
    if (AppMotion.reduced(context)) {
      setState(() => _landed = true);
      return;
    }
    final from = _centreOf(_cardKey), to = _centreOf(_balanceKey);
    if (from == null || to == null) {
      setState(() => _landed = true);
      return;
    }
    setState(() => _flight = (from, to));
    _flyCtrl.forward().then((_) {
      if (!mounted) return;
      AppHaptics.tap();
      setState(() => _landed = true);
    });
  }
  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(vsync: this, duration: AppMotion.slow);
    _fadeAnim = CurvedAnimation(parent: _animCtrl, curve: AppMotion.standard);
    _animCtrl.forward();
    if (_rankedUp) AppHaptics.success(); // heavy is kept for errors
    AppSounds.play(AppSound.success);
    if (_rankedUp || widget.newBadges.isNotEmpty) {
      Future.delayed(AppMotion.flight, () => AppSounds.play(AppSound.badge));
    }
    // Let the screen settle (fade-in, Lottie) before the points take off.
    Future.delayed(AppMotion.slow + AppMotion.medium, _startFlight);
    // The notification question waits for Done (see _done), so it never lands on top of the confetti.
  }

  /// One thing at a time: the celebration plays out, then (once per device) the notification question,
  /// then back to where the scan started.
  Future<void> _done() async {
    await askForNotificationsOnce(context);   // NotificationService catches plugin errors itself
    if (mounted) Navigator.pop(context);
  }

  /// Everything this scan credited: the scan and any badge bonus.
  int get _total => widget.points + widget.compactBonus + widget.badgeBonus;

  /// Rank before and after this scan's credited points (lifetime points drive rank).
  late final _rankBefore = getRank(widget.lifetimeBefore);
  late final _rankAfter = getRank(widget.lifetimeBefore + _total);
  bool get _rankedUp => widget.lifetimeBefore > 0 && _rankAfter.minPts > _rankBefore.minPts;

  @override
  void dispose() { _animCtrl.dispose(); _flyCtrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.text;
    final fill = c.wasteFill(widget.wasteType);
    return PageScaffold(
      body: Stack(key: _stackKey, children: [
      SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: AppSpace.xl, vertical: AppSpace.lg),
          child: FadeTransition(
            opacity: _fadeAnim,
            child: Column(
              children: [
                // Balance counter: the earned points fly into it, then it counts up.
                Container(
                  key: _balanceKey,
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.xs),
                  decoration: cardDecoration(context, radius: AppRadius.pill, borderColor: c.gold.withValues(alpha: 0.5)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const EcoCoin(size: 22),
                    const SizedBox(width: AppSpace.xs),
                    AnimatedCount(
                      _landed ? widget.pointsBefore + _total : widget.pointsBefore,
                      format: formatCount,
                      suffix: ' pts',
                      duration: AppMotion.flight,
                      style: t.titleMedium!.copyWith(fontFamily: AppType.displayFamily),
                    ),
                  ]),
                ),
                const SizedBox(height: AppSpace.xs),
                // Brand success animation (plays once)
                const EcoSuccess(size: 140),
                const SizedBox(height: AppSpace.xs),
                Text('Points added', style: t.headlineMedium!.copyWith(color: c.primary)),
                const SizedBox(height: AppSpace.xxs),
                Text('Thank you for sorting your waste.', style: t.bodyMedium!.copyWith(color: c.textSecondary)),
                const SizedBox(height: AppSpace.xl),

                // ── Rank-up (wired from the old, unused showRankUp idea) ──
                if (_rankedUp) ...[
                  FlipReveal(
                    delay: AppMotion.beat,
                    child: Semantics(
                      liveRegion: true,
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(AppSpace.md),
                        decoration: cardDecoration(context, color: c.primaryContainer,
                            borderColor: c.ink(_rankAfter.color).withValues(alpha: 0.6)),
                        child: Row(children: [
                          Medallion(icon: rankIconData(_rankAfter.label), color: _rankAfter.color, size: 44),
                          const SizedBox(width: AppSpace.sm),
                          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Text('New rank', style: t.titleMedium!.copyWith(color: c.onPrimaryContainer)),
                            Text('${_rankBefore.label} → ${_rankAfter.label}',
                                style: t.titleSmall!.copyWith(color: c.ink(_rankAfter.color), fontWeight: FontWeight.w800)),
                          ])),
                        ]),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                ],

                // ── New badges notification ──
                if (widget.newBadges.isNotEmpty) ...[
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(AppSpace.md),
                    decoration: cardDecoration(context, color: c.isDark ? c.surface : AppPalette.goldWash,
                        borderColor: c.gold.withValues(alpha: 0.5)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Icon(Icons.emoji_events_rounded, color: c.gold, size: 20),
                          const SizedBox(width: AppSpace.xs),
                          Flexible(child: Text('Badge unlocked',
                              style: t.titleSmall!.copyWith(color: c.ink(c.gold), fontWeight: FontWeight.w700))),
                        ]),
                        const SizedBox(height: AppSpace.sm - 2),
                        ...widget.newBadges.indexed.map((e) {
                          final (i, id) = e;
                          final info = FirebaseService.getBadgeInfo(id);
                          // Each new badge flips into view, one after another.
                          return FlipReveal(
                            delay: AppMotion.beat + AppMotion.medium + AppMotion.slow * i,
                            child: Container(
                            margin: const EdgeInsets.only(bottom: AppSpace.xs),
                            padding: const EdgeInsets.all(AppSpace.xs),
                            decoration: BoxDecoration(
                              color: c.surface,
                              borderRadius: AppRadius.all(AppRadius.md),
                            ),
                            child: Row(children: [
                              BadgeMark(id: id, color: c.gold, size: 36),
                              const SizedBox(width: AppSpace.sm - 2),
                              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Text(info['label'] as String, style: t.titleSmall!.copyWith(fontWeight: FontWeight.w700)),
                                Text(info['desc'] as String, style: t.bodySmall),
                              ])),
                              if (badgeBonus([id]) > 0) ...[
                                const SizedBox(width: AppSpace.xs),
                                PointsPill('+${badgeBonus([id])} pts', color: c.ink(c.gold)),
                              ],
                            ]),
                          ));
                        }),
                      ],
                    ),
                  ),
                  const SizedBox(height: AppSpace.md),
                ],

                // Points card (white text on a deep waste-type fill: at least 5.6:1)
                Container(
                  key: _cardKey,
                  padding: const EdgeInsets.all(AppSpace.lg),
                  decoration: BoxDecoration(
                    color: fill,
                    borderRadius: AppRadius.all(AppRadius.xl),
                  ),
                  child: Row(children: [
                    Container(
                      width: 56, height: 56,
                      decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.2), borderRadius: AppRadius.all(AppRadius.lg)),
                      child: Icon(wasteIcon(widget.wasteType), color: Colors.white, size: 28),
                    ),
                    const SizedBox(width: AppSpace.md),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text('Category: ${widget.wasteType}',
                          style: t.labelMedium!.copyWith(color: Colors.white.withValues(alpha: 0.9), fontWeight: FontWeight.w500)),
                      const SizedBox(height: 2),
                      AnimatedCount(_total, fromZero: true, prefix: '+', suffix: ' points',
                          duration: AppMotion.flight,
                          style: AppType.tabular(t.titleLarge!).copyWith(color: Colors.white)),
                      if (widget.multiplier > 1.0)
                        // Display only: what was credited, broken down (+15 × 1.5 streak bonus = +23).
                        Text('+${widget.basePoints} × ${_fmtMultiplier(widget.multiplier)} streak bonus = +${widget.points}',
                            style: t.labelMedium!.copyWith(color: Colors.white.withValues(alpha: 0.95))),
                      if (widget.compactBonus > 0)
                        Text('+${widget.compactBonus} compact bonus · thanks for crushing it',
                            style: t.labelMedium!.copyWith(color: Colors.white.withValues(alpha: 0.95))),
                      if (widget.badgeBonus > 0)
                        Text('+${widget.badgeBonus} badge bonus',
                            style: t.labelMedium!.copyWith(color: Colors.white.withValues(alpha: 0.95))),
                    ])),
                    // The signature coin turns in as the points arrive.
                    const EcoCoin(size: 44, turnIn: true),
                  ]),
                ),
                const SizedBox(height: AppSpace.lg),

                // Done button
                AppButton(
                  label: 'Done',
                  height: 56,
                  onPressed: _done,
                ),
                const SizedBox(height: AppSpace.lg),
              ],
            ),
          ),
        ),
      ),
      // Confetti only for the special moments (a new badge or rank); an ordinary scan gets the success animation.
      if (widget.newBadges.isNotEmpty || _rankedUp) const Positioned.fill(child: ConfettiBurst(strong: true)),
      if (_flight != null && !_landed)
        AnimatedBuilder(
          animation: _flyCtrl,
          builder: (_, __) {
            final t = Curves.easeInOutCubic.transform(_flyCtrl.value);
            final (from, to) = _flight!;
            final p = Offset.lerp(from, to, t)!;
            return Positioned(
              left: p.dx,
              top: p.dy - 60 * math.sin(math.pi * t),   // a gentle arc
              child: FractionalTranslation(
                translation: const Offset(-0.5, -0.5),
                child: IgnorePointer(
                  child: Transform.scale(
                    scale: 1.2 - 0.4 * t,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xxs + 2),
                      decoration: BoxDecoration(
                        // Light gold only: the dark text stays >= 9.9:1 across the chip.
                        gradient: LinearGradient(colors: [AppPalette.coin[0], AppPalette.coin[1]]),
                        borderRadius: AppRadius.all(AppRadius.pill),
                      ),
                      child: Text('+$_total',
                          style: context.text.titleMedium!.copyWith(color: const Color(0xFF3A2A00), fontWeight: FontWeight.w800)),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
    ]),
    );
  }
} // end _SuccessScreenState

String _fmtMultiplier(double m) => m == m.roundToDouble() ? m.toStringAsFixed(0) : m.toString();


// ── Scan Overlay ──────────────────────────────────────────────────────────────
// FIX 5: Accepts scanProgress (0.0–1.0) to animate the scan line
class _ScanOverlayPainter extends CustomPainter {
  final double scanProgress;
  /// 0 = searching, 1 = locked on a code.
  final double lock;
  const _ScanOverlayPainter({required this.scanProgress, this.lock = 0});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = Colors.black.withValues(alpha: 0.55);
    final scanRect = scanWindowRect(size);
    final scanSize = scanRect.width;
    final left = scanRect.left;
    final top = scanRect.top;
    canvas.drawPath(
      Path.combine(PathOperation.difference,
        Path()..addRect(Rect.fromLTWH(0, 0, size.width, size.height)),
        Path()..addRRect(RRect.fromRectAndRadius(scanRect, const Radius.circular(16))),
      ),
      paint,
    );
    final cp = Paint()
      ..color = Color.lerp(_kScanAccent, Colors.white, lock.clamp(0.0, 1.0))!
      ..strokeWidth = 3.5 + 2 * lock
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final c = 28.0 + 16 * lock;
    // Locking on: the brackets close in by 6 % of the window.
    canvas.save();
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(1 - 0.12 * lock);
    canvas.translate(-size.width / 2, -size.height / 2);
    canvas.drawLine(Offset(left, top + c), Offset(left, top), cp);
    canvas.drawLine(Offset(left, top), Offset(left + c, top), cp);
    canvas.drawLine(Offset(left + scanSize - c, top), Offset(left + scanSize, top), cp);
    canvas.drawLine(Offset(left + scanSize, top), Offset(left + scanSize, top + c), cp);
    canvas.drawLine(Offset(left, top + scanSize - c), Offset(left, top + scanSize), cp);
    canvas.drawLine(Offset(left, top + scanSize), Offset(left + c, top + scanSize), cp);
    canvas.drawLine(Offset(left + scanSize - c, top + scanSize), Offset(left + scanSize, top + scanSize), cp);
    canvas.drawLine(Offset(left + scanSize, top + scanSize), Offset(left + scanSize, top + scanSize - c), cp);
    canvas.restore();

    // Animated scan line moves from top to bottom of scan zone (fades out once locked)
    if (lock < 1) {
      final lineY = top + scanSize * scanProgress;
      final a = 0.8 * (1 - lock.clamp(0.0, 1.0));
      final linePaint = Paint()
        ..shader = LinearGradient(colors: [Colors.transparent, _kScanAccent.withValues(alpha: a), Colors.transparent])
            .createShader(Rect.fromLTWH(left, lineY, scanSize, 2));
      canvas.drawLine(Offset(left, lineY), Offset(left + scanSize, lineY), linePaint..strokeWidth = 2);
    }
  }

  @override
  bool shouldRepaint(_ScanOverlayPainter old) => old.scanProgress != scanProgress || old.lock != lock;
}

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mix/mix.dart';

import '../../core/providers/app_providers.dart';
import '../../core/theme/pokedex_theme.dart';

/// Programmatic controller for opening, closing, or skipping [ClamshellBootCover].
class ClamshellBootCoverController extends ChangeNotifier {
  ClamshellBootCoverController({bool initiallyOpen = false})
      : _isOpen = initiallyOpen;

  bool _isOpen;
  _CoverCommand? _pendingCommand;

  bool get isOpen => _isOpen;

  void open() {
    _pendingCommand = _CoverCommand.open;
    notifyListeners();
  }

  void close() {
    _pendingCommand = _CoverCommand.close;
    notifyListeners();
  }

  void toggle() {
    _pendingCommand = _isOpen ? _CoverCommand.close : _CoverCommand.open;
    notifyListeners();
  }

  void skip() {
    _pendingCommand = _CoverCommand.skip;
    notifyListeners();
  }

  _CoverCommand? _consumeCommand() {
    final cmd = _pendingCommand;
    _pendingCommand = null;
    return cmd;
  }

  void _syncOpenState(bool open) {
    _isOpen = open;
  }
}

enum _CoverCommand { open, close, skip }

/// Animated Gen-1 crimson Pokédex clamshell front cover that swings open with
/// 3D perspective on launch (or reopen/close toggle), playing `sfx_open.wav`.
class ClamshellBootCover extends ConsumerStatefulWidget {
  const ClamshellBootCover({
    super.key,
    required this.child,
    this.showBootCover = true,
    this.autoOpen = true,
    this.openDuration = const Duration(milliseconds: 900),
    this.controller,
    this.onOpened,
    this.onClosed,
  });

  final Widget child;

  /// When `false`, bypasses the boot cover immediately (useful for unit/widget tests).
  final bool showBootCover;

  /// When `true` and [showBootCover] is `true`, automatically swings open on launch.
  final bool autoOpen;

  /// Duration of the 3D hinge swing animation.
  final Duration openDuration;

  final ClamshellBootCoverController? controller;
  final VoidCallback? onOpened;
  final VoidCallback? onClosed;

  static ClamshellBootCoverState? maybeOf(BuildContext context) {
    return context.findAncestorStateOfType<ClamshellBootCoverState>();
  }

  @override
  ConsumerState<ClamshellBootCover> createState() => ClamshellBootCoverState();
}

class ClamshellBootCoverState extends ConsumerState<ClamshellBootCover>
    with SingleTickerProviderStateMixin {
  late final AnimationController _animController;
  late bool _playedOpenSfx;

  bool get isOpen => _animController.isCompleted;
  bool get isClosed => _animController.isDismissed;

  @override
  void initState() {
    super.initState();
    _playedOpenSfx = !widget.showBootCover;
    _animController = AnimationController(
      vsync: this,
      duration: widget.openDuration,
      value: widget.showBootCover ? 0.0 : 1.0,
    );
    _animController.addListener(_handleAnimTick);
    _animController.addStatusListener(_handleStatusChange);
    widget.controller?.addListener(_handleExternalCommand);
    widget.controller?._syncOpenState(!widget.showBootCover);

    if (widget.showBootCover && widget.autoOpen) {
      _animController.forward();
    }
  }

  @override
  void didUpdateWidget(covariant ClamshellBootCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller?.removeListener(_handleExternalCommand);
      widget.controller?.addListener(_handleExternalCommand);
      widget.controller?._syncOpenState(_animController.isCompleted);
    }
    if (oldWidget.openDuration != widget.openDuration) {
      _animController.duration = widget.openDuration;
    }
    if (oldWidget.showBootCover != widget.showBootCover) {
      if (!widget.showBootCover) {
        _animController.value = 1.0;
        widget.controller?._syncOpenState(true);
      } else if (_animController.isCompleted) {
        _playedOpenSfx = false;
        _animController.value = 0.0;
        widget.controller?._syncOpenState(false);
        if (widget.autoOpen) {
          _animController.forward();
        }
      }
    }
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_handleExternalCommand);
    _animController.removeListener(_handleAnimTick);
    _animController.removeStatusListener(_handleStatusChange);
    _animController.dispose();
    super.dispose();
  }

  void _handleAnimTick() {
    if (!mounted) return;
    if (!_playedOpenSfx &&
        (_animController.status == AnimationStatus.forward ||
            _animController.status == AnimationStatus.completed) &&
        _animController.value > 0.02) {
      _playedOpenSfx = true;
      ref.read(pokedexSfxServiceProvider).playOpen();
    }
  }

  void _handleStatusChange(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      widget.controller?._syncOpenState(true);
      widget.onOpened?.call();
    } else if (status == AnimationStatus.dismissed) {
      _playedOpenSfx = false;
      widget.controller?._syncOpenState(false);
      widget.onClosed?.call();
    }
  }

  void _handleExternalCommand() {
    final cmd = widget.controller?._consumeCommand();
    if (cmd == null) return;
    switch (cmd) {
      case _CoverCommand.open:
        openCover();
      case _CoverCommand.close:
        closeCover();
      case _CoverCommand.skip:
        skipCover();
    }
  }

  /// Opens the Pokédex clamshell cover with 3D perspective animation and SFX.
  void openCover() {
    if (_animController.isCompleted) return;
    HapticFeedback.lightImpact();
    if (!_playedOpenSfx) {
      _playedOpenSfx = true;
      ref.read(pokedexSfxServiceProvider).playOpen();
    }
    _animController.forward();
  }

  /// Swings the crimson Pokédex clamshell cover back closed.
  void closeCover() {
    if (_animController.isDismissed) return;
    HapticFeedback.lightImpact();
    ref.read(pokedexSfxServiceProvider).playBeep();
    _playedOpenSfx = false;
    _animController.reverse();
  }

  /// Immediately opens/skips the boot cover animation.
  void skipCover() {
    HapticFeedback.lightImpact();
    if (!_playedOpenSfx) {
      _playedOpenSfx = true;
      ref.read(pokedexSfxServiceProvider).playOpen();
    }
    _animController.value = 1.0;
    widget.controller?._syncOpenState(true);
    widget.onOpened?.call();
  }

  /// Toggles between closed and open clamshell cover states.
  void toggleCover() {
    if (_animController.isCompleted ||
        _animController.status == AnimationStatus.forward) {
      closeCover();
    } else {
      openCover();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.showBootCover) {
      return widget.child;
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        AnimatedBuilder(
          animation: _animController,
          builder: (context, _) {
            if (_animController.isCompleted) {
              return const SizedBox.shrink();
            }

            final curve = widget.autoOpen
                ? const Interval(0.18, 1.0, curve: Curves.easeInOutCubic)
                : Curves.easeInOutCubic;
            final swing = curve.transform(_animController.value);
            final angle = swing * (math.pi * 0.56);
            final opacity =
                (1.0 - ((swing - 0.72) / 0.28).clamp(0.0, 1.0)).clamp(0.0, 1.0);

            return IgnorePointer(
              ignoring: swing > 0.55,
              child: Opacity(
                opacity: opacity,
                child: Transform(
                  alignment: Alignment.centerLeft,
                  transform: Matrix4.identity()
                    ..setEntry(3, 2, 0.0012)
                    ..rotateY(angle),
                  child: _ClosedPokedexShellFace(
                    onOpenTap: openCover,
                    onSkipTap: skipCover,
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

class _ClosedPokedexShellFace extends StatelessWidget {
  const _ClosedPokedexShellFace({
    required this.onOpenTap,
    required this.onSkipTap,
  });

  final VoidCallback onOpenTap;
  final VoidCallback onSkipTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      key: const ValueKey('clamshell_boot_cover'),
      color: PokedexColors.pokedexRed,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onOpenTap,
        child: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final compact = constraints.maxHeight < 460;
              final hingeWidth = compact ? 18.0 : 24.0;
              final emblemSize = compact ? 74.0 : 122.0;

              return Container(
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      PokedexColors.pokedexRedHighlight,
                      PokedexColors.pokedexRed,
                      PokedexColors.pokedexRedDark,
                    ],
                    stops: [0.0, 0.28, 1.0],
                  ),
                  border: Border.all(
                    color: PokedexColors.pokedexRedDark,
                    width: 4,
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Left cylindrical hinge spine
                    Container(
                      key: const ValueKey('boot_cover_hinge_seam'),
                      width: hingeWidth,
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            PokedexColors.hingeShadow,
                            PokedexColors.pokedexRedHighlight,
                            PokedexColors.pokedexRed,
                            PokedexColors.hingeShadow,
                          ],
                        ),
                        border: Border(
                          right: BorderSide(
                            color: PokedexColors.inkDark,
                            width: 2.5,
                          ),
                        ),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                        children: const [
                          _HingeJointBand(),
                          _HingeJointBand(),
                        ],
                      ),
                    ),
                    // Front crimson clamshell cover plate
                    Expanded(
                      child: Padding(
                        padding: EdgeInsets.all(compact ? 10 : 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // Top sensor bezel & quick skip control
                            Row(
                              children: [
                                Container(
                                  key: const ValueKey('boot_cover_cyan_emblem'),
                                  width: compact ? 34 : 46,
                                  height: compact ? 34 : 46,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: PokedexColors.inkLight,
                                    border: Border.all(
                                      color: PokedexColors.inkDark,
                                      width: 2.5,
                                    ),
                                  ),
                                  padding: const EdgeInsets.all(4),
                                  child: Container(
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      gradient: const RadialGradient(
                                        center: Alignment(-0.3, -0.35),
                                        colors: [
                                          PokedexColors.sensorBlueGlow,
                                          PokedexColors.sensorBlue,
                                          PokedexColors.sensorBlueDark,
                                        ],
                                      ),
                                      boxShadow: [
                                        BoxShadow(
                                          color: PokedexColors.sensorBlue
                                              .withValues(alpha: 0.7),
                                          blurRadius: 12,
                                          spreadRadius: 1,
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const PokedexLedIndicator(
                                  color: PokedexColors.ledRed,
                                  size: 12,
                                ),
                                const SizedBox(width: 6),
                                const PokedexLedIndicator(
                                  color: PokedexColors.ledYellow,
                                  size: 12,
                                ),
                                const SizedBox(width: 6),
                                const PokedexLedIndicator(
                                  color: PokedexColors.ledGreen,
                                  size: 12,
                                ),
                                const Spacer(),
                                PokedexTactileButton(
                                  key: const ValueKey('boot_cover_skip_button'),
                                  label: 'SKIP',
                                  compact: true,
                                  color: PokedexColors.dpadCharcoal,
                                  onPressed: onSkipTap,
                                ),
                              ],
                            ),
                            SizedBox(height: compact ? 8 : 14),
                            // Stepped hinge seam groove
                            Container(
                              height: 4,
                              decoration: BoxDecoration(
                                color: PokedexColors.hingeShadow,
                                borderRadius: BorderRadius.circular(2),
                                boxShadow: const [
                                  BoxShadow(
                                    color: PokedexColors.pokedexRedHighlight,
                                    offset: Offset(0, 1.5),
                                  ),
                                ],
                              ),
                            ),
                            // Center embossed cover panel with cyan emblem & yellow latch
                            Expanded(
                              child: Center(
                                child: SingleChildScrollView(
                                  physics: const NeverScrollableScrollPhysics(),
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Row(
                                        mainAxisAlignment:
                                            MainAxisAlignment.center,
                                        children: [
                                          SizedBox(
                                            width: emblemSize,
                                            height: emblemSize,
                                            child: CustomPaint(
                                              painter:
                                                  const _CoverEmblemPainter(),
                                            ),
                                          ),
                                          SizedBox(width: compact ? 14 : 22),
                                          // Iconic Gen-1 golden clasp triangle
                                          CustomPaint(
                                            size: Size(
                                              compact ? 22 : 30,
                                              compact ? 28 : 38,
                                            ),
                                            painter:
                                                const _YellowLatchPainter(),
                                          ),
                                        ],
                                      ),
                                      SizedBox(height: compact ? 10 : 20),
                                      StyledText(
                                        'KANTO POKÉDEX',
                                        style: PokedexTypography.pixelTitleStyler(
                                          size: compact ? 12 : 15,
                                        ),
                                      ),
                                      SizedBox(height: compact ? 6 : 10),
                                      Text(
                                        'DEXTER OS // GEN-1 #001-#151',
                                        style: PokedexTypography.vt323(
                                          size: compact ? 18 : 22,
                                          color: PokedexColors.inkLight
                                              .withValues(alpha: 0.9),
                                        ),
                                      ),
                                      SizedBox(height: compact ? 8 : 16),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 6,
                                        ),
                                        decoration: BoxDecoration(
                                          color: PokedexColors.pokedexRedDark,
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          border: Border.all(
                                            color: PokedexColors
                                                .pokedexRedHighlight,
                                            width: 1.5,
                                          ),
                                        ),
                                        child: Text(
                                          'TAP TO OPEN',
                                          style: PokedexTypography.pressStart2P(
                                            size: compact ? 8.5 : 10,
                                            color: PokedexColors.ledYellow,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            // Bottom horizontal engraved cover vents
                            Row(
                              children: [
                                Expanded(
                                  child: Container(
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: PokedexColors.hingeShadow,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Container(
                                    height: 6,
                                    decoration: BoxDecoration(
                                      color: PokedexColors.hingeShadow,
                                      borderRadius: BorderRadius.circular(3),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _HingeJointBand extends StatelessWidget {
  const _HingeJointBand();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 16,
      decoration: const BoxDecoration(
        color: PokedexColors.hingeShadow,
        border: Border.symmetric(
          horizontal: BorderSide(
            color: PokedexColors.inkDark,
            width: 1.5,
          ),
        ),
      ),
    );
  }
}

class _CoverEmblemPainter extends CustomPainter {
  const _CoverEmblemPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2;

    // Outer dark recessed ring
    final outerRim = Paint()
      ..color = PokedexColors.pokedexRedDark
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, radius, outerRim);

    final borderPaint = Paint()
      ..color = PokedexColors.inkDark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawCircle(center, radius - 1.5, borderPaint);

    // Subtle Pokéball horizontal seam across the emblem
    final seamPaint = Paint()
      ..color = PokedexColors.inkDark
      ..strokeWidth = 3.5;
    canvas.drawLine(
      Offset(center.dx - radius + 4, center.dy),
      Offset(center.dx + radius - 4, center.dy),
      seamPaint,
    );

    // Center glowing cyan core
    final coreRadius = radius * 0.42;
    final glowPaint = Paint()
      ..color = PokedexColors.sensorBlue.withValues(alpha: 0.45)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12);
    canvas.drawCircle(center, coreRadius * 1.25, glowPaint);

    final ringPaint = Paint()
      ..color = PokedexColors.inkLight
      ..style = PaintingStyle.fill;
    canvas.drawCircle(center, coreRadius, ringPaint);
    canvas.drawCircle(center, coreRadius, borderPaint);

    final cyanPaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.3, -0.35),
        colors: const [
          PokedexColors.sensorBlueGlow,
          PokedexColors.sensorBlue,
          PokedexColors.sensorBlueDark,
        ],
      ).createShader(Rect.fromCircle(center: center, radius: coreRadius * 0.72));
    canvas.drawCircle(center, coreRadius * 0.72, cyanPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _YellowLatchPainter extends CustomPainter {
  const _YellowLatchPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width, 0)
      ..lineTo(0, size.height / 2)
      ..lineTo(size.width, size.height)
      ..close();

    final fillPaint = Paint()
      ..color = PokedexColors.ledYellow
      ..style = PaintingStyle.fill;
    final strokePaint = Paint()
      ..color = PokedexColors.inkDark
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round;

    canvas.drawPath(path, fillPaint);
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

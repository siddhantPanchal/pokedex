import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/theme/pokedex_theme.dart';
import 'coordinate_mapper.dart';
import 'vision_detector.dart';

/// Pre-computed viewport rect and visual metadata for a single [TrackedBox].
@immutable
class MappedTrackedBox {
  const MappedTrackedBox({
    required this.box,
    required this.viewportRect,
    required this.bracketColor,
    required this.typeAccentColor,
  });

  final TrackedBox box;
  final Rect viewportRect;
  final Color bracketColor;
  final Color typeAccentColor;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is MappedTrackedBox &&
            box == other.box &&
            viewportRect == other.viewportRect &&
            bracketColor == other.bracketColor &&
            typeAccentColor == other.typeAccentColor;
  }

  @override
  int get hashCode =>
      Object.hash(box, viewportRect, bracketColor, typeAccentColor);
}

/// Interactive Gen-1 Pokédex tactical HUD overlay rendering corner brackets,
/// animated scanline sweep, `PressStart2P` label pills (`#025 PIKACHU 96%` or
/// `SCANNING...`), type color accents, and tap-to-lock hit targets.
class BoundingBoxOverlay extends StatefulWidget {
  const BoundingBoxOverlay({
    super.key,
    required this.boxes,
    required this.imageSize,
    this.rotationDegrees = 0,
    this.boxInSensorCoordinates = false,
    this.mirrorHorizontal = false,
    this.onBoxTap,
    this.showScanlineSweep = true,
    this.animateScanline = true,
    this.showReticleWhenEmpty = true,
  });

  final List<TrackedBox> boxes;
  final Size imageSize;
  final int rotationDegrees;
  final bool boxInSensorCoordinates;
  final bool mirrorHorizontal;
  final ValueChanged<TrackedBox>? onBoxTap;
  final bool showScanlineSweep;
  final bool animateScanline;
  final bool showReticleWhenEmpty;

  @override
  State<BoundingBoxOverlay> createState() => _BoundingBoxOverlayState();
}

class _BoundingBoxOverlayState extends State<BoundingBoxOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _scanController;

  @override
  void initState() {
    super.initState();
    _scanController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if (widget.showScanlineSweep && widget.animateScanline) {
      _scanController.repeat();
    } else {
      _scanController.value = 0.35;
    }
  }

  @override
  void didUpdateWidget(BoundingBoxOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    final shouldAnimate = widget.showScanlineSweep && widget.animateScanline;
    if (shouldAnimate && !_scanController.isAnimating) {
      _scanController.repeat();
    } else if (!shouldAnimate && _scanController.isAnimating) {
      _scanController.stop();
    }
  }

  @override
  void dispose() {
    _scanController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportSize = Size(constraints.maxWidth, constraints.maxHeight);
        if (viewportSize.isEmpty) {
          return const SizedBox.shrink();
        }

        final mappedBoxes = <MappedTrackedBox>[];
        for (final box in widget.boxes) {
          final rect = CoordinateMapper.mapNormalizedRect(
            box.rectNormalized,
            imageSize: widget.imageSize,
            viewportSize: viewportSize,
            rotationDegrees: widget.rotationDegrees,
            boxInSensorCoordinates: widget.boxInSensorCoordinates,
            mirrorHorizontal: widget.mirrorHorizontal,
          );
          if (rect.width < 2 || rect.height < 2) continue;

          final typeAccent = box.primaryType != null
              ? PokedexColors.typeColor(box.primaryType!)
              : PokedexColors.sensorBlue;
          final bracketColor = !box.isIdentified
              ? PokedexColors.ledYellow
              : (box.locked ? typeAccent : PokedexColors.sensorBlue);

          mappedBoxes.add(
            MappedTrackedBox(
              box: box,
              viewportRect: rect,
              bracketColor: bracketColor,
              typeAccentColor: typeAccent,
            ),
          );
        }

        return Stack(
          fit: StackFit.expand,
          children: [
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _scanController,
                  builder: (context, _) {
                    return CustomPaint(
                      painter: BoundingBoxPainter(
                        mappedBoxes: mappedBoxes,
                        scanProgress: _scanController.value,
                        showScanlineSweep: widget.showScanlineSweep,
                        showReticleWhenEmpty: widget.showReticleWhenEmpty,
                      ),
                    );
                  },
                ),
              ),
            ),
            for (final mapped in mappedBoxes) ...[
              _buildBoxHitTarget(mapped, viewportSize),
              _buildLabelPill(mapped, viewportSize),
            ],
          ],
        );
      },
    );
  }

  Widget _buildBoxHitTarget(MappedTrackedBox mapped, Size viewportSize) {
    final rect = mapped.viewportRect;
    final minSize = 36.0;
    final targetW = math.max(minSize, rect.width);
    final targetH = math.max(minSize, rect.height);
    final left = (rect.center.dx - targetW / 2)
        .clamp(0.0, math.max(0.0, viewportSize.width - targetW))
        .toDouble();
    final top = (rect.center.dy - targetH / 2)
        .clamp(0.0, math.max(0.0, viewportSize.height - targetH))
        .toDouble();

    return Positioned(
      left: left,
      top: top,
      width: math.min(targetW, viewportSize.width),
      height: math.min(targetH, viewportSize.height),
      child: Semantics(
        button: widget.onBoxTap != null,
        label: mapped.box.displayLabel,
        child: GestureDetector(
          key: ValueKey('tracked_box_${mapped.box.trackingId}'),
          behavior: HitTestBehavior.opaque,
          onTap: widget.onBoxTap == null
              ? null
              : () => widget.onBoxTap!(mapped.box),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }

  Widget _buildLabelPill(MappedTrackedBox mapped, Size viewportSize) {
    final box = mapped.box;
    final rect = mapped.viewportRect;
    final maxPillWidth = math.max(84.0, viewportSize.width - 12.0);
    final left = rect.left
        .clamp(6.0, math.max(6.0, viewportSize.width - 150.0))
        .toDouble();
    final hasRoomAbove = rect.top >= 28.0;
    final top = hasRoomAbove
        ? rect.top - 24.0
        : (rect.top + 4.0)
            .clamp(4.0, math.max(4.0, viewportSize.height - 26.0))
            .toDouble();

    final pillTextColor = !box.isIdentified
        ? PokedexColors.ledYellow
        : (box.locked ? PokedexColors.inkLight : PokedexColors.sensorBlueGlow);

    return Positioned(
      left: left,
      top: top,
      child: GestureDetector(
        key: ValueKey('tracked_pill_${box.trackingId}'),
        behavior: HitTestBehavior.opaque,
        onTap: widget.onBoxTap == null ? null : () => widget.onBoxTap!(box),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxPillWidth),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
            decoration: BoxDecoration(
              color: PokedexColors.crtScreenDeep.withValues(alpha: 0.90),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: mapped.bracketColor,
                width: box.locked ? 2.0 : 1.4,
              ),
              boxShadow: [
                BoxShadow(
                  color: mapped.bracketColor.withValues(
                    alpha: box.locked ? 0.45 : 0.22,
                  ),
                  blurRadius: box.locked ? 8 : 4,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (box.isIdentified) ...[
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: mapped.typeAccentColor,
                      borderRadius: BorderRadius.circular(2),
                      border: Border.all(
                        color: PokedexColors.inkLight,
                        width: 0.8,
                      ),
                    ),
                  ),
                  const SizedBox(width: 5),
                ] else ...[
                  Container(
                    width: 7,
                    height: 7,
                    decoration: const BoxDecoration(
                      color: PokedexColors.ledYellow,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                ],
                Flexible(
                  child: Text(
                    box.displayLabel,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: PokedexTypography.pressStart2P(
                      size: 8.5,
                      color: pillTextColor,
                      height: 1.1,
                      letterSpacing: 0.3,
                    ),
                  ),
                ),
                if (box.locked) ...[
                  const SizedBox(width: 5),
                  Icon(
                    Icons.lock,
                    size: 10,
                    color: mapped.typeAccentColor,
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// CustomPainter drawing Gen-1 Pokédex tactical corner brackets, animated
/// scanline sweeps, stability progress indicators, and empty-state reticle.
class BoundingBoxPainter extends CustomPainter {
  BoundingBoxPainter({
    required this.mappedBoxes,
    required this.scanProgress,
    this.showScanlineSweep = true,
    this.showReticleWhenEmpty = true,
  });

  final List<MappedTrackedBox> mappedBoxes;
  final double scanProgress;
  final bool showScanlineSweep;
  final bool showReticleWhenEmpty;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;

    if (showScanlineSweep) {
      _paintViewportSweep(canvas, size);
    }

    if (mappedBoxes.isEmpty && showReticleWhenEmpty) {
      _paintCenterReticle(canvas, size);
    }

    for (final mapped in mappedBoxes) {
      _paintBox(canvas, mapped);
    }
  }

  void _paintViewportSweep(Canvas canvas, Size size) {
    final sweepY = scanProgress.clamp(0.0, 1.0) * size.height;
    final beamHeight = math.max(24.0, size.height * 0.12);
    final gradRect = Rect.fromLTWH(0, sweepY - beamHeight, size.width, beamHeight);

    final trailPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          PokedexColors.sensorBlue.withValues(alpha: 0.0),
          PokedexColors.sensorBlue.withValues(alpha: 0.14),
        ],
      ).createShader(gradRect);
    canvas.drawRect(gradRect, trailPaint);

    final linePaint = Paint()
      ..color = PokedexColors.sensorBlueGlow.withValues(alpha: 0.55)
      ..strokeWidth = 1.4;
    canvas.drawLine(Offset(0, sweepY), Offset(size.width, sweepY), linePaint);
  }

  void _paintCenterReticle(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final reticleRadius = math.min(size.width, size.height) * 0.22;
    final reticleRect = Rect.fromCenter(
      center: center,
      width: reticleRadius * 2,
      height: reticleRadius * 2,
    );

    final bracketPaint = Paint()
      ..color = PokedexColors.sensorBlueGlow.withValues(alpha: 0.45)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;

    _drawCornerBrackets(canvas, reticleRect, 14.0, bracketPaint);

    final crossPaint = Paint()
      ..color = PokedexColors.ledGreen.withValues(alpha: 0.55)
      ..strokeWidth = 1.2;
    canvas.drawLine(
      Offset(center.dx - 8, center.dy),
      Offset(center.dx + 8, center.dy),
      crossPaint,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - 8),
      Offset(center.dx, center.dy + 8),
      crossPaint,
    );
  }

  void _paintBox(Canvas canvas, MappedTrackedBox mapped) {
    final rect = mapped.viewportRect;
    final box = mapped.box;
    final color = mapped.bracketColor;

    // Subtle HUD interior tint
    final fillPaint = Paint()
      ..color = color.withValues(alpha: box.locked ? 0.15 : 0.06)
      ..style = PaintingStyle.fill;
    canvas.drawRect(rect, fillPaint);

    // Hairline inner perimeter frame
    final framePaint = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..strokeWidth = 1.0
      ..style = PaintingStyle.stroke;
    canvas.drawRect(rect, framePaint);

    // Local clipped scanline inside unlocked bounding boxes
    if (showScanlineSweep && !box.locked) {
      canvas.save();
      canvas.clipRect(rect);
      final localY = rect.top + (scanProgress * rect.height);
      final localPaint = Paint()
        ..color = color.withValues(alpha: 0.65)
        ..strokeWidth = 1.5;
      canvas.drawLine(
        Offset(rect.left, localY),
        Offset(rect.right, localY),
        localPaint,
      );
      canvas.restore();
    }

    // Glow + thick tactical corner brackets
    final bracketLen = math
        .min(rect.width, rect.height)
        .clamp(24.0, 120.0) *
        0.24;
    if (box.locked) {
      final glowPaint = Paint()
        ..color = color.withValues(alpha: 0.45)
        ..strokeWidth = 6.0
        ..style = PaintingStyle.stroke
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);
      _drawCornerBrackets(canvas, rect, bracketLen, glowPaint);
    }

    final bracketPaint = Paint()
      ..color = color
      ..strokeWidth = box.locked ? 3.2 : 2.4
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.square;
    _drawCornerBrackets(canvas, rect, bracketLen, bracketPaint);

    // Steady ~1.0s auto-lock progress bar along bottom edge
    if (box.isIdentified && !box.locked && box.stabilityProgress > 0.02) {
      final barY = rect.bottom - 3.0;
      final barWidth =
          (rect.width - 8.0).clamp(0.0, rect.width) *
          box.stabilityProgress.clamp(0.0, 1.0);
      if (barWidth > 1.0) {
        final barPaint = Paint()
          ..color = mapped.typeAccentColor
          ..strokeWidth = 3.0
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(
          Offset(rect.left + 4.0, barY),
          Offset(rect.left + 4.0 + barWidth, barY),
          barPaint,
        );
      }
    }
  }

  void _drawCornerBrackets(
    Canvas canvas,
    Rect rect,
    double length,
    Paint paint,
  ) {
    final l = math.min(length, math.min(rect.width, rect.height) / 2);
    if (l <= 0) return;

    final path = Path()
      // Top-left
      ..moveTo(rect.left, rect.top + l)
      ..lineTo(rect.left, rect.top)
      ..lineTo(rect.left + l, rect.top)
      // Top-right
      ..moveTo(rect.right - l, rect.top)
      ..lineTo(rect.right, rect.top)
      ..lineTo(rect.right, rect.top + l)
      // Bottom-right
      ..moveTo(rect.right, rect.bottom - l)
      ..lineTo(rect.right, rect.bottom)
      ..lineTo(rect.right - l, rect.bottom)
      // Bottom-left
      ..moveTo(rect.left + l, rect.bottom)
      ..lineTo(rect.left, rect.bottom)
      ..lineTo(rect.left, rect.bottom - l);

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant BoundingBoxPainter oldDelegate) {
    return oldDelegate.scanProgress != scanProgress ||
        oldDelegate.showScanlineSweep != showScanlineSweep ||
        oldDelegate.showReticleWhenEmpty != showReticleWhenEmpty ||
        !listEquals(oldDelegate.mappedBoxes, mappedBoxes);
  }
}

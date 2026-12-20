import 'dart:math' as math;
import 'dart:ui' show Rect, Size;

/// Metadata describing how an image of [sourceWidth]x[sourceHeight] was
/// aspect-preserving letterboxed into a square [targetSize]x[targetSize] canvas.
class LetterboxTransform {
  const LetterboxTransform({
    required this.sourceWidth,
    required this.sourceHeight,
    required this.targetSize,
    required this.scale,
    required this.scaledWidth,
    required this.scaledHeight,
    required this.padX,
    required this.padY,
  });

  final int sourceWidth;
  final int sourceHeight;
  final int targetSize;
  final double scale;
  final double scaledWidth;
  final double scaledHeight;
  final double padX;
  final double padY;

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is LetterboxTransform &&
            sourceWidth == other.sourceWidth &&
            sourceHeight == other.sourceHeight &&
            targetSize == other.targetSize &&
            scale == other.scale &&
            padX == other.padX &&
            padY == other.padY;
  }

  @override
  int get hashCode =>
      Object.hash(sourceWidth, sourceHeight, targetSize, scale, padX, padY);
}

/// Pure Dart coordinate mapper translating normalized `[ymin, xmin, ymax, xmax]`
/// (`0..1000`) vision detections from camera image coordinates onto Flutter
/// `BoxFit.cover` viewport `Rect`s, accounting for Android sensor rotations
/// (`0`, `90`, `180`, `270`) and aspect-ratio crop offsets.
abstract final class CoordinateMapper {
  static const double normalizedExtent = 1000.0;

  /// Normalizes an arbitrary sensor rotation angle in degrees to `0`, `90`,
  /// `180`, or `270`.
  static int normalizeRotationDegrees(int degrees) {
    final mod = ((degrees % 360) + 360) % 360;
    if (mod >= 45 && mod < 135) return 90;
    if (mod >= 135 && mod < 225) return 180;
    if (mod >= 225 && mod < 315) return 270;
    return 0;
  }

  /// Returns the post-rotation display dimensions of a raw camera frame.
  static Size orientedImageSize(Size imageSize, int rotationDegrees) {
    if (imageSize.width <= 0 || imageSize.height <= 0) {
      return Size.zero;
    }
    final normalized = normalizeRotationDegrees(rotationDegrees);
    if (normalized == 90 || normalized == 270) {
      return Size(imageSize.height, imageSize.width);
    }
    return imageSize;
  }

  /// Computes the rendered `BoxFit.cover` [Rect] of an already-oriented image
  /// inside [viewportSize]. Crop margins appear as negative `left`/`top` offsets
  /// and dimensions exceeding [viewportSize].
  static Rect coverFittedImageRect({
    required Size orientedSize,
    required Size viewportSize,
  }) {
    if (orientedSize.width <= 0 ||
        orientedSize.height <= 0 ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return Rect.zero;
    }

    final scaleX = viewportSize.width / orientedSize.width;
    final scaleY = viewportSize.height / orientedSize.height;
    final scale = math.max(scaleX, scaleY);

    final scaledW = orientedSize.width * scale;
    final scaledH = orientedSize.height * scale;
    final dx = (viewportSize.width - scaledW) / 2.0;
    final dy = (viewportSize.height - scaledH) / 2.0;

    return Rect.fromLTWH(dx, dy, scaledW, scaledH);
  }

  /// Rotates a normalized `[ymin, xmin, ymax, xmax]` (`0..1000`) box from raw
  /// camera sensor coordinates into upright display coordinates according to
  /// [rotationDegrees] (`0`, `90`, `180`, `270`) and optional [mirrorHorizontal].
  static List<double> rotateNormalizedBox(
    List<num> box2d, {
    int rotationDegrees = 0,
    bool mirrorHorizontal = false,
  }) {
    final clamped = clampNormalizedBox(box2d);
    final ymin = clamped[0];
    final xmin = clamped[1];
    final ymax = clamped[2];
    final xmax = clamped[3];

    final rot = normalizeRotationDegrees(rotationDegrees);
    List<double> rotated;
    switch (rot) {
      case 90:
        rotated = [
          xmin,
          normalizedExtent - ymax,
          xmax,
          normalizedExtent - ymin,
        ];
        break;
      case 180:
        rotated = [
          normalizedExtent - ymax,
          normalizedExtent - xmax,
          normalizedExtent - ymin,
          normalizedExtent - xmin,
        ];
        break;
      case 270:
        rotated = [
          normalizedExtent - xmax,
          ymin,
          normalizedExtent - xmin,
          ymax,
        ];
        break;
      default:
        rotated = [ymin, xmin, ymax, xmax];
        break;
    }

    if (mirrorHorizontal) {
      rotated = [
        rotated[0],
        normalizedExtent - rotated[3],
        rotated[2],
        normalizedExtent - rotated[1],
      ];
    }

    return clampNormalizedBox(rotated);
  }

  /// Ensures a `[ymin, xmin, ymax, xmax]` box has 4 ordered values in `0..1000`.
  static List<double> clampNormalizedBox(List<num> box2d) {
    if (box2d.length < 4) {
      return const [0.0, 0.0, 0.0, 0.0];
    }
    double clampCoord(num value) {
      final d = value.toDouble();
      if (d.isNaN || d.isInfinite) return 0.0;
      return d.clamp(0.0, normalizedExtent);
    }

    var ymin = clampCoord(box2d[0]);
    var xmin = clampCoord(box2d[1]);
    var ymax = clampCoord(box2d[2]);
    var xmax = clampCoord(box2d[3]);

    if (ymin > ymax) {
      final tmp = ymin;
      ymin = ymax;
      ymax = tmp;
    }
    if (xmin > xmax) {
      final tmp = xmin;
      xmin = xmax;
      xmax = tmp;
    }

    return [ymin, xmin, ymax, xmax];
  }

  /// Maps normalized integer `[ymin, xmin, ymax, xmax]` (`0..1000`) coordinates
  /// onto a Flutter `BoxFit.cover` viewport [Rect].
  ///
  /// When [boxInSensorCoordinates] is `true` (default), [box2d] is rotated by
  /// [rotationDegrees] before being mapped onto the rotated [imageSize].
  /// When `false`, [box2d] is assumed to already be in upright display
  /// coordinates while [imageSize] is still rotated by [rotationDegrees] to
  /// determine the `BoxFit.cover` aspect ratio.
  static Rect mapNormalizedBox(
    List<int> box2d, {
    required Size imageSize,
    required Size viewportSize,
    int rotationDegrees = 0,
    bool boxInSensorCoordinates = true,
    bool mirrorHorizontal = false,
    bool clampToViewport = true,
  }) {
    return mapNormalizedRect(
      box2d.map((v) => v.toDouble()).toList(growable: false),
      imageSize: imageSize,
      viewportSize: viewportSize,
      rotationDegrees: rotationDegrees,
      boxInSensorCoordinates: boxInSensorCoordinates,
      mirrorHorizontal: mirrorHorizontal,
      clampToViewport: clampToViewport,
    );
  }

  /// Maps normalized floating-point `[ymin, xmin, ymax, xmax]` (`0..1000`)
  /// coordinates onto a Flutter `BoxFit.cover` viewport [Rect].
  static Rect mapNormalizedRect(
    List<double> box2d, {
    required Size imageSize,
    required Size viewportSize,
    int rotationDegrees = 0,
    bool boxInSensorCoordinates = true,
    bool mirrorHorizontal = false,
    bool clampToViewport = true,
  }) {
    if (box2d.length < 4 ||
        imageSize.width <= 0 ||
        imageSize.height <= 0 ||
        viewportSize.width <= 0 ||
        viewportSize.height <= 0) {
      return Rect.zero;
    }

    final uprightBox = boxInSensorCoordinates
        ? rotateNormalizedBox(
            box2d,
            rotationDegrees: rotationDegrees,
            mirrorHorizontal: mirrorHorizontal,
          )
        : rotateNormalizedBox(
            box2d,
            rotationDegrees: 0,
            mirrorHorizontal: mirrorHorizontal,
          );

    final oriented = orientedImageSize(imageSize, rotationDegrees);
    final fitted = coverFittedImageRect(
      orientedSize: oriented,
      viewportSize: viewportSize,
    );
    if (fitted == Rect.zero) {
      return Rect.zero;
    }

    final left = fitted.left + (uprightBox[1] / normalizedExtent) * fitted.width;
    final top = fitted.top + (uprightBox[0] / normalizedExtent) * fitted.height;
    final right =
        fitted.left + (uprightBox[3] / normalizedExtent) * fitted.width;
    final bottom =
        fitted.top + (uprightBox[2] / normalizedExtent) * fitted.height;

    final rawRect = Rect.fromLTRB(left, top, right, bottom);
    if (!clampToViewport) {
      return rawRect;
    }

    final clampedLeft = left.clamp(0.0, viewportSize.width);
    final clampedTop = top.clamp(0.0, viewportSize.height);
    final clampedRight = right.clamp(0.0, viewportSize.width);
    final clampedBottom = bottom.clamp(0.0, viewportSize.height);

    if (clampedRight <= clampedLeft || clampedBottom <= clampedTop) {
      return Rect.fromLTRB(
        clampedLeft,
        clampedTop,
        math.max(clampedLeft, clampedRight),
        math.max(clampedTop, clampedBottom),
      );
    }
    return Rect.fromLTRB(clampedLeft, clampedTop, clampedRight, clampedBottom);
  }

  /// Computes the scale and padding parameters used to letterbox a
  /// [sourceWidth]x[sourceHeight] image into a [targetSize]x[targetSize] square.
  static LetterboxTransform computeLetterboxTransform({
    required int sourceWidth,
    required int sourceHeight,
    int targetSize = 512,
  }) {
    if (sourceWidth <= 0 || sourceHeight <= 0 || targetSize <= 0) {
      return LetterboxTransform(
        sourceWidth: math.max(1, sourceWidth),
        sourceHeight: math.max(1, sourceHeight),
        targetSize: math.max(1, targetSize),
        scale: 1.0,
        scaledWidth: math.max(1, targetSize).toDouble(),
        scaledHeight: math.max(1, targetSize).toDouble(),
        padX: 0.0,
        padY: 0.0,
      );
    }

    final scale = math.min(
      targetSize / sourceWidth.toDouble(),
      targetSize / sourceHeight.toDouble(),
    );
    final scaledWidth = sourceWidth * scale;
    final scaledHeight = sourceHeight * scale;
    final padX = (targetSize - scaledWidth) / 2.0;
    final padY = (targetSize - scaledHeight) / 2.0;

    return LetterboxTransform(
      sourceWidth: sourceWidth,
      sourceHeight: sourceHeight,
      targetSize: targetSize,
      scale: scale,
      scaledWidth: scaledWidth,
      scaledHeight: scaledHeight,
      padX: padX,
      padY: padY,
    );
  }

  /// Maps a normalized `[ymin, xmin, ymax, xmax]` (`0..1000`) box produced on a
  /// letterboxed square canvas back to the original un-letterboxed image's
  /// normalized `0..1000` coordinate space.
  static List<double> unletterboxNormalizedBox(
    List<num> letterboxedBox2d,
    LetterboxTransform transform,
  ) {
    final clamped = clampNormalizedBox(letterboxedBox2d);
    if (transform.scaledWidth <= 0 || transform.scaledHeight <= 0) {
      return clamped;
    }

    double mapAxis(double normCoord, double pad, double scaledExtent) {
      final canvasPx = (normCoord / normalizedExtent) * transform.targetSize;
      final contentPx = canvasPx - pad;
      return (contentPx / scaledExtent) * normalizedExtent;
    }

    return clampNormalizedBox([
      mapAxis(clamped[0], transform.padY, transform.scaledHeight),
      mapAxis(clamped[1], transform.padX, transform.scaledWidth),
      mapAxis(clamped[2], transform.padY, transform.scaledHeight),
      mapAxis(clamped[3], transform.padX, transform.scaledWidth),
    ]);
  }
}

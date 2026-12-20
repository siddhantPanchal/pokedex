import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/providers/app_providers.dart';
import '../../core/theme/pokedex_theme.dart';
import 'bounding_box_overlay.dart';
import 'coordinate_mapper.dart';
import 'hybrid_fusion_coordinator.dart';
import 'vision_detector.dart';

/// Factory wired into `visionPipelineServiceProvider` in `main.dart`.
VisionPipelineService createVisionPipelineService(Ref ref) {
  final coordinator = HybridFusionCoordinator(
    mirageDetector: MirageVisionDetector(),
    cloudDetector: CloudVisionDetector(
      backendUrlReader: () => ref.read(backendUrlProvider),
    ),
    repository: ref.read(pokedexRepositoryProvider),
    sfxService: ref.read(pokedexSfxServiceProvider),
    dexterLiveServiceReader: () => ref.read(dexterLiveServiceProvider),
    ref: ref,
  );
  ref.onDispose(coordinator.dispose);
  return coordinator;
}

/// Live Gen-1 Pokédex optical scanner viewport managing Android CameraX,
/// hybrid Cactus Mirage + Gemini Vision overlays, shutter flash, and hardware
/// scan button triggers.
class PokedexScannerViewport extends ConsumerStatefulWidget {
  const PokedexScannerViewport({
    super.key,
    this.showStatusHud = true,
    this.onPokemonLocked,
    this.enableCamera = true,
    this.availableCamerasLoader,
    this.permissionRequester,
  });

  final bool showStatusHud;
  final ValueChanged<VisionDetection>? onPokemonLocked;
  final bool enableCamera;
  final Future<List<CameraDescription>> Function()? availableCamerasLoader;
  final Future<bool> Function()? permissionRequester;

  @override
  ConsumerState<PokedexScannerViewport> createState() =>
      _PokedexScannerViewportState();
}

class _PokedexScannerViewportState extends ConsumerState<PokedexScannerViewport>
    with WidgetsBindingObserver {
  CameraController? _cameraController;
  CameraDescription? _cameraDescription;
  bool _isInitializingCamera = false;
  bool _convertingFrame = false;
  bool _showFlash = false;
  String? _standbyMessage;
  Uint8List? _latestJpegFrame;
  DateTime _lastFrameDispatchedAt =
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  DateTime _lastLiveVideoSentAt =
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  Timer? _flashTimer;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Future<void>.microtask(_initializeScanner);
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _flashTimer?.cancel();
    _flashTimer = null;
    unawaited(_disposeCameraController());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!widget.enableCamera || _disposed) return;

    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_disposeCameraController());
    } else if (state == AppLifecycleState.resumed &&
        _cameraController == null &&
        !_isInitializingCamera) {
      unawaited(_initializeCamera());
    }
  }

  Future<void> _initializeScanner() async {
    if (_disposed || !mounted) return;
    final pipeline = ref.read(visionPipelineServiceProvider);
    await pipeline.initialize();
    if (_disposed || !mounted) return;

    if (!widget.enableCamera) {
      setState(() {
        _standbyMessage = 'STANDBY · CAMERA DISABLED';
      });
      return;
    }

    await _initializeCamera();
  }

  Future<bool> _requestCameraPermission() async {
    if (widget.permissionRequester != null) {
      return widget.permissionRequester!();
    }
    if (!Platform.isAndroid && !Platform.isIOS) {
      return true;
    }
    try {
      final status = await Permission.camera.request();
      return status.isGranted;
    } on MissingPluginException {
      return true;
    } catch (_) {
      return true;
    }
  }

  Future<void> _initializeCamera() async {
    if (_isInitializingCamera || _disposed) return;
    _isInitializingCamera = true;
    if (mounted) {
      setState(() {
        _standbyMessage = 'INITIALIZING OPTICAL SENSOR...';
      });
    }

    try {
      final granted = await _requestCameraPermission();
      if (!granted) {
        if (mounted && !_disposed) {
          ref.read(scannerStatusProvider.notifier).setCameraReady(false);
          ref
              .read(scannerStatusProvider.notifier)
              .setError('CAMERA PERMISSION DENIED');
          setState(() {
            _standbyMessage = 'CAMERA PERMISSION REQUIRED';
          });
        }
        return;
      }

      final cameras = await (widget.availableCamerasLoader != null
          ? widget.availableCamerasLoader!()
          : availableCameras());

      if (cameras.isEmpty) {
        if (mounted && !_disposed) {
          ref.read(scannerStatusProvider.notifier).setCameraReady(false);
          setState(() {
            _standbyMessage = 'STANDBY · NO CAMERA DETECTED';
          });
        }
        return;
      }

      final selected = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      _cameraDescription = selected;

      final controller = CameraController(
        selected,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420,
      );
      await controller.initialize();
      if (_disposed || !mounted) {
        await controller.dispose();
        return;
      }

      _cameraController = controller;
      ref.read(scannerStatusProvider.notifier).setCameraReady(true);
      setState(() {
        _standbyMessage = null;
      });

      if (controller.supportsImageStreaming()) {
        await controller.startImageStream(_onCameraImage);
      }
    } on MissingPluginException {
      if (mounted && !_disposed) {
        ref.read(scannerStatusProvider.notifier).setCameraReady(false);
        setState(() {
          _standbyMessage = 'STANDBY · OPTICAL SENSOR OFFLINE';
        });
      }
    } on CameraException catch (e) {
      if (mounted && !_disposed) {
        ref.read(scannerStatusProvider.notifier).setCameraReady(false);
        ref
            .read(scannerStatusProvider.notifier)
            .setError(e.description ?? e.code);
        setState(() {
          _standbyMessage = 'SENSOR ERROR: ${e.code.toUpperCase()}';
        });
      }
    } catch (e) {
      if (mounted && !_disposed) {
        ref.read(scannerStatusProvider.notifier).setCameraReady(false);
        setState(() {
          _standbyMessage = 'STANDBY · SENSOR UNAVAILABLE';
        });
      }
    } finally {
      _isInitializingCamera = false;
    }
  }

  Future<void> _disposeCameraController() async {
    final controller = _cameraController;
    _cameraController = null;
    if (controller == null) return;
    try {
      if (controller.value.isStreamingImages) {
        await controller.stopImageStream();
      }
    } catch (_) {}
    try {
      await controller.dispose();
    } catch (_) {}
    if (mounted && !_disposed) {
      ref.read(scannerStatusProvider.notifier).setCameraReady(false);
    }
  }

  void _onCameraImage(CameraImage image) {
    if (_disposed || !mounted || _convertingFrame) return;

    final now = DateTime.now().toUtc();
    final pipeline = ref.read(visionPipelineServiceProvider);
    final minInterval = pipeline is HybridFusionCoordinator &&
            pipeline.isMirageAvailable
        ? const Duration(milliseconds: 240)
        : const Duration(milliseconds: 850);

    if (now.difference(_lastFrameDispatchedAt) < minInterval) {
      return;
    }

    _convertingFrame = true;
    _lastFrameDispatchedAt = now;
    final sensorOrientation = _cameraDescription?.sensorOrientation ?? 0;

    unawaited(_processCameraImageAsync(image, sensorOrientation));
  }

  Future<void> _processCameraImageAsync(
    CameraImage image,
    int sensorOrientation,
  ) async {
    try {
      final jpegBytes = await _encodeCameraImageToUprightJpeg(
        image,
        sensorOrientation: sensorOrientation,
      );
      if (jpegBytes == null || _disposed || !mounted) return;
      _latestJpegFrame = jpegBytes;

      final pipeline = ref.read(visionPipelineServiceProvider);
      if (pipeline is HybridFusionCoordinator) {
        await pipeline.processLiveFrame(
          jpegBytes,
          onPokemonLocked: widget.onPokemonLocked,
        );
      } else {
        await pipeline.identifyFrame(jpegBytes);
      }

      // Forward a throttled frame to Dexter Live if voice session is connected.
      final voiceState = ref.read(dexterVoiceStateProvider);
      final now = DateTime.now().toUtc();
      if (voiceState.isConnected &&
          now.difference(_lastLiveVideoSentAt) >=
              const Duration(milliseconds: 1500)) {
        _lastLiveVideoSentAt = now;
        unawaited(
          ref.read(dexterLiveServiceProvider).sendVideoFrame(jpegBytes),
        );
      }
    } catch (e) {
      debugPrint('PokedexScannerViewport frame pipeline warning: $e');
    } finally {
      _convertingFrame = false;
    }
  }

  Future<void> _handleScanTrigger() async {
    if (_disposed || !mounted) return;
    final sfx = ref.read(pokedexSfxServiceProvider);
    unawaited(sfx.playScan());

    final pipeline = ref.read(visionPipelineServiceProvider);
    Uint8List? frameBytes = _latestJpegFrame;

    if (frameBytes == null &&
        _cameraController != null &&
        _cameraController!.value.isInitialized &&
        !_cameraController!.value.isTakingPicture) {
      try {
        final shot = await _cameraController!.takePicture();
        frameBytes = await shot.readAsBytes();
        _latestJpegFrame = frameBytes;
      } catch (e) {
        debugPrint('Instant capture fallback warning: $e');
      }
    }

    if (_disposed || !mounted) return;

    if (pipeline is HybridFusionCoordinator) {
      if (frameBytes != null) {
        await pipeline.processLiveFrame(
          frameBytes,
          forceCloud: true,
          lockImmediatelyIfIdentified: true,
          onPokemonLocked: widget.onPokemonLocked,
        );
      } else {
        await pipeline.lockTopIdentifiedBox(
          onPokemonLocked: widget.onPokemonLocked,
        );
      }
      return;
    }

    if (frameBytes != null) {
      final detections = await pipeline.identifyFrame(frameBytes);
      if (detections.isNotEmpty && mounted && !_disposed) {
        final top = detections.first;
        ref.read(scannerStatusProvider.notifier).setDetection(top);
        _triggerFlashOverlay();
        widget.onPokemonLocked?.call(top);
      }
    }
  }

  void _triggerFlashOverlay() {
    if (!mounted || _disposed) return;
    _flashTimer?.cancel();
    setState(() => _showFlash = true);
    _flashTimer = Timer(const Duration(milliseconds: 180), () {
      if (mounted && !_disposed) {
        setState(() => _showFlash = false);
      }
    });
  }

  Future<void> _handleBoxTap(TrackedBox box) async {
    final pipeline = ref.read(visionPipelineServiceProvider);
    if (pipeline is HybridFusionCoordinator) {
      await pipeline.lockTrackedBox(
        box.trackingId,
        currentFrameBytes: _latestJpegFrame,
        onPokemonLocked: widget.onPokemonLocked,
      );
      return;
    }

    final det = box.toVisionDetection();
    if (det != null) {
      _triggerFlashOverlay();
      ref.read(scannerStatusProvider.notifier).setDetection(det);
      widget.onPokemonLocked?.call(det);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(scanTriggerProvider, (previous, next) {
      if (previous != next) {
        unawaited(_handleScanTrigger());
      }
    });
    ref.listen<int>(scannerFlashProvider, (previous, next) {
      if (previous != next) {
        _triggerFlashOverlay();
      }
    });

    final boxes = ref.watch(trackedBoxesProvider);
    final status = ref.watch(scannerStatusProvider);
    final controller = _cameraController;
    final hasLiveCamera = controller != null &&
        controller.value.isInitialized &&
        !controller.value.hasError;

    final rawPreviewSize = hasLiveCamera
        ? (controller.value.previewSize ?? const Size(1280, 720))
        : const Size(720, 1280);
    final sensorRotation =
        hasLiveCamera ? (_cameraDescription?.sensorOrientation ?? 0) : 0;
    final orientedPreviewSize = CoordinateMapper.orientedImageSize(
      rawPreviewSize,
      sensorRotation,
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: Container(
        color: PokedexColors.crtScreenDeep,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (hasLiveCamera)
              Positioned.fill(
                child: ClipRect(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: math.max(1, orientedPreviewSize.width),
                      height: math.max(1, orientedPreviewSize.height),
                      child: CameraPreview(controller),
                    ),
                  ),
                ),
              )
            else
              _buildStandbyBackdrop(status),

            Positioned.fill(
              child: BoundingBoxOverlay(
                boxes: boxes,
                imageSize: rawPreviewSize,
                rotationDegrees: sensorRotation,
                boxInSensorCoordinates: false,
                mirrorHorizontal: hasLiveCamera &&
                    _cameraDescription?.lensDirection ==
                        CameraLensDirection.front,
                onBoxTap: _handleBoxTap,
              ),
            ),

            // Optical shutter flash
            IgnorePointer(
              child: AnimatedOpacity(
                opacity: _showFlash ? 0.72 : 0.0,
                duration: const Duration(milliseconds: 110),
                child: Container(color: PokedexColors.sensorBlueGlow),
              ),
            ),

            if (widget.showStatusHud) _buildStatusHud(status, boxes),
          ],
        ),
      ),
    );
  }

  Widget _buildStandbyBackdrop(ScannerStatusState status) {
    final label = _standbyMessage ?? status.statusMessage;
    return Container(
      decoration: const BoxDecoration(
        gradient: RadialGradient(
          colors: [
            PokedexColors.crtScreenDark,
            PokedexColors.crtScreenDeep,
          ],
          radius: 0.95,
        ),
      ),
      alignment: Alignment.center,
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            status.lastError != null
                ? Icons.videocam_off_outlined
                : Icons.center_focus_strong,
            size: 32,
            color: status.lastError != null
                ? PokedexColors.ledRed
                : PokedexColors.crtInkMuted,
          ),
          const SizedBox(height: 10),
          Text(
            label,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: PokedexTypography.pressStart2P(
              size: 9,
              color: PokedexColors.crtInkLight,
              height: 1.4,
            ),
          ),
          if (widget.enableCamera && !_isInitializingCamera) ...[
            const SizedBox(height: 10),
            GestureDetector(
              onTap: () => unawaited(_initializeCamera()),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: PokedexColors.dpadCharcoal,
                  borderRadius: BorderRadius.circular(5),
                  border: Border.all(
                    color: PokedexColors.sensorBlue,
                    width: 1.2,
                  ),
                ),
                child: Text(
                  'RETRY SENSOR',
                  style: PokedexTypography.pressStart2P(
                    size: 8,
                    color: PokedexColors.sensorBlueGlow,
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildStatusHud(ScannerStatusState status, List<TrackedBox> boxes) {
    final activeDet = status.activeDetection;
    final hasLocked = boxes.any((b) => b.locked);

    return Positioned.fill(
      child: Padding(
        padding: const EdgeInsets.all(8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: PokedexColors.crtScreenDeep.withValues(alpha: 0.85),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(
                        color: status.isModelLoaded
                            ? PokedexColors.ledGreen
                            : PokedexColors.sensorBlue,
                        width: 1.2,
                      ),
                    ),
                    child: Text(
                      status.isModelLoaded ? 'MIRAGE+CLOUD' : 'GEMINI VISION',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: PokedexTypography.pressStart2P(
                        size: 7.5,
                        color: status.isModelLoaded
                            ? PokedexColors.ledGreen
                            : PokedexColors.sensorBlueGlow,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color:
                            PokedexColors.crtScreenDeep.withValues(alpha: 0.85),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: status.lastError != null
                              ? PokedexColors.ledRed
                              : PokedexColors.crtInkMuted,
                          width: 1.0,
                        ),
                      ),
                      child: Text(
                        status.statusMessage,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PokedexTypography.pressStart2P(
                          size: 7.5,
                          color: status.lastError != null
                              ? PokedexColors.ledRed
                              : PokedexColors.crtInkLight,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
            if (activeDet != null || hasLocked)
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: PokedexColors.crtScreenDeep.withValues(alpha: 0.90),
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: PokedexColors.ledGreen,
                      width: 1.4,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          activeDet != null
                              ? 'LOCKED #${activeDet.pokemonId.toString().padLeft(3, '0')} ${activeDet.name.toUpperCase()}'
                              : 'TARGET LOCKED',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: PokedexTypography.pressStart2P(
                            size: 8,
                            color: PokedexColors.ledGreen,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      GestureDetector(
                        onTap: () {
                          final pipeline =
                              ref.read(visionPipelineServiceProvider);
                          if (pipeline is HybridFusionCoordinator) {
                            pipeline.unlockAll();
                          } else {
                            ref
                                .read(scannerStatusProvider.notifier)
                                .clearDetection();
                          }
                        },
                        child: Text(
                          'RESCAN',
                          style: PokedexTypography.pressStart2P(
                            size: 7.5,
                            color: PokedexColors.ledYellow,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Converts a live [CameraImage] (`yuv420`, `nv21`, `bgra8888`, or `jpeg`) into
/// upright RGB JPEG bytes inside a short-lived background [Isolate].
Future<Uint8List?> _encodeCameraImageToUprightJpeg(
  CameraImage image, {
  required int sensorOrientation,
}) async {
  final group = image.format.group;
  if (group == ImageFormatGroup.jpeg && image.planes.isNotEmpty) {
    final raw = Uint8List.fromList(image.planes.first.bytes);
    return Isolate.run(() {
      if (sensorOrientation % 360 == 0) return raw;
      final decoded = img.decodeImage(raw);
      if (decoded == null) return raw;
      final rotated = img.copyRotate(decoded, angle: sensorOrientation);
      return Uint8List.fromList(img.encodeJpg(rotated, quality: 85));
    });
  }

  final width = image.width;
  final height = image.height;
  if (width <= 0 || height <= 0 || image.planes.isEmpty) {
    return null;
  }

  final planeBytes = image.planes
      .map((plane) => TransferableTypedData.fromList([plane.bytes]))
      .toList(growable: false);
  final rowStrides = image.planes.map((p) => p.bytesPerRow).toList(growable: false);
  final pixelStrides =
      image.planes.map((p) => p.bytesPerPixel ?? 1).toList(growable: false);

  return Isolate.run(() {
    final planes = planeBytes
        .map((t) => t.materialize().asUint8List())
        .toList(growable: false);

    img.Image? rgb;
    if (group == ImageFormatGroup.bgra8888 && planes.isNotEmpty) {
      rgb = img.Image.fromBytes(
        width: width,
        height: height,
        bytes: planes.first.buffer,
        order: img.ChannelOrder.bgra,
        numChannels: 4,
      ).convert(numChannels: 3);
    } else if (group == ImageFormatGroup.yuv420 && planes.length >= 3) {
      rgb = _yuv420ToRgb(
        width: width,
        height: height,
        yPlane: planes[0],
        uPlane: planes[1],
        vPlane: planes[2],
        yRowStride: rowStrides[0],
        yPixelStride: pixelStrides[0],
        uvRowStride: rowStrides[1],
        uvPixelStride: pixelStrides[1],
      );
    } else if (group == ImageFormatGroup.nv21 && planes.isNotEmpty) {
      rgb = _nv21ToRgb(
        width: width,
        height: height,
        planes: planes,
        rowStrides: rowStrides,
      );
    }

    if (rgb == null) return null;

    final rot = CoordinateMapper.normalizeRotationDegrees(sensorOrientation);
    final upright = rot == 0 ? rgb : img.copyRotate(rgb, angle: rot);
    return Uint8List.fromList(img.encodeJpg(upright, quality: 85));
  });
}

img.Image _yuv420ToRgb({
  required int width,
  required int height,
  required Uint8List yPlane,
  required Uint8List uPlane,
  required Uint8List vPlane,
  required int yRowStride,
  required int yPixelStride,
  required int uvRowStride,
  required int uvPixelStride,
}) {
  final out = img.Image(width: width, height: height, numChannels: 3);
  for (var y = 0; y < height; y++) {
    final yRowOffset = y * yRowStride;
    final uvRowOffset = (y >> 1) * uvRowStride;
    for (var x = 0; x < width; x++) {
      final yIndex = yRowOffset + x * yPixelStride;
      final uvIndex = uvRowOffset + (x >> 1) * uvPixelStride;
      if (yIndex >= yPlane.length ||
          uvIndex >= uPlane.length ||
          uvIndex >= vPlane.length) {
        continue;
      }

      final yp = yPlane[yIndex];
      final up = uPlane[uvIndex] - 128;
      final vp = vPlane[uvIndex] - 128;

      final r = (yp + (1.402 * vp)).round().clamp(0, 255);
      final g = (yp - (0.344136 * up) - (0.714136 * vp)).round().clamp(0, 255);
      final b = (yp + (1.772 * up)).round().clamp(0, 255);
      out.setPixelRgb(x, y, r, g, b);
    }
  }
  return out;
}

img.Image _nv21ToRgb({
  required int width,
  required int height,
  required List<Uint8List> planes,
  required List<int> rowStrides,
}) {
  final out = img.Image(width: width, height: height, numChannels: 3);
  final yPlane = planes[0];
  final yStride = rowStrides[0];
  final vuPlane = planes.length > 1 ? planes[1] : planes[0];
  final vuOffsetBase = planes.length > 1 ? 0 : yStride * height;
  final vuStride = planes.length > 1 ? rowStrides[1] : width;

  for (var y = 0; y < height; y++) {
    final yRow = y * yStride;
    final vuRow = vuOffsetBase + (y >> 1) * vuStride;
    for (var x = 0; x < width; x++) {
      final yIdx = yRow + x;
      final vuIdx = vuRow + (x & ~1);
      if (yIdx >= yPlane.length || vuIdx + 1 >= vuPlane.length) continue;

      final yp = yPlane[yIdx];
      final vp = vuPlane[vuIdx] - 128;
      final up = vuPlane[vuIdx + 1] - 128;

      final r = (yp + (1.402 * vp)).round().clamp(0, 255);
      final g = (yp - (0.344136 * up) - (0.714136 * vp)).round().clamp(0, 255);
      final b = (yp + (1.772 * up)).round().clamp(0, 255);
      out.setPixelRgb(x, y, r, g, b);
    }
  }
  return out;
}

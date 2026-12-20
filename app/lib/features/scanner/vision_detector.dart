import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math' as math;

import 'package:cactus/cactus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/providers/app_providers.dart';
import '../../data/repositories/pokedex_repository.dart';
import 'coordinate_mapper.dart';

/// Origin detector that produced or last refined a [TrackedBox].
enum TrackedBoxSource {
  mirage,
  gemini,
}

/// Live tracked subject box displayed over the scanner viewport.
@immutable
class TrackedBox {
  const TrackedBox({
    required this.trackingId,
    this.pokemonId,
    required this.label,
    required this.confidence,
    required this.rectNormalized,
    required this.source,
    this.visualMedium = 'unknown',
    this.ocrText,
    this.locked = false,
    this.primaryType,
    this.lastSeenAt,
    this.stabilityProgress = 0.0,
  });

  final String trackingId;
  final int? pokemonId;
  final String label;
  final double confidence;

  /// Normalized `[ymin, xmin, ymax, xmax]` bounds in `0..1000`.
  final List<double> rectNormalized;
  final TrackedBoxSource source;
  final String visualMedium;
  final String? ocrText;
  final bool locked;
  final String? primaryType;
  final DateTime? lastSeenAt;

  /// Progress (`0.0..1.0`) toward steady ~1.0s auto-lock.
  final double stabilityProgress;

  bool get isIdentified =>
      pokemonId != null && pokemonId! >= 1 && pokemonId! <= 151;

  VisionSource get visionSource => source == TrackedBoxSource.mirage
      ? VisionSource.cactusMirage
      : VisionSource.geminiVision;

  /// Integer `[ymin, xmin, ymax, xmax]` bounds clamped to `0..1000`.
  List<int> get box2dInt => rectNormalized
      .take(4)
      .map((v) => v.round().clamp(0, 1000))
      .toList(growable: false);

  /// Formatted Gen-1 tactical label pill (`#025 PIKACHU 96%` or `SCANNING...`).
  String get displayLabel {
    if (isIdentified) {
      final padded = pokemonId!.toString().padLeft(3, '0');
      final pct = (confidence.clamp(0.0, 1.0) * 100).round();
      return '#$padded ${label.toUpperCase()} $pct%';
    }
    return 'SCANNING...';
  }

  /// Converts an identified box to the core [VisionDetection] contract.
  VisionDetection? toVisionDetection() {
    if (!isIdentified) return null;
    return VisionDetection(
      pokemonId: pokemonId!,
      name: label,
      confidence: confidence.clamp(0.0, 1.0),
      source: visionSource,
      box2d: box2dInt,
      visualMedium: visualMedium,
      timestamp: lastSeenAt ?? DateTime.now().toUtc(),
    );
  }

  TrackedBox copyWith({
    String? trackingId,
    int? pokemonId,
    bool clearPokemonId = false,
    String? label,
    double? confidence,
    List<double>? rectNormalized,
    TrackedBoxSource? source,
    String? visualMedium,
    String? ocrText,
    bool clearOcrText = false,
    bool? locked,
    String? primaryType,
    bool clearPrimaryType = false,
    DateTime? lastSeenAt,
    double? stabilityProgress,
  }) {
    return TrackedBox(
      trackingId: trackingId ?? this.trackingId,
      pokemonId: clearPokemonId ? null : (pokemonId ?? this.pokemonId),
      label: label ?? this.label,
      confidence: confidence ?? this.confidence,
      rectNormalized: rectNormalized ?? this.rectNormalized,
      source: source ?? this.source,
      visualMedium: visualMedium ?? this.visualMedium,
      ocrText: clearOcrText ? null : (ocrText ?? this.ocrText),
      locked: locked ?? this.locked,
      primaryType:
          clearPrimaryType ? null : (primaryType ?? this.primaryType),
      lastSeenAt: lastSeenAt ?? this.lastSeenAt,
      stabilityProgress: stabilityProgress ?? this.stabilityProgress,
    );
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is TrackedBox &&
            trackingId == other.trackingId &&
            pokemonId == other.pokemonId &&
            label == other.label &&
            confidence == other.confidence &&
            listEquals(rectNormalized, other.rectNormalized) &&
            source == other.source &&
            visualMedium == other.visualMedium &&
            ocrText == other.ocrText &&
            locked == other.locked &&
            primaryType == other.primaryType &&
            stabilityProgress == other.stabilityProgress;
  }

  @override
  int get hashCode => Object.hash(
        trackingId,
        pokemonId,
        label,
        confidence,
        Object.hashAll(rectNormalized),
        source,
        visualMedium,
        ocrText,
        locked,
        primaryType,
        stabilityProgress,
      );
}

/// Output of letterboxing an arbitrary frame to `512x512` for Mirage inference.
class LetterboxFrameResult {
  const LetterboxFrameResult({
    required this.jpegBytes,
    required this.transform,
  });

  final Uint8List jpegBytes;
  final LetterboxTransform transform;
}

/// Encodes [imageBytes] into an aspect-preserved `targetSize x targetSize`
/// (`512x512`) black-padded RGB JPEG frame along with its [LetterboxTransform].
LetterboxFrameResult letterboxFrameToSquare(
  Uint8List imageBytes, {
  int targetSize = 512,
  int jpegQuality = 88,
}) {
  final decoded = img.decodeImage(imageBytes);
  if (decoded == null) {
    throw const FormatException('Unable to decode camera frame for letterboxing.');
  }
  final oriented = img.bakeOrientation(decoded);
  final transform = CoordinateMapper.computeLetterboxTransform(
    sourceWidth: oriented.width,
    sourceHeight: oriented.height,
    targetSize: targetSize,
  );

  final resizedW = math.max(1, transform.scaledWidth.round());
  final resizedH = math.max(1, transform.scaledHeight.round());
  final resized = img.copyResize(
    oriented.numChannels == 3 ? oriented : oriented.convert(numChannels: 3),
    width: resizedW,
    height: resizedH,
    interpolation: img.Interpolation.linear,
  );

  final canvas = img.Image(
    width: targetSize,
    height: targetSize,
    numChannels: 3,
  );
  img.compositeImage(
    canvas,
    resized,
    dstX: transform.padX.round(),
    dstY: transform.padY.round(),
    blend: img.BlendMode.direct,
  );

  final encoded = Uint8List.fromList(img.encodeJpg(canvas, quality: jpegQuality));
  return LetterboxFrameResult(jpegBytes: encoded, transform: transform);
}

/// Resizes [imageBytes] so its longest edge is at most [maxDimension] (`768px`)
/// and encodes it as RGB JPEG bytes for Gemini Vision upload.
Uint8List resizeJpegToMaxDimension(
  Uint8List imageBytes, {
  int maxDimension = 768,
  int jpegQuality = 85,
}) {
  final decoded = img.decodeImage(imageBytes);
  if (decoded == null) {
    return imageBytes;
  }

  final oriented = img.bakeOrientation(decoded);
  final maxEdge = math.max(oriented.width, oriented.height);
  if (maxEdge <= maxDimension &&
      img.JpegDecoder().isValidFile(imageBytes) &&
      oriented.numChannels == 3) {
    return imageBytes;
  }

  img.Image target =
      oriented.numChannels == 3 ? oriented : oriented.convert(numChannels: 3);
  if (maxEdge > maxDimension) {
    final scale = maxDimension / maxEdge;
    final newW = math.max(1, (target.width * scale).round());
    final newH = math.max(1, (target.height * scale).round());
    target = img.copyResize(
      target,
      width: newW,
      height: newH,
      interpolation: img.Interpolation.linear,
    );
  }

  return Uint8List.fromList(img.encodeJpg(target, quality: jpegQuality));
}

/// Top-level / static isolate-safe inference callback used inside Mirage's
/// background [Isolate].
typedef MirageIsolateInferFn = Future<String?> Function(
  String letterboxedImagePath,
  String modelDirPath,
);

/// Result of a single Mirage detection pass.
@immutable
class MirageDetectionResult {
  const MirageDetectionResult({
    required this.boxes,
    required this.isAvailable,
    this.rawJson,
    this.error,
  });

  final List<TrackedBox> boxes;
  final bool isAvailable;
  final String? rawJson;
  final String? error;
}

/// On-device Cactus Mirage (`cactus` 1.3.0) pre-detector running inside a
/// dedicated background Dart [Isolate] on `512x512` letterboxed frames.
///
/// Automatically extracts `assets/models/mirage/mirage.cact` and `config.json`
/// to `getApplicationDocumentsDirectory()/models/mirage/` on first launch, and
/// catches native FFI/ABI failures cleanly so `x86_64` emulators and headless
/// unit tests degrade gracefully to `isAvailable == false`.
class MirageVisionDetector {
  MirageVisionDetector({
    AssetBundle? assetBundle,
    Future<Directory> Function()? documentsDirectoryProvider,
    this.isolateInferenceOverride,
    this.extractAssetsOnInit = true,
  })  : _assetBundle = assetBundle ?? rootBundle,
        _documentsDirectoryProvider =
            documentsDirectoryProvider ?? getApplicationDocumentsDirectory;

  static const String modelSlug = 'mirage';
  static const String weightsAssetPath = 'assets/models/mirage/mirage.cact';
  static const String configAssetPath = 'assets/models/mirage/config.json';
  static const int inputCanvasSize = 512;

  static const String _miragePrompt =
      'Detect foreground objects and any visible text in this image. '
      'Return strict JSON: {"objects":[{"label":"...","confidence":0.8,'
      '"box_2d":[ymin,xmin,ymax,xmax],"ocr":"...","visual_medium":"..."}],'
      '"ocr":"..."}.';

  final AssetBundle _assetBundle;
  final Future<Directory> Function() _documentsDirectoryProvider;
  final MirageIsolateInferFn? isolateInferenceOverride;
  final bool extractAssetsOnInit;

  bool _initialized = false;
  bool _isAvailable = false;
  bool _disposed = false;
  String? _unavailableReason;
  Directory? _modelDirectory;

  Isolate? _workerIsolate;
  ReceivePort? _workerExitPort;
  ReceivePort? _workerResponsePort;
  SendPort? _workerSendPort;
  StreamSubscription<dynamic>? _workerSubscription;
  int _nextRequestId = 1;
  final Map<int, Completer<Map<String, dynamic>>> _pendingRequests = {};

  bool get isInitialized => _initialized;
  bool get isAvailable => _isAvailable;
  String? get unavailableReason => _unavailableReason;
  Directory? get modelDirectory => _modelDirectory;

  /// Extracts `mirage.cact` + `config.json` to
  /// `<ApplicationDocumentsDirectory>/models/mirage/` when absent or empty.
  Future<Directory> extractModelAssets() async {
    final docsDir = await _documentsDirectoryProvider();
    final targetDir = Directory(p.join(docsDir.path, 'models', modelSlug));
    if (!await targetDir.exists()) {
      await targetDir.create(recursive: true);
    }

    await _copyAssetIfNeeded(
      assetPath: configAssetPath,
      destFile: File(p.join(targetDir.path, 'config.json')),
    );
    await _copyAssetIfNeeded(
      assetPath: weightsAssetPath,
      destFile: File(p.join(targetDir.path, 'mirage.cact')),
    );

    _modelDirectory = targetDir;
    return targetDir;
  }

  Future<void> _copyAssetIfNeeded({
    required String assetPath,
    required File destFile,
  }) async {
    if (await destFile.exists()) {
      final length = await destFile.length();
      if (length > 0) {
        return;
      }
    }
    final ByteData data = await _assetBundle.load(assetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final tmpFile = File('${destFile.path}.tmp');
    await tmpFile.writeAsBytes(bytes, flush: true);
    await tmpFile.rename(destFile.path);
  }

  /// Initializes the background isolate and loads the Cactus Mirage context.
  ///
  /// Never throws on missing native libraries, unsupported host/x86_64 ABIs, or
  /// model initialization errors; instead records `isAvailable = false`.
  Future<bool> initialize() async {
    if (_disposed) return false;
    if (_initialized) return _isAvailable;

    try {
      if (isolateInferenceOverride == null &&
          !Platform.isAndroid &&
          !Platform.isIOS &&
          !Platform.isMacOS) {
        _initialized = true;
        _isAvailable = false;
        _unavailableReason =
            'Cactus native library unavailable on ${Platform.operatingSystem}.';
        return false;
      }

      Directory? modelDir;
      if (extractAssetsOnInit) {
        modelDir = await extractModelAssets();
      } else {
        try {
          final docsDir = await _documentsDirectoryProvider();
          modelDir = Directory(p.join(docsDir.path, 'models', modelSlug));
          if (!await modelDir.exists()) {
            await modelDir.create(recursive: true);
          }
          _modelDirectory = modelDir;
        } catch (_) {
          modelDir = Directory.systemTemp.createTempSync('mirage_noop_');
          _modelDirectory = modelDir;
        }
      }

      final readyCompleter = Completer<SendPort>();
      _workerResponsePort = ReceivePort();
      _workerExitPort = ReceivePort();

      _workerSubscription = _workerResponsePort!.listen((dynamic message) {
        if (message is SendPort) {
          if (!readyCompleter.isCompleted) {
            readyCompleter.complete(message);
          }
          return;
        }
        if (message is Map) {
          final map = Map<String, dynamic>.from(message);
          final id = map['id'] as int?;
          if (id != null) {
            final completer = _pendingRequests.remove(id);
            completer?.complete(map);
          }
        }
      });

      _workerExitPort!.listen((_) {
        for (final completer in _pendingRequests.values) {
          if (!completer.isCompleted) {
            completer.complete({
              'ok': false,
              'available': false,
              'error': 'Mirage worker isolate exited unexpectedly.',
            });
          }
        }
        _pendingRequests.clear();
        _isAvailable = false;
      });

      RootIsolateToken? rootToken;
      try {
        rootToken = RootIsolateToken.instance;
      } catch (_) {
        rootToken = null;
      }

      _workerIsolate = await Isolate.spawn(
        _mirageWorkerEntry,
        <String, dynamic>{
          'replyPort': _workerResponsePort!.sendPort,
          'modelDirPath': modelDir.path,
          'rootIsolateToken': rootToken,
          'customInferFn': isolateInferenceOverride,
          'prompt': _miragePrompt,
        },
        onExit: _workerExitPort!.sendPort,
        debugName: 'MirageVisionIsolate',
      );

      _workerSendPort = await readyCompleter.future.timeout(
        const Duration(seconds: 5),
      );

      final initResp = await _sendWorkerRequest(<String, dynamic>{
        'type': 'init',
      }, timeout: const Duration(seconds: 15));

      _initialized = true;
      _isAvailable = initResp['available'] == true;
      _unavailableReason = initResp['error'] as String?;

      if (!_isAvailable) {
        await _shutdownIsolate();
      }
      return _isAvailable;
    } catch (e) {
      _initialized = true;
      _isAvailable = false;
      _unavailableReason = 'Mirage initialization unavailable: $e';
      await _shutdownIsolate();
      return false;
    }
  }

  /// Runs Mirage inference on [frameBytes] inside the dedicated background
  /// [Isolate] after `512x512` letterboxing.
  Future<MirageDetectionResult> detect(
    Uint8List frameBytes, {
    Map<String, int>? kantoNameToId,
  }) async {
    if (_disposed) {
      return const MirageDetectionResult(
        boxes: [],
        isAvailable: false,
        error: 'MirageVisionDetector disposed',
      );
    }

    if (!_initialized) {
      await initialize();
    }

    if (!_isAvailable || _workerSendPort == null) {
      return MirageDetectionResult(
        boxes: const [],
        isAvailable: false,
        error: _unavailableReason,
      );
    }

    try {
      final response = await _sendWorkerRequest(<String, dynamic>{
        'type': 'detect',
        'bytes': TransferableTypedData.fromList([frameBytes]),
      }, timeout: const Duration(seconds: 10));

      if (response['available'] == false) {
        _isAvailable = false;
        _unavailableReason = response['error'] as String?;
        await _shutdownIsolate();
        return MirageDetectionResult(
          boxes: const [],
          isAvailable: false,
          error: _unavailableReason,
        );
      }

      if (response['ok'] != true) {
        return MirageDetectionResult(
          boxes: const [],
          isAvailable: _isAvailable,
          error: response['error'] as String?,
        );
      }

      final rawOutput = response['raw'] as String? ?? '';
      final transform = LetterboxTransform(
        sourceWidth: response['srcW'] as int? ?? inputCanvasSize,
        sourceHeight: response['srcH'] as int? ?? inputCanvasSize,
        targetSize: response['targetSize'] as int? ?? inputCanvasSize,
        scale: (response['scale'] as num?)?.toDouble() ?? 1.0,
        scaledWidth: (response['scaledW'] as num?)?.toDouble() ??
            inputCanvasSize.toDouble(),
        scaledHeight: (response['scaledH'] as num?)?.toDouble() ??
            inputCanvasSize.toDouble(),
        padX: (response['padX'] as num?)?.toDouble() ?? 0.0,
        padY: (response['padY'] as num?)?.toDouble() ?? 0.0,
      );

      final boxes = parseMirageJson(
        rawOutput,
        letterboxTransform: transform,
        kantoNameToId: kantoNameToId,
      );

      return MirageDetectionResult(
        boxes: boxes,
        isAvailable: true,
        rawJson: rawOutput,
      );
    } catch (e) {
      return MirageDetectionResult(
        boxes: const [],
        isAvailable: _isAvailable,
        error: 'Mirage frame inference error: $e',
      );
    }
  }

  Future<Map<String, dynamic>> _sendWorkerRequest(
    Map<String, dynamic> payload, {
    Duration timeout = const Duration(seconds: 10),
  }) async {
    final sendPort = _workerSendPort;
    if (sendPort == null) {
      return const {'ok': false, 'available': false, 'error': 'No worker port'};
    }
    final id = _nextRequestId++;
    final completer = Completer<Map<String, dynamic>>();
    _pendingRequests[id] = completer;
    sendPort.send({...payload, 'id': id});

    return completer.future.timeout(
      timeout,
      onTimeout: () {
        _pendingRequests.remove(id);
        return <String, dynamic>{
          'ok': false,
          'available': _isAvailable,
          'error': 'Mirage worker request timed out',
        };
      },
    );
  }

  Future<void> _shutdownIsolate() async {
    final sendPort = _workerSendPort;
    _workerSendPort = null;
    if (sendPort != null) {
      try {
        sendPort.send(const {'type': 'dispose'});
      } catch (_) {}
    }
    await _workerSubscription?.cancel();
    _workerSubscription = null;
    _workerResponsePort?.close();
    _workerResponsePort = null;
    _workerExitPort?.close();
    _workerExitPort = null;
    _workerIsolate?.kill(priority: Isolate.immediate);
    _workerIsolate = null;
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    for (final completer in _pendingRequests.values) {
      if (!completer.isCompleted) {
        completer.complete(const {'ok': false, 'available': false});
      }
    }
    _pendingRequests.clear();
    await _shutdownIsolate();
  }

  /// Parses structured Mirage JSON (`objects`, `box_2d`, `ocr`) into [TrackedBox]
  /// records, optionally un-letterboxing coordinates from the `512x512` canvas.
  static List<TrackedBox> parseMirageJson(
    String rawOutput, {
    LetterboxTransform? letterboxTransform,
    Map<String, int>? kantoNameToId,
    DateTime? timestamp,
  }) {
    final jsonText = _extractJsonPayload(rawOutput);
    if (jsonText == null || jsonText.isEmpty) {
      return const [];
    }

    dynamic decoded;
    try {
      decoded = jsonDecode(jsonText);
    } catch (_) {
      return const [];
    }

    String? globalOcr;
    final List<dynamic> rawObjects;
    final List<Map<String, dynamic>> ocrEntries = [];

    if (decoded is Map) {
      final map = Map<String, dynamic>.from(decoded);
      final rawGlobalOcr = map['ocr'] ?? map['ocr_text'] ?? map['text'];
      if (rawGlobalOcr is String && rawGlobalOcr.trim().isNotEmpty) {
        globalOcr = rawGlobalOcr.trim();
      } else if (rawGlobalOcr is List) {
        final texts = <String>[];
        for (final item in rawGlobalOcr) {
          if (item is String && item.trim().isNotEmpty) {
            texts.add(item.trim());
          } else if (item is Map) {
            final itemMap = Map<String, dynamic>.from(item);
            ocrEntries.add(itemMap);
            final t = (itemMap['text'] ?? itemMap['ocr'] ?? '').toString().trim();
            if (t.isNotEmpty) texts.add(t);
          }
        }
        if (texts.isNotEmpty) {
          globalOcr = texts.join(' ');
        }
      }

      final candidateList =
          map['objects'] ?? map['detections'] ?? map['boxes'];
      if (candidateList is List) {
        rawObjects = candidateList;
      } else if (map.containsKey('box_2d') || map.containsKey('bbox')) {
        rawObjects = [map];
      } else {
        rawObjects = const [];
      }
    } else if (decoded is List) {
      rawObjects = decoded;
    } else {
      return const [];
    }

    final now = timestamp ?? DateTime.now().toUtc();
    final boxes = <TrackedBox>[];

    for (var i = 0; i < rawObjects.length; i++) {
      final rawItem = rawObjects[i];
      if (rawItem is! Map) continue;
      final item = Map<String, dynamic>.from(rawItem);

      final parsedBox = _parseBox2d(
        item['box_2d'] ?? item['bbox'] ?? item['box'],
      );
      if (parsedBox == null) continue;

      final unletterboxed = letterboxTransform != null
          ? CoordinateMapper.unletterboxNormalizedBox(
              parsedBox,
              letterboxTransform,
            )
          : parsedBox;

      final rawLabel = (item['label'] ??
              item['name'] ??
              item['class'] ??
              item['category'] ??
              item['object'] ??
              'SCANNING...')
          .toString()
          .trim();

      final confidence = _parseConfidence(
        item['confidence'] ?? item['score'],
        fallback: 0.72,
      );

      String? itemOcr = _readOcrString(
        item['ocr'] ?? item['ocr_text'] ?? item['text'],
      );
      if ((itemOcr == null || itemOcr.isEmpty) && ocrEntries.isNotEmpty) {
        itemOcr = _matchOcrToBox(unletterboxed, ocrEntries, letterboxTransform);
      }
      if ((itemOcr == null || itemOcr.isEmpty) &&
          rawObjects.length == 1 &&
          globalOcr != null) {
        itemOcr = globalOcr;
      }

      int? pokemonId = _readOptionalInt(item['pokemon_id']);
      if (pokemonId != null && (pokemonId < 1 || pokemonId > 151)) {
        pokemonId = null;
      }
      if (pokemonId == null && kantoNameToId != null) {
        pokemonId = _matchNameFromText(rawLabel, kantoNameToId) ??
            (itemOcr != null
                ? _matchNameFromText(itemOcr, kantoNameToId)
                : null);
      }

      final visualMedium = (item['visual_medium'] ??
              item['medium'] ??
              _inferVisualMedium(rawLabel))
          .toString()
          .trim();

      boxes.add(
        TrackedBox(
          trackingId: 'mirage_${i}_${unletterboxed.first.round()}',
          pokemonId: pokemonId,
          label: rawLabel.isEmpty ? 'SCANNING...' : rawLabel,
          confidence: confidence,
          rectNormalized: unletterboxed,
          source: TrackedBoxSource.mirage,
          visualMedium: visualMedium.isEmpty ? 'unknown' : visualMedium,
          ocrText: (itemOcr != null && itemOcr.isNotEmpty) ? itemOcr : null,
          lastSeenAt: now,
        ),
      );
    }

    return boxes;
  }

  static String? _extractJsonPayload(String raw) {
    var text = raw.trim();
    if (text.isEmpty) return null;

    if (text.contains('```')) {
      final fenceStart = text.indexOf('```');
      final fenceEnd = text.lastIndexOf('```');
      if (fenceEnd > fenceStart) {
        var inner = text.substring(fenceStart + 3, fenceEnd).trim();
        if (inner.toLowerCase().startsWith('json')) {
          inner = inner.substring(4).trim();
        }
        text = inner;
      }
    }

    final objStart = text.indexOf('{');
    final arrStart = text.indexOf('[');
    int start = -1;
    String endChar = '}';
    if (objStart >= 0 && (arrStart < 0 || objStart < arrStart)) {
      start = objStart;
      endChar = '}';
    } else if (arrStart >= 0) {
      start = arrStart;
      endChar = ']';
    }
    if (start < 0) return null;

    final end = text.lastIndexOf(endChar);
    if (end <= start) return null;
    return text.substring(start, end + 1);
  }

  static List<double>? _parseBox2d(dynamic raw) {
    if (raw is! List || raw.length < 4) return null;
    final nums = <double>[];
    var hasSubUnitFraction = false;
    var maxVal = 0.0;

    for (var i = 0; i < 4; i++) {
      final value = raw[i];
      if (value is bool) return null;
      final parsed = value is num
          ? value.toDouble()
          : double.tryParse(value.toString());
      if (parsed == null || parsed.isNaN || parsed.isInfinite) {
        return null;
      }
      if (parsed > 0 && parsed < 1.0) {
        hasSubUnitFraction = true;
      }
      if (parsed > maxVal) maxVal = parsed;
      nums.add(parsed);
    }

    final scaled = (hasSubUnitFraction && maxVal <= 1.0)
        ? nums.map((v) => v * 1000.0).toList(growable: false)
        : nums;

    return CoordinateMapper.clampNormalizedBox(scaled);
  }

  static double _parseConfidence(dynamic raw, {double fallback = 0.72}) {
    if (raw == null || raw is bool) return fallback;
    final parsed =
        raw is num ? raw.toDouble() : double.tryParse(raw.toString());
    if (parsed == null || parsed.isNaN || parsed.isInfinite) return fallback;
    return parsed.clamp(0.0, 1.0);
  }

  static int? _readOptionalInt(dynamic raw) {
    if (raw == null || raw is bool) return null;
    if (raw is int) return raw;
    if (raw is num) return raw.round();
    return int.tryParse(raw.toString().trim());
  }

  static String? _readOcrString(dynamic raw) {
    if (raw == null) return null;
    if (raw is String) {
      final trimmed = raw.trim();
      return trimmed.isEmpty ? null : trimmed;
    }
    if (raw is List) {
      final parts = raw
          .map((e) => e is Map ? (e['text'] ?? e['ocr'] ?? '').toString() : e.toString())
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .toList(growable: false);
      return parts.isEmpty ? null : parts.join(' ');
    }
    return null;
  }

  static String? _matchOcrToBox(
    List<double> targetBox,
    List<Map<String, dynamic>> ocrEntries,
    LetterboxTransform? transform,
  ) {
    final matched = <String>[];
    for (final entry in ocrEntries) {
      final text = (entry['text'] ?? entry['ocr'] ?? '').toString().trim();
      if (text.isEmpty) continue;
      final rawBox = _parseBox2d(entry['box_2d'] ?? entry['bbox']);
      if (rawBox == null) {
        matched.add(text);
        continue;
      }
      final box = transform != null
          ? CoordinateMapper.unletterboxNormalizedBox(rawBox, transform)
          : rawBox;
      final cy = (box[0] + box[2]) / 2.0;
      final cx = (box[1] + box[3]) / 2.0;
      final inside = cy >= targetBox[0] &&
          cy <= targetBox[2] &&
          cx >= targetBox[1] &&
          cx <= targetBox[3];
      if (inside) {
        matched.add(text);
      }
    }
    return matched.isEmpty ? null : matched.join(' ');
  }

  static int? _matchNameFromText(String text, Map<String, int> nameToId) {
    final normalized = text.toLowerCase().trim();
    if (normalized.isEmpty) return null;
    final exact = nameToId[normalized];
    if (exact != null) return exact;
    for (final entry in nameToId.entries) {
      if (entry.key.length >= 3 && normalized.contains(entry.key)) {
        return entry.value;
      }
    }
    return null;
  }

  static String _inferVisualMedium(String label) {
    final lower = label.toLowerCase();
    if (lower.contains('card')) return 'card';
    if (lower.contains('plush')) return 'plush';
    if (lower.contains('figure') || lower.contains('toy')) return 'figure';
    if (lower.contains('screen') || lower.contains('monitor')) return 'screen';
    return 'unknown';
  }
}

@pragma('vm:entry-point')
Future<void> _mirageWorkerEntry(Map<String, dynamic> bootstrap) async {
  final replyPort = bootstrap['replyPort'] as SendPort;
  final modelDirPath = bootstrap['modelDirPath'] as String;
  final rootToken = bootstrap['rootIsolateToken'] as RootIsolateToken?;
  final customInferFn = bootstrap['customInferFn'] as MirageIsolateInferFn?;
  final prompt = bootstrap['prompt'] as String;

  if (rootToken != null) {
    try {
      BackgroundIsolateBinaryMessenger.ensureInitialized(rootToken);
    } catch (_) {}
  }

  final inbox = ReceivePort();
  replyPort.send(inbox.sendPort);

  CactusLM? cactusLm;
  var available = false;
  final tempImagePath = p.join(modelDirPath, 'mirage_frame_512.jpg');

  await for (final dynamic rawMsg in inbox) {
    if (rawMsg is! Map) continue;
    final msg = Map<String, dynamic>.from(rawMsg);
    final id = msg['id'] as int?;
    final type = msg['type'] as String?;

    if (type == 'dispose') {
      try {
        cactusLm?.unload();
      } catch (_) {}
      cactusLm = null;
      inbox.close();
      break;
    }

    if (type == 'init') {
      if (customInferFn != null) {
        available = true;
        replyPort.send(<String, dynamic>{
          'id': id,
          'ok': true,
          'available': true,
        });
        continue;
      }

      try {
        CactusConfig.isTelemetryEnabled = false;
        final lm = CactusLM(enableToolFiltering: false);
        await lm.initializeModel(
          params: CactusInitParams(
            model: MirageVisionDetector.modelSlug,
            contextSize: 1536,
          ),
        );
        cactusLm = lm;
        available = lm.isLoaded();
        replyPort.send(<String, dynamic>{
          'id': id,
          'ok': available,
          'available': available,
          if (!available) 'error': 'Cactus Mirage model handle failed to load.',
        });
      } catch (e) {
        available = false;
        try {
          cactusLm?.unload();
        } catch (_) {}
        cactusLm = null;
        replyPort.send(<String, dynamic>{
          'id': id,
          'ok': false,
          'available': false,
          'error': e.toString(),
        });
      }
      continue;
    }

    if (type == 'detect') {
      if (!available) {
        replyPort.send(<String, dynamic>{
          'id': id,
          'ok': false,
          'available': false,
          'error': 'Mirage context is unavailable.',
        });
        continue;
      }

      try {
        final transferable = msg['bytes'] as TransferableTypedData;
        final rawBytes = transferable.materialize().asUint8List();
        final letterboxed = letterboxFrameToSquare(
          rawBytes,
          targetSize: MirageVisionDetector.inputCanvasSize,
        );

        await File(tempImagePath).writeAsBytes(
          letterboxed.jpegBytes,
          flush: false,
        );

        String? rawOutput;
        if (customInferFn != null) {
          rawOutput = await customInferFn(tempImagePath, modelDirPath);
        } else {
          final lm = cactusLm!;
          lm.reset();
          final result = await lm.generateCompletion(
            messages: [
              ChatMessage(
                role: 'user',
                content: prompt,
                images: [tempImagePath],
              ),
            ],
            params: CactusCompletionParams(
              model: MirageVisionDetector.modelSlug,
              maxTokens: 256,
              temperature: 0.1,
              completionMode: CompletionMode.local,
            ),
          );
          rawOutput = result.success ? result.response : null;
        }

        replyPort.send(<String, dynamic>{
          'id': id,
          'ok': true,
          'available': true,
          'raw': rawOutput ?? '',
          'srcW': letterboxed.transform.sourceWidth,
          'srcH': letterboxed.transform.sourceHeight,
          'targetSize': letterboxed.transform.targetSize,
          'scale': letterboxed.transform.scale,
          'scaledW': letterboxed.transform.scaledWidth,
          'scaledH': letterboxed.transform.scaledHeight,
          'padX': letterboxed.transform.padX,
          'padY': letterboxed.transform.padY,
        });
      } catch (e) {
        final isAbiOrFfiError = e is UnsupportedError || e is ArgumentError;
        if (isAbiOrFfiError) {
          available = false;
        }
        replyPort.send(<String, dynamic>{
          'id': id,
          'ok': false,
          'available': available,
          'error': e.toString(),
        });
      }
    }
  }
}

/// Response payload returned by `POST /api/v1/vision/identify`.
@immutable
class CloudVisionResponse {
  const CloudVisionResponse({
    required this.detections,
    this.model,
    this.filteredCount = 0,
    this.error,
  });

  final List<VisionDetection> detections;
  final String? model;
  final int filteredCount;
  final String? error;

  bool get hasError => error != null;
}

/// Gemini Vision backend client posting `768px` JPEGs + optional `mirage_hints`
/// to `PokedexSettings.visionIdentifyUri` (`/api/v1/vision/identify`).
class CloudVisionDetector {
  CloudVisionDetector({
    http.Client? httpClient,
    String Function()? backendUrlReader,
    this.timeout = const Duration(seconds: 10),
    this.minConfidence = 0.55,
    this.maxDimension = 768,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _backendUrlReader = backendUrlReader ?? (() => kDefaultBackendUrl);

  final http.Client _httpClient;
  final bool _ownsClient;
  final String Function() _backendUrlReader;
  final Duration timeout;
  final double minConfidence;
  final int maxDimension;

  bool _disposed = false;

  Uri resolveIdentifyUri([String? overrideBackendUrl]) {
    final rawUrl = overrideBackendUrl ?? _backendUrlReader();
    return PokedexSettings(backendUrl: rawUrl).visionIdentifyUri;
  }

  /// Sends a `768px` JPEG frame + optional [mirageHints] to `/api/v1/vision/identify`.
  Future<CloudVisionResponse> identify(
    Uint8List frameBytes, {
    List<TrackedBox> mirageHints = const [],
    List<VisionDetection> visionHints = const [],
    String? overrideBackendUrl,
  }) async {
    if (_disposed || frameBytes.isEmpty) {
      return const CloudVisionResponse(detections: []);
    }

    try {
      final jpeg768 = resizeJpegToMaxDimension(
        frameBytes,
        maxDimension: maxDimension,
      );
      final uri = resolveIdentifyUri(overrideBackendUrl);

      final hintsPayload = _buildMirageHintsPayload(mirageHints, visionHints);
      final bodyMap = <String, dynamic>{
        'image_base64': base64Encode(jpeg768),
        if (hintsPayload.isNotEmpty) 'mirage_hints': hintsPayload,
      };

      final response = await _httpClient
          .post(
            uri,
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode(bodyMap),
          )
          .timeout(timeout);

      if (response.statusCode < 200 || response.statusCode >= 300) {
        final detail = _extractErrorDetail(response.body);
        return CloudVisionResponse(
          detections: const [],
          error: detail == null
              ? 'Vision HTTP ${response.statusCode}'
              : 'Vision HTTP ${response.statusCode}: $detail',
        );
      }

      return parseIdentifyResponse(response.body);
    } on TimeoutException {
      return const CloudVisionResponse(
        detections: [],
        error: 'Vision request timed out',
      );
    } on SocketException catch (e) {
      return CloudVisionResponse(
        detections: const [],
        error: 'Vision relay unreachable: ${e.message}',
      );
    } catch (e) {
      return CloudVisionResponse(
        detections: const [],
        error: 'Vision request failed: $e',
      );
    }
  }

  static String? _extractErrorDetail(String rawBody) {
    final trimmed = rawBody.trim();
    if (trimmed.isEmpty) return null;
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map && decoded['detail'] != null) {
        final detailText = decoded['detail'].toString().trim();
        if (detailText.isNotEmpty) {
          return detailText.length > 140
              ? '${detailText.substring(0, 140)}...'
              : detailText;
        }
      }
    } catch (_) {
      // Ignore non-JSON error payloads
    }
    return trimmed.length > 140 ? '${trimmed.substring(0, 140)}...' : trimmed;
  }

  /// Parses `/api/v1/vision/identify` JSON (`detections`, `model`, `filtered_count`).
  CloudVisionResponse parseIdentifyResponse(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        return const CloudVisionResponse(
          detections: [],
          error: 'Unexpected vision response shape',
        );
      }
      final map = Map<String, dynamic>.from(decoded);
      final rawDetections = map['detections'];
      final detections = <VisionDetection>[];
      var clientFiltered = 0;
      final now = DateTime.now().toUtc();

      if (rawDetections is List) {
        for (final item in rawDetections) {
          if (item is! Map) {
            clientFiltered++;
            continue;
          }
          final det = Map<String, dynamic>.from(item);
          final pokemonId = MirageVisionDetector._readOptionalInt(
            det['pokemon_id'],
          );
          if (pokemonId == null || pokemonId < 1 || pokemonId > 151) {
            clientFiltered++;
            continue;
          }

          final confidence = MirageVisionDetector._parseConfidence(
            det['confidence'],
            fallback: -1.0,
          );
          if (confidence < minConfidence) {
            clientFiltered++;
            continue;
          }

          final parsedBox = MirageVisionDetector._parseBox2d(det['box_2d']);
          if (parsedBox == null) {
            clientFiltered++;
            continue;
          }

          final name = (det['name'] ?? '').toString().trim();
          final visualMedium =
              (det['visual_medium'] ?? 'other').toString().trim();

          detections.add(
            VisionDetection(
              pokemonId: pokemonId,
              name: name.isEmpty
                  ? 'Pokemon #${pokemonId.toString().padLeft(3, '0')}'
                  : name,
              confidence: confidence.clamp(0.0, 1.0),
              source: VisionSource.geminiVision,
              box2d: parsedBox
                  .map((v) => v.round().clamp(0, 1000))
                  .toList(growable: false),
              visualMedium: visualMedium.isEmpty ? 'other' : visualMedium,
              timestamp: now,
            ),
          );
        }
      }

      detections.sort((a, b) => b.confidence.compareTo(a.confidence));
      final serverFiltered =
          MirageVisionDetector._readOptionalInt(map['filtered_count']) ?? 0;

      return CloudVisionResponse(
        detections: List.unmodifiable(detections),
        model: map['model']?.toString(),
        filteredCount: serverFiltered + clientFiltered,
      );
    } catch (e) {
      return CloudVisionResponse(
        detections: const [],
        error: 'Invalid vision JSON: $e',
      );
    }
  }

  List<Map<String, dynamic>> _buildMirageHintsPayload(
    List<TrackedBox> mirageHints,
    List<VisionDetection> visionHints,
  ) {
    final payload = <Map<String, dynamic>>[];
    for (final box in mirageHints) {
      payload.add({
        if (box.pokemonId != null) 'pokemon_id': box.pokemonId,
        'label': box.label,
        'confidence': double.parse(box.confidence.toStringAsFixed(3)),
        'box_2d': box.box2dInt,
        if (box.ocrText != null && box.ocrText!.isNotEmpty)
          'ocr': box.ocrText,
        if (box.visualMedium != 'unknown') 'visual_medium': box.visualMedium,
      });
    }
    for (final hint in visionHints) {
      payload.add({
        if (hint.isValidGen1) 'pokemon_id': hint.pokemonId,
        'label': hint.name,
        'confidence': double.parse(hint.confidence.toStringAsFixed(3)),
        if (hint.box2d != null) 'box_2d': hint.box2d,
        if (hint.visualMedium != 'unknown') 'visual_medium': hint.visualMedium,
      });
    }
    return payload;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    if (_ownsClient) {
      _httpClient.close();
    }
  }
}

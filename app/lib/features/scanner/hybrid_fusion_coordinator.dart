import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/audio/pokedex_sfx_service.dart';
import '../../core/providers/app_providers.dart';
import '../../data/models/pokemon_model.dart';
import '../../data/repositories/pokedex_repository.dart';
import 'vision_detector.dart';

/// Riverpod notifier exposing the live list of tracked scanner bounding boxes.
class TrackedBoxesNotifier extends Notifier<List<TrackedBox>> {
  @override
  List<TrackedBox> build() => const [];

  void setBoxes(List<TrackedBox> boxes) {
    state = List.unmodifiable(boxes);
  }

  void clear() {
    state = const [];
  }
}

final trackedBoxesProvider =
    NotifierProvider<TrackedBoxesNotifier, List<TrackedBox>>(
  TrackedBoxesNotifier.new,
);

/// Counter incremented whenever the hardware `A`/Scan button or HUD scan trigger
/// requests an immediate capture/lock cycle.
class ScanTriggerNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void trigger() {
    state = state + 1;
  }
}

final scanTriggerProvider = NotifierProvider<ScanTriggerNotifier, int>(
  ScanTriggerNotifier.new,
);

/// Counter incremented whenever a Pokémon locks so the CRT viewport triggers a
/// brief optical shutter flash.
class ScannerFlashNotifier extends Notifier<int> {
  @override
  int build() => 0;

  void trigger() {
    state = state + 1;
  }
}

final scannerFlashProvider = NotifierProvider<ScannerFlashNotifier, int>(
  ScannerFlashNotifier.new,
);

/// Computes Intersection-over-Union (`0.0..1.0`) for two normalized
/// `[ymin, xmin, ymax, xmax]` boxes.
double computeIoU(List<num> boxA, List<num> boxB) {
  if (boxA.length < 4 || boxB.length < 4) return 0.0;

  final aTop = boxA[0].toDouble();
  final aLeft = boxA[1].toDouble();
  final aBottom = boxA[2].toDouble();
  final aRight = boxA[3].toDouble();

  final bTop = boxB[0].toDouble();
  final bLeft = boxB[1].toDouble();
  final bBottom = boxB[2].toDouble();
  final bRight = boxB[3].toDouble();

  final interTop = math.max(aTop, bTop);
  final interLeft = math.max(aLeft, bLeft);
  final interBottom = math.min(aBottom, bBottom);
  final interRight = math.min(aRight, bRight);

  final interW = math.max(0.0, interRight - interLeft);
  final interH = math.max(0.0, interBottom - interTop);
  final interArea = interW * interH;
  if (interArea <= 0.0) return 0.0;

  final areaA = math.max(0.0, aBottom - aTop) * math.max(0.0, aRight - aLeft);
  final areaB = math.max(0.0, bBottom - bTop) * math.max(0.0, bRight - bLeft);
  final unionArea = areaA + areaB - interArea;
  if (unionArea <= 0.0) return 0.0;

  return (interArea / unionArea).clamp(0.0, 1.0);
}

/// Exponentially interpolates normalized `[ymin, xmin, ymax, xmax]` bounds from
/// [current] toward [target] using smoothing factor [alpha] (`0.0..1.0`).
List<double> lerpNormalizedBox(
  List<num> current,
  List<num> target,
  double alpha,
) {
  if (current.length < 4 && target.length < 4) {
    return const [0.0, 0.0, 0.0, 0.0];
  }
  if (current.length < 4) {
    return target.take(4).map((v) => v.toDouble().clamp(0.0, 1000.0)).toList();
  }
  if (target.length < 4) {
    return current.take(4).map((v) => v.toDouble().clamp(0.0, 1000.0)).toList();
  }

  final t = alpha.clamp(0.0, 1.0);
  return List<double>.generate(4, (i) {
    final c = current[i].toDouble();
    final g = target[i].toDouble();
    return (c + (g - c) * t).clamp(0.0, 1000.0);
  }, growable: false);
}

class _TrackedCandidate {
  _TrackedCandidate({
    required this.box,
    required this.lastSeenAt,
    this.steadyAnchorAt,
    this.steadyAnchorRect,
    this.lastConfirmedPokemonId,
    this.autoLockedTriggered = false,
  });

  TrackedBox box;
  DateTime lastSeenAt;
  DateTime? steadyAnchorAt;
  List<double>? steadyAnchorRect;
  int? lastConfirmedPokemonId;
  bool autoLockedTriggered;
}

/// Coordinates fast on-device Cactus Mirage tracking (~300ms) with Gemini Vision
/// cloud identification (~1000ms or on new Mirage candidate/OCR hit).
///
/// Implements [VisionPipelineService] from `app_providers.dart`.
class HybridFusionCoordinator implements VisionPipelineService {
  HybridFusionCoordinator({
    required this.mirageDetector,
    required this.cloudDetector,
    required this.repository,
    required this.sfxService,
    DexterLiveService Function()? dexterLiveServiceReader,
    Ref? ref,
    this.mirageInterval = const Duration(milliseconds: 300),
    this.cloudInterval = const Duration(milliseconds: 1000),
    this.autoLockDuration = const Duration(milliseconds: 1000),
    this.staleTrackTimeout = const Duration(milliseconds: 1500),
    this.lockCooldown = const Duration(seconds: 4),
    this.iouMatchThreshold = 0.25,
    this.steadyIoUThreshold = 0.55,
    this.mirageLerpAlpha = 0.45,
    this.cloudLerpAlpha = 0.65,
    DateTime Function()? clock,
    this.onBoxesChanged,
    this.onFlashTriggered,
    this.onPokemonLocked,
  })  : _ref = ref,
        _dexterLiveServiceReader = dexterLiveServiceReader ??
            (ref != null
                ? () => ref.read(dexterLiveServiceProvider)
                : null),
        _clock = clock ?? _defaultClock;

  static DateTime _defaultClock() => DateTime.now().toUtc();

  final MirageVisionDetector mirageDetector;
  final CloudVisionDetector cloudDetector;
  final PokedexRepository repository;
  final PokedexSfxService sfxService;
  final Ref? _ref;
  final DexterLiveService Function()? _dexterLiveServiceReader;

  final Duration mirageInterval;
  final Duration cloudInterval;
  final Duration autoLockDuration;
  final Duration staleTrackTimeout;
  final Duration lockCooldown;
  final double iouMatchThreshold;
  final double steadyIoUThreshold;
  final double mirageLerpAlpha;
  final double cloudLerpAlpha;
  final DateTime Function() _clock;
  final void Function(List<TrackedBox>)? onBoxesChanged;
  final VoidCallback? onFlashTriggered;
  final ValueChanged<VisionDetection>? onPokemonLocked;

  final List<_TrackedCandidate> _tracks = [];
  final Map<int, PokemonModel> _catalogById = {};
  final Map<String, int> _kantoNameToId = {};
  final Map<int, DateTime> _lastAutoLockBySpecies = {};

  bool _initialized = false;
  bool _disposed = false;
  bool _mirageInFlight = false;
  bool _cloudInFlight = false;
  int _nextTrackSeq = 1;
  DateTime _lastMirageAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);
  DateTime _lastCloudAt = DateTime.fromMillisecondsSinceEpoch(0, isUtc: true);

  List<TrackedBox> get currentBoxes =>
      List.unmodifiable(_tracks.map((t) => t.box));

  bool get isInitialized => _initialized;
  bool get isMirageAvailable => mirageDetector.isAvailable;

  @override
  Future<void> initialize() async {
    if (_disposed || _initialized) return;

    try {
      final catalog = await repository.loadCatalog();
      for (final pokemon in catalog) {
        _catalogById[pokemon.id] = pokemon;
        _kantoNameToId[pokemon.name.toLowerCase()] = pokemon.id;
      }
    } catch (e) {
      debugPrint('HybridFusionCoordinator catalog load warning: $e');
    }

    final available = await mirageDetector.initialize();
    _initialized = true;
    _setModelLoaded(available);
  }

  /// Runs a synchronous single-frame identification pass matching the
  /// [VisionPipelineService.identifyFrame] contract.
  @override
  Future<List<VisionDetection>> identifyFrame(
    Uint8List jpegBytes, {
    List<VisionDetection> mirageHints = const [],
  }) async {
    if (_disposed || jpegBytes.isEmpty) return const [];
    if (!_initialized) {
      await initialize();
    }

    _setScanning(true, statusMessage: 'SCANNING...');

    final now = _clock();
    List<TrackedBox> candidateHints = const [];

    if (mirageHints.isEmpty && mirageDetector.isAvailable) {
      final mirageResult = await mirageDetector.detect(
        jpegBytes,
        kantoNameToId: _kantoNameToId,
      );
      if (mirageResult.boxes.isNotEmpty) {
        _mergeMirageBoxes(mirageResult.boxes, now);
        candidateHints = mirageResult.boxes;
      }
    } else if (mirageHints.isNotEmpty) {
      candidateHints = mirageHints
          .asMap()
          .entries
          .map(
            (entry) => TrackedBox(
              trackingId: 'hint_${entry.key}',
              pokemonId: entry.value.isValidGen1 ? entry.value.pokemonId : null,
              label: entry.value.name,
              confidence: entry.value.confidence,
              rectNormalized: (entry.value.box2d ?? const [200, 200, 800, 800])
                  .map((v) => v.toDouble())
                  .toList(growable: false),
              source: TrackedBoxSource.mirage,
              visualMedium: entry.value.visualMedium,
              lastSeenAt: now,
            ),
          )
          .toList(growable: false);
    }

    final cloudResp = await cloudDetector.identify(
      jpegBytes,
      mirageHints: candidateHints,
      visionHints: mirageHints,
    );

    if (cloudResp.hasError && cloudResp.detections.isEmpty) {
      _setError(cloudResp.error!);
      _publishBoxes();
      return const [];
    }

    _mergeGeminiDetections(cloudResp.detections, now);
    _pruneStaleTracks(now);
    _publishBoxes();

    if (cloudResp.detections.isNotEmpty) {
      _setScanning(false, statusMessage: 'DETECTED');
    } else if (_tracks.isEmpty) {
      _setScanning(false, statusMessage: 'STANDBY');
    }

    return cloudResp.detections;
  }

  /// Processes a live camera frame on the hybrid 300ms Mirage + 1000ms Gemini
  /// cadence, smoothing multi-Pokémon tracks and checking ~1.0s steady auto-lock.
  Future<List<TrackedBox>> processLiveFrame(
    Uint8List jpegBytes, {
    bool forceCloud = false,
    bool lockImmediatelyIfIdentified = false,
    ValueChanged<VisionDetection>? onPokemonLocked,
  }) async {
    if (_disposed || jpegBytes.isEmpty) return currentBoxes;
    if (!_initialized) {
      await initialize();
    }

    final now = _clock();
    var hasNewCandidateOrOcr = false;

    // 1. Fast on-device Mirage pre-scan (~300ms cadence)
    final shouldRunMirage = mirageDetector.isAvailable &&
        !_mirageInFlight &&
        (forceCloud || now.difference(_lastMirageAt) >= mirageInterval);

    if (shouldRunMirage) {
      _mirageInFlight = true;
      _lastMirageAt = now;
      try {
        final mirageResult = await mirageDetector.detect(
          jpegBytes,
          kantoNameToId: _kantoNameToId,
        );
        if (!mirageResult.isAvailable) {
          _setModelLoaded(false);
        }
        if (mirageResult.boxes.isNotEmpty) {
          hasNewCandidateOrOcr = _mergeMirageBoxes(
            mirageResult.boxes,
            _clock(),
          );
        }
      } finally {
        _mirageInFlight = false;
      }
    }

    // 2. Cloud Gemini Vision species confirmation (~1000ms cadence or new Mirage candidate/OCR hit)
    final cloudDue = now.difference(_lastCloudAt) >= cloudInterval;
    final shouldRunCloud = !_cloudInFlight &&
        (forceCloud || hasNewCandidateOrOcr || cloudDue);

    if (shouldRunCloud) {
      _cloudInFlight = true;
      _lastCloudAt = now;
      _setScanning(true, statusMessage: 'SCANNING...');

      try {
        final hints = _tracks
            .where((t) => !t.box.locked)
            .map((t) => t.box)
            .toList(growable: false);
        final cloudResp = await cloudDetector.identify(
          jpegBytes,
          mirageHints: hints,
        );
        final afterCloud = _clock();
        if (cloudResp.hasError && cloudResp.detections.isEmpty) {
          if (_tracks.isEmpty) {
            _setError(cloudResp.error!);
          }
        } else {
          _mergeGeminiDetections(
            cloudResp.detections,
            afterCloud,
            clearUnmatchedGeminiOnly: !mirageDetector.isAvailable,
          );
          if (cloudResp.detections.isEmpty && _tracks.isEmpty) {
            _setScanning(false, statusMessage: 'STANDBY');
          }
        }
      } finally {
        _cloudInFlight = false;
      }
    }

    final postTime = _clock();
    _pruneStaleTracks(postTime);
    await _evaluateStabilityAndAutoLock(
      postTime,
      forceImmediate: lockImmediatelyIfIdentified,
      onPokemonLocked: onPokemonLocked,
    );

    _publishBoxes();
    return currentBoxes;
  }

  /// Immediately locks a specific tracked box by [trackingId] (tap-to-lock).
  ///
  /// If the box is already identified (`pokemonId` 1..151), locks immediately.
  /// If it is still `SCANNING...` and [currentFrameBytes] is provided, queries
  /// [CloudVisionDetector] first and locks the matching detection.
  Future<VisionDetection?> lockTrackedBox(
    String trackingId, {
    Uint8List? currentFrameBytes,
    ValueChanged<VisionDetection>? onPokemonLocked,
  }) async {
    if (_disposed) return null;
    final idx = _tracks.indexWhere((t) => t.box.trackingId == trackingId);
    if (idx < 0) return null;

    var track = _tracks[idx];
    if (!track.box.isIdentified && currentFrameBytes != null) {
      await processLiveFrame(
        currentFrameBytes,
        forceCloud: true,
        onPokemonLocked: onPokemonLocked,
      );
      final refreshedIdx = _tracks.indexWhere(
        (t) => t.box.trackingId == trackingId || t.box.isIdentified,
      );
      if (refreshedIdx < 0) return null;
      track = _tracks[refreshedIdx];
    }

    if (!track.box.isIdentified) {
      return null;
    }

    return _commitLockForTrack(
      track,
      _clock(),
      explicitUserTap: true,
      onPokemonLocked: onPokemonLocked,
    );
  }

  /// Locks the highest-confidence identified track currently on screen (used
  /// by hardware `A`/Scan button when no new frame needs fetching, or after
  /// [processLiveFrame] completes).
  Future<VisionDetection?> lockTopIdentifiedBox({
    ValueChanged<VisionDetection>? onPokemonLocked,
  }) async {
    if (_disposed) return null;
    final identified = _tracks.where((t) => t.box.isIdentified).toList();
    if (identified.isEmpty) return null;
    identified.sort((a, b) => b.box.confidence.compareTo(a.box.confidence));
    return _commitLockForTrack(
      identified.first,
      _clock(),
      explicitUserTap: true,
      onPokemonLocked: onPokemonLocked,
    );
  }

  /// Injects or updates synthetic tracks (primarily for deterministic UI/test
  /// workflows) and emits them through [trackedBoxesProvider].
  void setDebugTracks(List<TrackedBox> boxes) {
    final now = _clock();
    _tracks
      ..clear()
      ..addAll(
        boxes.map(
          (b) => _TrackedCandidate(
            box: b,
            lastSeenAt: b.lastSeenAt ?? now,
            steadyAnchorAt: b.isIdentified ? now : null,
            steadyAnchorRect: b.isIdentified ? List.of(b.rectNormalized) : null,
            lastConfirmedPokemonId: b.pokemonId,
            autoLockedTriggered: b.locked,
          ),
        ),
      );
    _publishBoxes();
  }

  /// Unlocks all currently locked tracks so the scanner resumes fresh tracking.
  void unlockAll() {
    for (final track in _tracks) {
      track.box = track.box.copyWith(locked: false, stabilityProgress: 0.0);
      track.autoLockedTriggered = false;
      track.steadyAnchorAt = null;
      track.steadyAnchorRect = null;
    }
    _clearDetectionStatus();
    _publishBoxes();
  }

  /// Merges fast Mirage boxes into existing tracks via greedy 1-to-1 IoU matching.
  /// Returns `true` when a brand-new candidate box or new OCR string appears.
  bool _mergeMirageBoxes(List<TrackedBox> mirageBoxes, DateTime now) {
    var triggerEarlyCloud = false;
    final pairs = <({int trackIdx, int boxIdx, double iou})>[];

    for (var ti = 0; ti < _tracks.length; ti++) {
      for (var bi = 0; bi < mirageBoxes.length; bi++) {
        final iou = computeIoU(
          _tracks[ti].box.rectNormalized,
          mirageBoxes[bi].rectNormalized,
        );
        if (iou >= iouMatchThreshold) {
          pairs.add((trackIdx: ti, boxIdx: bi, iou: iou));
        }
      }
    }
    pairs.sort((a, b) => b.iou.compareTo(a.iou));

    final matchedTracks = <int>{};
    final matchedBoxes = <int>{};

    for (final pair in pairs) {
      if (matchedTracks.contains(pair.trackIdx) ||
          matchedBoxes.contains(pair.boxIdx)) {
        continue;
      }
      matchedTracks.add(pair.trackIdx);
      matchedBoxes.add(pair.boxIdx);

      final track = _tracks[pair.trackIdx];
      final incoming = mirageBoxes[pair.boxIdx];
      final smoothedRect = lerpNormalizedBox(
        track.box.rectNormalized,
        incoming.rectNormalized,
        mirageLerpAlpha,
      );

      final hadOcr = track.box.ocrText != null && track.box.ocrText!.isNotEmpty;
      final incomingHasOcr =
          incoming.ocrText != null && incoming.ocrText!.isNotEmpty;
      if (!hadOcr && incomingHasOcr) {
        triggerEarlyCloud = true;
      }

      // Preserve confirmed Gemini species while tracking Mirage's smooth box.
      final keepGeminiIdentity = track.box.isIdentified;
      final nextPokemonId =
          keepGeminiIdentity ? track.box.pokemonId : incoming.pokemonId;
      final catalogMatch =
          nextPokemonId != null ? _catalogById[nextPokemonId] : null;
      final nextLabel = keepGeminiIdentity
          ? track.box.label
          : (catalogMatch?.name ??
              (incoming.pokemonId != null ? incoming.label : 'SCANNING...'));

      track.box = track.box.copyWith(
        pokemonId: nextPokemonId,
        label: nextLabel,
        confidence: keepGeminiIdentity
            ? track.box.confidence
            : incoming.confidence,
        rectNormalized: smoothedRect,
        source: keepGeminiIdentity
            ? track.box.source
            : TrackedBoxSource.mirage,
        visualMedium: track.box.visualMedium != 'unknown'
            ? track.box.visualMedium
            : incoming.visualMedium,
        ocrText: incomingHasOcr ? incoming.ocrText : track.box.ocrText,
        primaryType:
            track.box.primaryType ?? catalogMatch?.types.firstOrNull,
        lastSeenAt: now,
      );
      track.lastSeenAt = now;
    }

    for (var bi = 0; bi < mirageBoxes.length; bi++) {
      if (matchedBoxes.contains(bi)) continue;
      final incoming = mirageBoxes[bi];
      final catalogMatch =
          incoming.pokemonId != null ? _catalogById[incoming.pokemonId!] : null;

      _tracks.add(
        _TrackedCandidate(
          box: TrackedBox(
            trackingId: 'trk_${_nextTrackSeq++}',
            pokemonId: incoming.pokemonId,
            label: catalogMatch?.name ??
                (incoming.isIdentified ? incoming.label : 'SCANNING...'),
            confidence: incoming.confidence,
            rectNormalized: List.unmodifiable(incoming.rectNormalized),
            source: TrackedBoxSource.mirage,
            visualMedium: incoming.visualMedium,
            ocrText: incoming.ocrText,
            primaryType: catalogMatch?.types.firstOrNull,
            lastSeenAt: now,
          ),
          lastSeenAt: now,
        ),
      );
      triggerEarlyCloud = true;
    }

    return triggerEarlyCloud;
  }

  /// Merges Gemini Vision detections into existing tracks using IoU matching
  /// and exponential smoothing.
  void _mergeGeminiDetections(
    List<VisionDetection> detections,
    DateTime now, {
    bool clearUnmatchedGeminiOnly = false,
  }) {
    final pairs = <({int trackIdx, int detIdx, double iou})>[];

    for (var ti = 0; ti < _tracks.length; ti++) {
      for (var di = 0; di < detections.length; di++) {
        final detBox = _detectionRect(detections[di]);
        final iou = computeIoU(_tracks[ti].box.rectNormalized, detBox);
        if (iou >= iouMatchThreshold) {
          pairs.add((trackIdx: ti, detIdx: di, iou: iou));
        }
      }
    }
    pairs.sort((a, b) => b.iou.compareTo(a.iou));

    final matchedTracks = <int>{};
    final matchedDets = <int>{};
    final activeTrackRefs = Set<_TrackedCandidate>.identity();

    for (final pair in pairs) {
      if (matchedTracks.contains(pair.trackIdx) ||
          matchedDets.contains(pair.detIdx)) {
        continue;
      }
      matchedTracks.add(pair.trackIdx);
      matchedDets.add(pair.detIdx);
      final track = _tracks[pair.trackIdx];
      activeTrackRefs.add(track);
      _applyGeminiDetectionToTrack(
        track,
        detections[pair.detIdx],
        now,
      );
    }

    // Secondary pass: match remaining detections by same pokemonId if box shifted fast
    for (var di = 0; di < detections.length; di++) {
      if (matchedDets.contains(di)) continue;
      final det = detections[di];
      for (var ti = 0; ti < _tracks.length; ti++) {
        if (matchedTracks.contains(ti)) continue;
        if (_tracks[ti].box.pokemonId == det.pokemonId) {
          matchedTracks.add(ti);
          matchedDets.add(di);
          final track = _tracks[ti];
          activeTrackRefs.add(track);
          _applyGeminiDetectionToTrack(track, det, now);
          break;
        }
      }
    }

    // Create new tracks for any remaining unmatched Gemini detections
    for (var di = 0; di < detections.length; di++) {
      if (matchedDets.contains(di)) continue;
      final det = detections[di];
      if (!det.isValidGen1) continue;

      final catalogMatch = _catalogById[det.pokemonId];
      final rect = _detectionRect(det);
      final created = _TrackedCandidate(
        box: TrackedBox(
          trackingId: 'trk_${_nextTrackSeq++}',
          pokemonId: det.pokemonId,
          label: catalogMatch?.name ?? det.name,
          confidence: det.confidence,
          rectNormalized: rect,
          source: TrackedBoxSource.gemini,
          visualMedium: det.visualMedium,
          primaryType: catalogMatch?.types.firstOrNull,
          lastSeenAt: now,
        ),
        lastSeenAt: now,
        steadyAnchorAt: now,
        steadyAnchorRect: List.of(rect),
        lastConfirmedPokemonId: det.pokemonId,
      );
      _tracks.add(created);
      activeTrackRefs.add(created);
    }

    if (clearUnmatchedGeminiOnly) {
      _tracks.removeWhere(
        (track) =>
            track.box.source == TrackedBoxSource.gemini &&
            !activeTrackRefs.contains(track) &&
            !track.box.locked,
      );
    }
  }

  void _applyGeminiDetectionToTrack(
    _TrackedCandidate track,
    VisionDetection det,
    DateTime now,
  ) {
    final catalogMatch = _catalogById[det.pokemonId];
    final targetRect = _detectionRect(det);
    final smoothedRect = lerpNormalizedBox(
      track.box.rectNormalized,
      targetRect,
      cloudLerpAlpha,
    );

    final speciesChanged = track.lastConfirmedPokemonId != det.pokemonId;
    if (speciesChanged) {
      track.autoLockedTriggered = false;
      track.steadyAnchorAt = now;
      track.steadyAnchorRect = List.of(smoothedRect);
      track.lastConfirmedPokemonId = det.pokemonId;
    }

    track.box = track.box.copyWith(
      pokemonId: det.pokemonId,
      label: catalogMatch?.name ?? det.name,
      confidence: det.confidence,
      rectNormalized: smoothedRect,
      source: TrackedBoxSource.gemini,
      visualMedium: det.visualMedium,
      locked: speciesChanged ? false : track.box.locked,
      primaryType: catalogMatch?.types.firstOrNull ?? track.box.primaryType,
      lastSeenAt: now,
    );
    track.lastSeenAt = now;
  }

  List<double> _detectionRect(VisionDetection det) {
    final box = det.box2d;
    if (box == null || box.length < 4) {
      return const [200.0, 200.0, 800.0, 800.0];
    }
    return box
        .take(4)
        .map((v) => v.toDouble().clamp(0.0, 1000.0))
        .toList(growable: false);
  }

  void _pruneStaleTracks(DateTime now) {
    _tracks.removeWhere(
      (track) =>
          !track.box.locked &&
          now.difference(track.lastSeenAt) > staleTrackTimeout,
    );
  }

  Future<void> _evaluateStabilityAndAutoLock(
    DateTime now, {
    bool forceImmediate = false,
    ValueChanged<VisionDetection>? onPokemonLocked,
  }) async {
    for (final track in _tracks) {
      if (!track.box.isIdentified || track.box.locked) {
        continue;
      }

      if (forceImmediate) {
        await _commitLockForTrack(
          track,
          now,
          explicitUserTap: true,
          onPokemonLocked: onPokemonLocked,
        );
        continue;
      }

      final sameSpecies = track.lastConfirmedPokemonId == track.box.pokemonId;
      final anchor = track.steadyAnchorRect;
      final isSteady = sameSpecies &&
          anchor != null &&
          computeIoU(anchor, track.box.rectNormalized) >= steadyIoUThreshold;

      if (!isSteady || track.steadyAnchorAt == null) {
        track.steadyAnchorAt = now;
        track.steadyAnchorRect = List.of(track.box.rectNormalized);
        track.lastConfirmedPokemonId = track.box.pokemonId;
        track.box = track.box.copyWith(stabilityProgress: 0.0);
        continue;
      }

      final elapsedMs = now.difference(track.steadyAnchorAt!).inMilliseconds;
      final targetMs = math.max(1, autoLockDuration.inMilliseconds);
      final progress = (elapsedMs / targetMs).clamp(0.0, 1.0);
      track.box = track.box.copyWith(stabilityProgress: progress);

      if (elapsedMs >= autoLockDuration.inMilliseconds &&
          !track.autoLockedTriggered) {
        await _commitLockForTrack(
          track,
          now,
          explicitUserTap: false,
          onPokemonLocked: onPokemonLocked,
        );
      }
    }
  }

  Future<VisionDetection?> _commitLockForTrack(
    _TrackedCandidate track,
    DateTime now, {
    required bool explicitUserTap,
    ValueChanged<VisionDetection>? onPokemonLocked,
  }) async {
    final detection = track.box.toVisionDetection();
    if (detection == null) return null;

    track.box = track.box.copyWith(
      locked: true,
      stabilityProgress: 1.0,
    );
    track.autoLockedTriggered = true;

    if (!explicitUserTap) {
      final lastLocked = _lastAutoLockBySpecies[detection.pokemonId];
      if (lastLocked != null && now.difference(lastLocked) < lockCooldown) {
        _publishBoxes();
        return detection;
      }
    }
    _lastAutoLockBySpecies[detection.pokemonId] = now;

    _triggerFlash();
    _setDetectionStatus(detection);
    _publishBoxes();

    final sourceTag = detection.source == VisionSource.cactusMirage
        ? 'cactus_mirage'
        : 'gemini_vision';

    await sfxService.playLock();
    if (_disposed) return detection;
    await repository.markSeen(detection.pokemonId, source: sourceTag);
    if (_disposed) return detection;
    await sfxService.playRegister();
    if (_disposed) return detection;
    await sfxService.playPokemonCry(detection.pokemonId);
    if (_disposed) return detection;

    final dexter = _dexterLiveServiceReader?.call();
    if (dexter != null) {
      try {
        await dexter.sendScanEvent(detection);
      } catch (e) {
        debugPrint('Dexter sendScanEvent warning: $e');
      }
    }

    this.onPokemonLocked?.call(detection);
    onPokemonLocked?.call(detection);
    return detection;
  }

  void _publishBoxes() {
    final boxes = currentBoxes;
    onBoxesChanged?.call(boxes);
    final ref = _ref;
    if (ref != null && !_disposed) {
      ref.read(trackedBoxesProvider.notifier).setBoxes(boxes);
    }
  }

  void _triggerFlash() {
    onFlashTriggered?.call();
    final ref = _ref;
    if (ref != null && !_disposed) {
      ref.read(scannerFlashProvider.notifier).trigger();
    }
  }

  void _setModelLoaded(bool loaded) {
    final ref = _ref;
    if (ref != null && !_disposed) {
      ref.read(scannerStatusProvider.notifier).setModelLoaded(loaded);
    }
  }

  void _setScanning(bool scanning, {String? statusMessage}) {
    final ref = _ref;
    if (ref != null && !_disposed) {
      ref
          .read(scannerStatusProvider.notifier)
          .setScanning(scanning, statusMessage: statusMessage);
    }
  }

  void _setDetectionStatus(VisionDetection detection) {
    final ref = _ref;
    if (ref != null && !_disposed) {
      ref.read(scannerStatusProvider.notifier).setDetection(detection);
    }
  }

  void _clearDetectionStatus() {
    final ref = _ref;
    if (ref != null && !_disposed) {
      ref.read(scannerStatusProvider.notifier).clearDetection();
    }
  }

  void _setError(String message) {
    final ref = _ref;
    if (ref != null && !_disposed) {
      ref.read(scannerStatusProvider.notifier).setError(message);
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await mirageDetector.dispose();
    cloudDetector.dispose();
  }
}

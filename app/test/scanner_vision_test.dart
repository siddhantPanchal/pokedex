import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/audio/pokedex_sfx_service.dart';
import 'package:app/core/providers/app_providers.dart';
import 'package:app/core/theme/pokedex_theme.dart';
import 'package:app/data/db/pokedex_database.dart';
import 'package:app/data/repositories/pokedex_repository.dart';
import 'package:app/features/scanner/scanner_feature.dart';

class _RecordingAudioAdapter implements PokedexAudioAdapter {
  final List<String> playedAssets = [];
  int stopCount = 0;

  @override
  Future<void> playAsset(
    String assetPath, {
    required bool lowLatency,
    required double volume,
  }) async {
    playedAssets.add(assetPath);
  }

  @override
  Future<void> stop() async {
    stopCount++;
  }

  @override
  Future<void> dispose() async {}
}

class _RecordingDexterLiveService implements DexterLiveService {
  final List<VisionDetection> scanEvents = [];
  final List<Uint8List> videoFrames = [];

  @override
  Future<void> connect(Uri wsUri) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> startMicStream() async {}

  @override
  Future<void> stopMicStream() async {}

  @override
  Future<void> sendVideoFrame(Uint8List jpegBytes) async {
    videoFrames.add(jpegBytes);
  }

  @override
  Future<void> sendScanEvent(VisionDetection detection) async {
    scanEvents.add(detection);
  }

  @override
  Future<void> sendTextPrompt(String text) async {}

  @override
  Future<void> endTurn() async {}

  @override
  Future<void> dispose() async {}
}

class _FakeMirageAssetBundle extends CachingAssetBundle {
  _FakeMirageAssetBundle(this.assets);

  final Map<String, Uint8List> assets;

  @override
  Future<ByteData> load(String key) async {
    final data = assets[key];
    if (data == null) {
      throw FlutterError('Missing asset: $key');
    }
    return ByteData.view(data.buffer);
  }
}

Uint8List _encodeTestJpeg({int width = 800, int height = 600}) {
  final image = img.Image(width: width, height: height, numChannels: 3);
  img.fill(image, color: img.ColorRgb8(240, 200, 40));
  return Uint8List.fromList(img.encodeJpg(image, quality: 80));
}

Future<String?> _topLevelFakeMirageInfer(
  String letterboxedImagePath,
  String modelDirPath,
) async {
  final bytes = await File(letterboxedImagePath).readAsBytes();
  final decoded = img.decodeImage(bytes);
  if (decoded == null || decoded.width != 512 || decoded.height != 512) {
    return jsonEncode({'error': 'Expected 512x512 letterboxed frame'});
  }
  return jsonEncode({
    'objects': [
      {
        'label': 'pokemon card',
        'confidence': 0.84,
        'box_2d': [200, 250, 800, 750],
        'ocr': 'Pikachu Lv.12',
      },
    ],
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('CoordinateMapper rotations and BoxFit.cover crops', () {
    test('maps 0/90/180/270 sensor rotations accurately', () {
      const box = [100, 200, 300, 400]; // [ymin, xmin, ymax, xmax]

      expect(
        CoordinateMapper.rotateNormalizedBox(box, rotationDegrees: 0),
        [100.0, 200.0, 300.0, 400.0],
      );
      expect(
        CoordinateMapper.rotateNormalizedBox(box, rotationDegrees: 90),
        [200.0, 700.0, 400.0, 900.0],
      );
      expect(
        CoordinateMapper.rotateNormalizedBox(box, rotationDegrees: 180),
        [700.0, 600.0, 900.0, 800.0],
      );
      expect(
        CoordinateMapper.rotateNormalizedBox(box, rotationDegrees: 270),
        [600.0, 100.0, 800.0, 300.0],
      );
      expect(
        CoordinateMapper.rotateNormalizedBox(
          box,
          rotationDegrees: 0,
          mirrorHorizontal: true,
        ),
        [100.0, 600.0, 300.0, 800.0],
      );
    });

    test('computes BoxFit.cover crop offsets on vertical and horizontal mismatch',
        () {
      // Raw Android landscape sensor 1280x720 rotated 90 deg -> oriented 720x1280
      // Fitted with BoxFit.cover into a 360x360 square CRT viewport:
      // scale = 0.5 -> rendered image is 360x640, dy = -140
      final rect = CoordinateMapper.mapNormalizedBox(
        [250, 0, 750, 1000],
        imageSize: const Size(1280, 720),
        viewportSize: const Size(360, 360),
        rotationDegrees: 90,
        boxInSensorCoordinates: false,
      );
      expect(rect.left, closeTo(0.0, 0.01));
      expect(rect.top, closeTo(20.0, 0.01));
      expect(rect.right, closeTo(360.0, 0.01));
      expect(rect.bottom, closeTo(340.0, 0.01));

      // Horizontal crop: 1280x720 (landscape) into 300x600 (tall portrait)
      // scale = 600/720 = 0.8333 -> scaledW = 1066.67, dx = -383.33
      final fitted = CoordinateMapper.coverFittedImageRect(
        orientedSize: const Size(1280, 720),
        viewportSize: const Size(300, 600),
      );
      expect(fitted.left, closeTo(-383.333, 0.01));
      expect(fitted.top, closeTo(0.0, 0.01));
      expect(fitted.width, closeTo(1066.667, 0.01));
      expect(fitted.height, closeTo(600.0, 0.01));
    });

    test('unletterboxes 512x512 coordinates back to original frame space', () {
      final transform = CoordinateMapper.computeLetterboxTransform(
        sourceWidth: 720,
        sourceHeight: 1280,
        targetSize: 512,
      );
      expect(transform.scaledWidth, closeTo(288.0, 0.01));
      expect(transform.scaledHeight, closeTo(512.0, 0.01));
      expect(transform.padX, closeTo(112.0, 0.01));
      expect(transform.padY, closeTo(0.0, 0.01));

      // Content spans x in [112/512*1000, 400/512*1000] = [218.75, 781.25]
      final orig = CoordinateMapper.unletterboxNormalizedBox(
        [250, 218.75, 750, 781.25],
        transform,
      );
      expect(orig[0], closeTo(250.0, 0.5));
      expect(orig[1], closeTo(0.0, 0.5));
      expect(orig[2], closeTo(750.0, 0.5));
      expect(orig[3], closeTo(1000.0, 0.5));
    });
  });

  group('MirageVisionDetector & CloudVisionDetector', () {
    test('parses Mirage structured JSON with code fences, box_2d, and OCR', () {
      const raw = '''
```json
{
  "objects": [
    {
      "label": "pokemon card",
      "confidence": 0.88,
      "box_2d": [150, 220, 780, 710],
      "ocr": "Pikachu HP 60"
    },
    {
      "label": "plush",
      "confidence": 0.79,
      "box_2d": [0.3, 0.05, 0.9, 0.25]
    }
  ],
  "ocr": "Kanto"
}
```
''';

      final boxes = MirageVisionDetector.parseMirageJson(
        raw,
        kantoNameToId: const {'pikachu': 25, 'bulbasaur': 1},
      );

      expect(boxes, hasLength(2));
      expect(boxes[0].pokemonId, 25);
      expect(boxes[0].ocrText, 'Pikachu HP 60');
      expect(boxes[0].visualMedium, 'card');
      expect(boxes[0].source, TrackedBoxSource.mirage);
      expect(boxes[0].rectNormalized, [150.0, 220.0, 780.0, 710.0]);

      expect(boxes[1].pokemonId, isNull);
      expect(boxes[1].visualMedium, 'plush');
      expect(boxes[1].rectNormalized, [300.0, 50.0, 900.0, 250.0]);
    });

    test('extracts mirage.cact and config.json on first launch', () async {
      final tempDocs = await Directory.systemTemp.createTemp('mirage_extract_');
      addTearDown(() async {
        if (await tempDocs.exists()) {
          await tempDocs.delete(recursive: true);
        }
      });

      final bundle = _FakeMirageAssetBundle({
        MirageVisionDetector.configAssetPath:
            Uint8List.fromList(utf8.encode('{"model_type":"mirage"}')),
        MirageVisionDetector.weightsAssetPath:
            Uint8List.fromList([1, 2, 3, 4, 5]),
      });

      final detector = MirageVisionDetector(
        assetBundle: bundle,
        documentsDirectoryProvider: () async => tempDocs,
      );
      addTearDown(detector.dispose);

      final modelDir = await detector.extractModelAssets();
      expect(
        File('${modelDir.path}${Platform.pathSeparator}config.json').existsSync(),
        isTrue,
      );
      expect(
        File('${modelDir.path}${Platform.pathSeparator}mirage.cact')
            .lengthSync(),
        5,
      );
    });

    test('falls back cleanly with isAvailable=false when Cactus FFI is absent',
        () async {
      final tempDocs = await Directory.systemTemp.createTemp('mirage_ffi_');
      addTearDown(() async {
        if (await tempDocs.exists()) {
          await tempDocs.delete(recursive: true);
        }
      });

      final detector = MirageVisionDetector(
        extractAssetsOnInit: false,
        documentsDirectoryProvider: () async => tempDocs,
      );
      addTearDown(detector.dispose);

      final available = await detector.initialize();
      expect(available, isFalse);
      expect(detector.isAvailable, isFalse);

      final result = await detector.detect(_encodeTestJpeg());
      expect(result.isAvailable, isFalse);
      expect(result.boxes, isEmpty);
    });

    test('runs 512x512 letterboxing and JSON parsing inside background Isolate',
        () async {
      final tempDocs = await Directory.systemTemp.createTemp('mirage_iso_');
      addTearDown(() async {
        if (await tempDocs.exists()) {
          await tempDocs.delete(recursive: true);
        }
      });

      final detector = MirageVisionDetector(
        extractAssetsOnInit: false,
        documentsDirectoryProvider: () async => tempDocs,
        isolateInferenceOverride: _topLevelFakeMirageInfer,
      );
      addTearDown(detector.dispose);

      final available = await detector.initialize();
      expect(available, isTrue);

      // 800x600 landscape frame -> padY = (512 - 384)/2 = 64px -> y=[0.2..0.8] maps inside [64..448]
      final result = await detector.detect(
        _encodeTestJpeg(width: 800, height: 600),
        kantoNameToId: const {'pikachu': 25},
      );
      expect(result.isAvailable, isTrue);
      expect(result.boxes, hasLength(1));
      expect(result.boxes.first.pokemonId, 25);
      expect(result.boxes.first.ocrText, 'Pikachu Lv.12');
    });

    test('CloudVisionDetector posts 768px JPEG + mirage_hints and filters IDs',
        () async {
      late Uri capturedUri;
      late Map<String, dynamic> capturedBody;

      final mockClient = MockClient((request) async {
        capturedUri = request.url;
        capturedBody = jsonDecode(request.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'model': 'gemini-3.5-flash-lite',
            'filtered_count': 1,
            'detections': [
              {
                'pokemon_id': 25,
                'name': 'Pikachu',
                'confidence': 0.96,
                'box_2d': [120, 200, 680, 740],
                'visual_medium': 'card',
              },
              {
                'pokemon_id': 152, // Non-Kanto should be filtered client-side too
                'name': 'Chikorita',
                'confidence': 0.95,
                'box_2d': [100, 100, 500, 500],
                'visual_medium': 'card',
              },
              {
                'pokemon_id': 1,
                'name': 'Bulbasaur',
                'confidence': 0.40, // Below 0.55 threshold
                'box_2d': [100, 100, 500, 500],
                'visual_medium': 'plush',
              },
            ],
          }),
          200,
        );
      });

      final cloud = CloudVisionDetector(
        httpClient: mockClient,
        backendUrlReader: () => 'http://127.0.0.1:8000',
      );
      addTearDown(cloud.dispose);

      // Oversized 1600x1200 JPEG gets resized to max 768px before upload
      final response = await cloud.identify(
        _encodeTestJpeg(width: 1600, height: 1200),
        mirageHints: const [
          TrackedBox(
            trackingId: 'm1',
            label: 'pokemon card',
            confidence: 0.85,
            rectNormalized: [110, 190, 670, 730],
            source: TrackedBoxSource.mirage,
            ocrText: 'Pikachu',
          ),
        ],
      );

      expect(capturedUri.toString(), 'http://127.0.0.1:8000/api/v1/vision/identify');
      expect(capturedBody['mirage_hints'], isA<List>());
      final uploadedBytes = base64Decode(capturedBody['image_base64'] as String);
      final uploadedImg = img.decodeImage(uploadedBytes)!;
      expect(uploadedImg.width, lessThanOrEqualTo(768));
      expect(uploadedImg.height, lessThanOrEqualTo(768));

      expect(response.detections, hasLength(1));
      expect(response.detections.first.pokemonId, 25);
      expect(response.detections.first.name, 'Pikachu');
      expect(response.detections.first.visualMedium, 'card');
      expect(response.filteredCount, 3); // 1 server + 2 client
    });

    test('CloudVisionDetector surfaces concise backend JSON detail on HTTP error',
        () async {
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({'detail': 'Gemini Vision upstream error (404): model retired'}),
          502,
        );
      });

      final cloud = CloudVisionDetector(httpClient: mockClient);
      addTearDown(cloud.dispose);

      final response = await cloud.identify(_encodeTestJpeg(width: 120, height: 120));
      expect(response.hasError, isTrue);
      expect(
        response.error,
        'Vision HTTP 502: Gemini Vision upstream error (404): model retired',
      );
      expect(response.detections, isEmpty);
    });
  });

  group('HybridFusionCoordinator: IoU, smoothing, and SEEN registration', () {
    late PokedexDatabase db;
    late PokedexRepository repo;
    late _RecordingAudioAdapter sfxAdapter;
    late _RecordingAudioAdapter cryAdapter;
    late PokedexSfxService sfx;
    late _RecordingDexterLiveService dexter;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = PokedexDatabase.memory();
      repo = PokedexRepository(database: db);
      sfxAdapter = _RecordingAudioAdapter();
      cryAdapter = _RecordingAudioAdapter();
      sfx = PokedexSfxService(
        sfxAdapter: sfxAdapter,
        cryAdapter: cryAdapter,
      );
      dexter = _RecordingDexterLiveService();
    });

    tearDown(() async {
      await sfx.dispose();
      await db.close();
    });

    test('computes IoU and exponential rect lerp smoothing accurately', () {
      expect(
        computeIoU([100, 100, 300, 300], [100, 100, 300, 300]),
        closeTo(1.0, 0.0001),
      );
      expect(
        computeIoU([0, 0, 100, 100], [200, 200, 300, 300]),
        0.0,
      );
      // 100x100 overlapping by 50x100 = 5000 / (10000+10000-5000) = 1/3
      expect(
        computeIoU([0, 0, 100, 100], [0, 50, 100, 150]),
        closeTo(1.0 / 3.0, 0.0001),
      );

      final smoothed = lerpNormalizedBox(
        [100, 100, 200, 200],
        [200, 300, 400, 400],
        0.5,
      );
      expect(smoothed, [150.0, 200.0, 300.0, 300.0]);
    });

    test(
        'fuses Mirage + Gemini multi-box tracking and completes ~1.0s steady auto-lock SEEN flow',
        () async {
      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      var flashCount = 0;
      final lockedEvents = <VisionDetection>[];

      final tempDocs = await Directory.systemTemp.createTemp('hybrid_test_');
      addTearDown(() async {
        if (await tempDocs.exists()) {
          await tempDocs.delete(recursive: true);
        }
      });

      final mirage = MirageVisionDetector(
        extractAssetsOnInit: false,
        documentsDirectoryProvider: () async => tempDocs,
        isolateInferenceOverride: _topLevelFakeMirageInfer,
      );

      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'model': 'gemini-3.5-flash-lite',
            'detections': [
              {
                'pokemon_id': 25,
                'name': 'Pikachu',
                'confidence': 0.96,
                'box_2d': [110, 210, 810, 790],
                'visual_medium': 'card',
              },
              {
                'pokemon_id': 1,
                'name': 'Bulbasaur',
                'confidence': 0.91,
                'box_2d': [50, 20, 450, 190],
                'visual_medium': 'plush',
              },
            ],
          }),
          200,
        );
      });

      final cloud = CloudVisionDetector(
        httpClient: mockClient,
        backendUrlReader: () => 'http://127.0.0.1:8000',
      );

      final coordinator = HybridFusionCoordinator(
        mirageDetector: mirage,
        cloudDetector: cloud,
        repository: repo,
        sfxService: sfx,
        dexterLiveServiceReader: () => dexter,
        clock: () => now,
        onFlashTriggered: () => flashCount++,
        onPokemonLocked: lockedEvents.add,
      );
      addTearDown(coordinator.dispose);

      await coordinator.initialize();
      expect(coordinator.isMirageAvailable, isTrue);

      // Frame at t=0ms: Mirage detects box & OCR -> early Cloud confirms Pikachu & Bulbasaur
      final frame = _encodeTestJpeg(width: 800, height: 600);
      var boxes = await coordinator.processLiveFrame(frame);
      expect(boxes, hasLength(2));
      expect(boxes.any((b) => b.pokemonId == 25 && !b.locked), isTrue);
      expect(boxes.any((b) => b.pokemonId == 1 && !b.locked), isTrue);
      expect(flashCount, 0);

      // Frame at t=500ms: steady progress ~0.5, not yet auto-locked
      now = now.add(const Duration(milliseconds: 500));
      boxes = await coordinator.processLiveFrame(frame);
      final pikaMid = boxes.firstWhere((b) => b.pokemonId == 25);
      expect(pikaMid.locked, isFalse);
      expect(pikaMid.stabilityProgress, closeTo(0.5, 0.05));
      expect(await db.getProgressFor(25), isNull);

      // Frame at t=1050ms: steady >= 1000ms -> triggers auto-lock, flash, SFX, cry, Drift SEEN, Dexter event
      now = now.add(const Duration(milliseconds: 550));
      boxes = await coordinator.processLiveFrame(frame);

      final pikaLocked = boxes.firstWhere((b) => b.pokemonId == 25);
      expect(pikaLocked.locked, isTrue);
      expect(pikaLocked.displayLabel, '#025 PIKACHU 96%');
      expect(flashCount, greaterThanOrEqualTo(1));

      final progress25 = await db.getProgressFor(25);
      expect(progress25, isNotNull);
      expect(progress25!.seen, isTrue);
      expect(progress25.lastSource, 'gemini_vision');

      expect(sfxAdapter.playedAssets, contains('audio/sfx/sfx_lock.wav'));
      expect(sfxAdapter.playedAssets, contains('audio/sfx/sfx_register.wav'));
      expect(cryAdapter.playedAssets, contains('audio/cries/25.ogg'));
      expect(dexter.scanEvents.map((e) => e.pokemonId), contains(25));
      expect(lockedEvents.map((e) => e.pokemonId), contains(25));
    });

    test('CloudVisionDetector takes over seamlessly when Mirage FFI is unavailable',
        () async {
      var now = DateTime.utc(2026, 6, 1, 12, 0, 0);
      final tempDocs = await Directory.systemTemp.createTemp('cloud_only_');
      addTearDown(() async {
        if (await tempDocs.exists()) {
          await tempDocs.delete(recursive: true);
        }
      });

      final mirage = MirageVisionDetector(
        extractAssetsOnInit: false,
        documentsDirectoryProvider: () async => tempDocs,
      );
      final mockClient = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'model': 'gemini-3.5-flash-lite',
            'detections': [
              {
                'pokemon_id': 4,
                'name': 'Charmander',
                'confidence': 0.93,
                'box_2d': [200, 200, 700, 700],
                'visual_medium': 'figure',
              },
            ],
          }),
          200,
        );
      });
      final cloud = CloudVisionDetector(httpClient: mockClient);

      final coordinator = HybridFusionCoordinator(
        mirageDetector: mirage,
        cloudDetector: cloud,
        repository: repo,
        sfxService: sfx,
        dexterLiveServiceReader: () => dexter,
        clock: () => now,
      );
      addTearDown(coordinator.dispose);

      await coordinator.initialize();
      expect(coordinator.isMirageAvailable, isFalse);

      final frame = _encodeTestJpeg(width: 640, height: 480);
      final boxes = await coordinator.processLiveFrame(frame);
      expect(boxes, hasLength(1));
      expect(boxes.first.pokemonId, 4);
      expect(boxes.first.primaryType, 'Fire');

      // Tap-to-lock immediately registers Charmander as SEEN
      final locked = await coordinator.lockTrackedBox(boxes.first.trackingId);
      expect(locked, isNotNull);
      expect(locked!.pokemonId, 4);
      expect((await db.getProgressFor(4))?.seen, isTrue);
      expect(cryAdapter.playedAssets, contains('audio/cries/4.ogg'));
    });
  });

  group('BoundingBoxOverlay & PokedexScannerViewport widgets', () {
    testWidgets(
        'BoundingBoxOverlay renders #025 PIKACHU 96% + SCANNING... pills and tap-to-lock',
        (tester) async {
      TrackedBox? tappedBox;

      const boxes = [
        TrackedBox(
          trackingId: 'box_pikachu',
          pokemonId: 25,
          label: 'Pikachu',
          confidence: 0.96,
          rectNormalized: [150, 120, 650, 560],
          source: TrackedBoxSource.gemini,
          visualMedium: 'card',
          primaryType: 'Electric',
          locked: true,
        ),
        TrackedBox(
          trackingId: 'box_unknown',
          label: 'SCANNING...',
          confidence: 0.72,
          rectNormalized: [400, 620, 820, 920],
          source: TrackedBoxSource.mirage,
          locked: false,
        ),
      ];

      await tester.pumpWidget(
        pokedexMixScope(
          child: MaterialApp(
            home: Scaffold(
              body: SizedBox(
                width: 360,
                height: 360,
                child: BoundingBoxOverlay(
                  boxes: boxes,
                  imageSize: const Size(720, 720),
                  onBoxTap: (box) => tappedBox = box,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.text('#025 PIKACHU 96%'), findsOneWidget);
      expect(find.text('SCANNING...'), findsOneWidget);
      expect(find.byType(CustomPaint), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('tracked_box_box_pikachu')));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tappedBox?.trackingId, 'box_pikachu');

      await tester.tap(find.byKey(const ValueKey('tracked_pill_box_unknown')));
      await tester.pump(const Duration(milliseconds: 16));
      expect(tappedBox?.trackingId, 'box_unknown');
    });

    testWidgets(
        'PokedexScannerViewport handles missing camera cleanly and triggers scan lock',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = PokedexRepository(database: db);
      await tester.runAsync(() => repo.loadCatalog());
      final sfx = PokedexSfxService.noop();
      final dexter = _RecordingDexterLiveService();
      final locked = <VisionDetection>[];

      final tempDocs = Directory.systemTemp.createTempSync('viewport_test_');
      addTearDown(() async {
        await tester.runAsync(() async {
          await db.close();
          if (tempDocs.existsSync()) {
            tempDocs.deleteSync(recursive: true);
          }
        });
      });

      late HybridFusionCoordinator coordinator;

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            pokedexDatabaseProvider.overrideWithValue(db),
            pokedexRepositoryProvider.overrideWithValue(repo),
            pokedexSfxServiceProvider.overrideWithValue(sfx),
            dexterLiveServiceProvider.overrideWithValue(dexter),
            visionPipelineServiceProvider.overrideWith((ref) {
              coordinator = HybridFusionCoordinator(
                mirageDetector: MirageVisionDetector(
                  extractAssetsOnInit: false,
                  documentsDirectoryProvider: () async => tempDocs,
                ),
                cloudDetector: CloudVisionDetector(
                  httpClient: MockClient(
                    (_) async => http.Response('{"detections":[]}', 200),
                  ),
                ),
                repository: repo,
                sfxService: sfx,
                dexterLiveServiceReader: () => dexter,
                ref: ref,
              );
              ref.onDispose(coordinator.dispose);
              return coordinator;
            }),
          ],
          child: pokedexMixScope(
            child: MaterialApp(
              theme: PokedexTheme.materialTheme(),
              home: Scaffold(
                body: SizedBox(
                  width: 340,
                  height: 300,
                  child: PokedexScannerViewport(
                    availableCamerasLoader: () async => const [],
                    permissionRequester: () async => true,
                    onPokemonLocked: locked.add,
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 80));
      expect(find.textContaining('NO CAMERA DETECTED'), findsOneWidget);

      // Populate an identified track and trigger hardware Scan button
      coordinator.setDebugTracks([
        const TrackedBox(
          trackingId: 'trk_1',
          pokemonId: 25,
          label: 'Pikachu',
          confidence: 0.96,
          rectNormalized: [200, 200, 750, 750],
          source: TrackedBoxSource.gemini,
          visualMedium: 'card',
          primaryType: 'Electric',
        ),
      ]);
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('#025 PIKACHU 96%'), findsOneWidget);

      final element = tester.element(find.byType(PokedexScannerViewport));
      final container = ProviderScope.containerOf(element);
      container.read(scanTriggerProvider.notifier).trigger();
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(milliseconds: 220));

      expect(locked, hasLength(1));
      expect(locked.first.pokemonId, 25);
      final progress25 = await tester.runAsync(() => db.getProgressFor(25));
      expect(progress25?.seen, isTrue);
      expect(find.text('LOCKED #025'), findsOneWidget);
      expect(find.text('LOCKED #025 PIKACHU'), findsOneWidget);

      // Tapping RESCAN unlocks the track and clears active detection
      await tester.tap(find.text('RESCAN'));
      await tester.pump(const Duration(milliseconds: 50));
      expect(find.text('LOCKED #025 PIKACHU'), findsNothing);

      // Cleanly unmount ProviderScope before db.close()
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump(Duration.zero);
    });

    test('createVisionPipelineService wires HybridFusionCoordinator via Riverpod',
        () async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = PokedexRepository(database: db);
      final container = ProviderContainer(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexRepositoryProvider.overrideWithValue(repo),
          pokedexSfxServiceProvider.overrideWithValue(PokedexSfxService.noop()),
          visionPipelineServiceProvider.overrideWith(createVisionPipelineService),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final service = container.read(visionPipelineServiceProvider);
      expect(service, isA<HybridFusionCoordinator>());
      expect(container.read(trackedBoxesProvider), isEmpty);
      expect(container.read(scanTriggerProvider), 0);
    });
  });
}

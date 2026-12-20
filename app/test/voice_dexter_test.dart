import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/audio/pokedex_sfx_service.dart';
import 'package:app/core/providers/app_providers.dart';
import 'package:app/data/db/pokedex_database.dart';
import 'package:app/data/repositories/pokedex_repository.dart';
import 'package:app/features/voice/voice_feature.dart';

class _EmptyAssetBundle extends CachingAssetBundle {
  @override
  Future<ByteData> load(String key) async {
    throw FlutterError('Missing test asset: $key');
  }
}

class _FakeSocketTransport implements LiveSocketTransport {
  _FakeSocketTransport({this.readyError});

  final Object? readyError;
  final StreamController<dynamic> _inbound = StreamController<dynamic>.broadcast();
  final List<String> sentFrames = [];
  bool closed = false;
  int? _closeCode;
  String? _closeReason;

  List<Map<String, dynamic>> get sentJson => sentFrames
      .map((raw) => Map<String, dynamic>.from(jsonDecode(raw) as Map))
      .toList(growable: false);

  void emitServerJson(Map<String, dynamic> payload) {
    if (!_inbound.isClosed) {
      _inbound.add(jsonEncode(payload));
    }
  }

  void emitSocketError(Object error) {
    if (!_inbound.isClosed) {
      _inbound.addError(error);
    }
  }

  Future<void> closeFromServer({int? code, String? reason}) async {
    _closeCode = code;
    _closeReason = reason;
    closed = true;
    await _inbound.close();
  }

  @override
  Stream<dynamic> get stream => _inbound.stream;

  @override
  Future<void> get ready =>
      readyError != null ? Future<void>.error(readyError!) : Future<void>.value();

  @override
  int? get closeCode => _closeCode;

  @override
  String? get closeReason => _closeReason;

  @override
  void sendText(String data) {
    sentFrames.add(data);
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) async {
    _closeCode = closeCode;
    _closeReason = closeReason;
    closed = true;
    if (!_inbound.isClosed) {
      await _inbound.close();
    }
  }
}

class _FakePcmAudioBridge implements PcmAudioBridge {
  _FakePcmAudioBridge({
    this.micPermissionGranted = true,
    this.supportsDrainNotification = false,
  });

  final bool micPermissionGranted;
  @override
  final bool supportsDrainNotification;

  final StreamController<void> _drainedController =
      StreamController<void>.broadcast();
  StreamController<Uint8List>? _micController;

  int startRecordingCalls = 0;
  int stopRecordingCalls = 0;
  int lastRecordSampleRate = 0;
  int lastRecordChannels = 0;

  int setupPlaybackCalls = 0;
  int stopPlaybackCalls = 0;
  int disposeCalls = 0;
  int lastPlaybackSampleRate = 0;
  int lastPlaybackChannels = 0;

  final List<Uint8List> fedPlaybackChunks = [];

  void pushMicPcm(Uint8List chunk) {
    final controller = _micController;
    if (controller != null && !controller.isClosed) {
      controller.add(chunk);
    }
  }

  void emitPlaybackDrained() {
    if (!_drainedController.isClosed) {
      _drainedController.add(null);
    }
  }

  @override
  Stream<void> get playbackDrainedStream => _drainedController.stream;

  @override
  Future<bool> hasMicPermission({bool request = true}) async {
    return micPermissionGranted;
  }

  @override
  Future<Stream<Uint8List>> startRecording({
    int sampleRate = kDexterInputSampleRate,
    int numChannels = kDexterAudioChannels,
  }) async {
    startRecordingCalls++;
    lastRecordSampleRate = sampleRate;
    lastRecordChannels = numChannels;
    _micController = StreamController<Uint8List>.broadcast();
    return _micController!.stream;
  }

  @override
  Future<void> stopRecording() async {
    stopRecordingCalls++;
    await _micController?.close();
    _micController = null;
  }

  @override
  Future<void> setupPlayback({
    int sampleRate = kDexterOutputSampleRate,
    int channelCount = kDexterAudioChannels,
  }) async {
    setupPlaybackCalls++;
    lastPlaybackSampleRate = sampleRate;
    lastPlaybackChannels = channelCount;
  }

  @override
  Future<void> feedPlayback(Uint8List pcmBytes) async {
    fedPlaybackChunks.add(Uint8List.fromList(pcmBytes));
  }

  @override
  Future<void> stopPlayback() async {
    stopPlaybackCalls++;
  }

  @override
  Future<void> dispose() async {
    disposeCalls++;
    await _micController?.close();
    await _drainedController.close();
  }
}

class _SpyAudioAdapter implements PokedexAudioAdapter {
  final List<String> playedAssets = [];
  int stopCalls = 0;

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
    stopCalls++;
  }

  @override
  Future<void> dispose() async {}
}

Uint8List _constantPcm16(int sampleValue, {int sampleCount = 160}) {
  final data = ByteData(sampleCount * 2);
  for (var i = 0; i < sampleCount; i++) {
    data.setInt16(i * 2, sampleValue, Endian.little);
  }
  return data.buffer.asUint8List();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('PCM16 RMS & visual amplitude helpers', () {
    test('computes zero for empty or silent buffers and bounded RMS for tones',
        () {
      expect(computePcm16Rms(Uint8List(0)), 0.0);
      expect(computePcm16Rms(_constantPcm16(0)), 0.0);
      expect(computeVoiceVisualAmplitude(_constantPcm16(0)), 0.0);

      final halfScale = _constantPcm16(16384);
      expect(computePcm16Rms(halfScale), closeTo(0.5, 0.001));

      final fullScale = _constantPcm16(-32768);
      expect(computePcm16Rms(fullScale), closeTo(1.0, 0.001));
      expect(computeVoiceVisualAmplitude(fullScale), closeTo(1.0, 0.001));

      final low = computeVoiceVisualAmplitude(_constantPcm16(2000));
      final med = computeVoiceVisualAmplitude(_constantPcm16(8000));
      final high = computeVoiceVisualAmplitude(_constantPcm16(24000));
      expect(low, greaterThan(0.0));
      expect(med, greaterThan(low));
      expect(high, greaterThan(med));
      expect(high, lessThanOrEqualTo(1.0));
    });

    test('handles odd trailing byte and non-zero ByteBuffer sublistView offsets',
        () {
      final padded = Uint8List(10);
      final viewData = ByteData.view(padded.buffer);
      viewData.setInt16(0, 0, Endian.little);
      viewData.setInt16(2, 16384, Endian.little);
      viewData.setInt16(4, 16384, Endian.little);
      viewData.setInt16(6, 16384, Endian.little);
      padded[8] = 0x7f; // trailing odd byte ignored

      final slice = Uint8List.sublistView(padded, 2, 9);
      expect(computePcm16Rms(slice), closeTo(0.5, 0.001));
    });
  });

  group('GeminiDexterLiveService WebSocket, audio & tools', () {
    late PokedexDatabase db;
    late PokedexRepository repo;
    late _SpyAudioAdapter sfxSpy;
    late _SpyAudioAdapter crySpy;
    late PokedexSfxService sfxService;
    late _FakeSocketTransport transport;
    late _FakePcmAudioBridge audioBridge;
    late ProviderContainer container;
    late GeminiDexterLiveService service;
    late Uri wsUri;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = PokedexDatabase.memory();
      repo = PokedexRepository(
        database: db,
        assetBundle: _EmptyAssetBundle(),
      );
      sfxSpy = _SpyAudioAdapter();
      crySpy = _SpyAudioAdapter();
      sfxService = PokedexSfxService(sfxAdapter: sfxSpy, cryAdapter: crySpy);
      transport = _FakeSocketTransport();
      audioBridge = _FakePcmAudioBridge();
      wsUri = Uri.parse('ws://127.0.0.1:8000/ws/live');

      container = ProviderContainer(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexRepositoryProvider.overrideWithValue(repo),
          pokedexSfxServiceProvider.overrideWithValue(sfxService),
          dexterLiveServiceProvider.overrideWith(
            (ref) {
              final s = GeminiDexterLiveService(
                ref: ref,
                socketConnector: (_) => transport,
                audioBridge: audioBridge,
              );
              ref.onDispose(s.dispose);
              return s;
            },
          ),
        ],
      );
      service = container.read(dexterLiveServiceProvider)
          as GeminiDexterLiveService;
    });

    tearDown(() async {
      container.dispose();
      await sfxService.dispose();
      await db.close();
    });

    test(
        'serializes outbound audio, video_frame, scan_event, text, end_turn & PTT',
        () async {
      // Disconnected calls should be safe no-ops without throwing.
      await service.sendVideoFrame(Uint8List.fromList([1, 2, 3]));
      await service.sendTextPrompt('Hello while offline');
      await service.endTurn();
      expect(transport.sentFrames, isEmpty);

      await service.connect(wsUri);
      expect(
        container.read(dexterVoiceStateProvider).connectionState,
        DexterConnectionState.connected,
      );

      // Live Duplex Mic start & PCM audio serialization
      await service.toggleDuplexMic();
      expect(service.isMicActive, isTrue);
      expect(audioBridge.lastRecordSampleRate, 16000);
      expect(audioBridge.lastRecordChannels, 1);
      expect(
        container.read(dexterVoiceStateProvider).connectionState,
        DexterConnectionState.listening,
      );

      final micPcm = _constantPcm16(1200, sampleCount: 32);
      audioBridge.pushMicPcm(micPcm);
      await pumpEventQueue();

      final audioMsg = transport.sentJson.last;
      expect(audioMsg['type'], 'audio');
      expect(audioMsg['mime_type'], 'audio/pcm;rate=16000');
      expect(base64Decode(audioMsg['data'] as String), equals(micPcm));

      await service.toggleDuplexMic();
      expect(service.isMicActive, isFalse);
      expect(audioBridge.stopRecordingCalls, 1);

      // Video frame
      final jpegBytes = Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0, 0x01]);
      await service.sendVideoFrame(jpegBytes);
      final videoMsg = transport.sentJson.last;
      expect(videoMsg['type'], 'video_frame');
      expect(videoMsg['mime_type'], 'image/jpeg');
      expect(base64Decode(videoMsg['data'] as String), equals(jpegBytes));

      // Scan event (Gen-1 and non-Gen-1)
      await service.sendScanEvent(
        const VisionDetection(
          pokemonId: 25,
          name: 'Pikachu',
          confidence: 0.96,
          source: VisionSource.geminiVision,
          visualMedium: 'card',
          box2d: [100, 150, 700, 800],
        ),
      );
      final scanMsg = transport.sentJson.last;
      expect(scanMsg['type'], 'scan_event');
      expect(scanMsg['pokemon_id'], 25);
      expect(scanMsg['name'], 'Pikachu');
      expect(scanMsg['confidence'], 0.96);
      expect(scanMsg['source'], 'gemini_vision');
      expect(scanMsg['visual_medium'], 'card');
      expect(scanMsg['box_2d'], [100, 150, 700, 800]);
      expect(container.read(dexterVoiceStateProvider).activePokemonId, 25);

      await service.sendScanEvent(
        const VisionDetection(
          pokemonId: 152,
          name: 'Chikorita',
          confidence: 0.91,
          source: VisionSource.cactusMirage,
          visualMedium: 'plush',
        ),
      );
      expect(transport.sentJson.last['pokemon_id'], 152);
      expect(container.read(dexterVoiceStateProvider).activePokemonId, 25);

      // Text prompt
      await service.sendTextPrompt('What are its weaknesses?');
      final textMsg = transport.sentJson.last;
      expect(textMsg, {
        'type': 'text',
        'text': 'What are its weaknesses?',
        'end_turn': true,
      });
      expect(
        container.read(dexterVoiceStateProvider).transcripts.last.text,
        'What are its weaknesses?',
      );

      // Push-to-Talk start -> stream -> release calls endTurn()
      await service.startPushToTalk();
      expect(service.isMicActive, isTrue);
      audioBridge.pushMicPcm(_constantPcm16(800, sampleCount: 16));
      await pumpEventQueue();
      expect(transport.sentJson.last['type'], 'audio');

      await service.stopPushToTalk();
      expect(service.isMicActive, isFalse);
      expect(transport.sentJson.last, {'type': 'end_turn'});
    });

    test(
        'handles inbound setup_complete, streaming transcripts, 24kHz audio, turn_complete, and interrupted',
        () async {
      await service.connect(wsUri);

      transport.emitServerJson({'type': 'setup_complete'});
      await pumpEventQueue();
      expect(
        container.read(dexterVoiceStateProvider).connectionState,
        DexterConnectionState.connected,
      );

      // Streaming user + assistant partial transcripts merge into single entries per turn
      transport.emitServerJson({
        'type': 'transcript',
        'role': 'user',
        'text': 'Tell me about ',
        'finished': false,
      });
      transport.emitServerJson({
        'type': 'transcript',
        'role': 'user',
        'text': 'Pikachu.',
        'finished': true,
      });
      transport.emitServerJson({
        'type': 'transcript',
        'role': 'assistant',
        'text': 'Pikachu, ',
        'finished': false,
      });
      transport.emitServerJson({
        'type': 'transcript',
        'role': 'assistant',
        'text': 'the Mouse Pokémon.',
        'finished': false,
      });
      await pumpEventQueue();

      var voiceState = container.read(dexterVoiceStateProvider);
      expect(voiceState.transcripts, hasLength(2));
      expect(voiceState.transcripts[0].speaker, 'user');
      expect(voiceState.transcripts[0].text, 'Tell me about Pikachu.');
      expect(voiceState.transcripts[0].isPartial, isFalse);
      expect(voiceState.transcripts[1].speaker, 'assistant');
      expect(voiceState.transcripts[1].text, 'Pikachu, the Mouse Pokémon.');
      expect(voiceState.transcripts[1].isPartial, isTrue);

      // Inbound 24kHz PCM audio updates speaker feed, amplitude provider, and state
      final outPcm = _constantPcm16(16384, sampleCount: 120);
      transport.emitServerJson({
        'type': 'audio',
        'data': base64Encode(outPcm),
        'mime_type': 'audio/pcm;rate=24000',
      });
      await pumpEventQueue();

      expect(audioBridge.fedPlaybackChunks, hasLength(1));
      expect(audioBridge.fedPlaybackChunks.first, equals(outPcm));
      expect(container.read(dexterVoiceAmplitudeProvider), greaterThan(0.4));
      voiceState = container.read(dexterVoiceStateProvider);
      expect(voiceState.isPlayingAudio, isTrue);
      expect(voiceState.connectionState, DexterConnectionState.speaking);

      // turn_complete finalizes partial transcript & resets amplitude/playing state
      transport.emitServerJson({'type': 'turn_complete'});
      await pumpEventQueue();

      voiceState = container.read(dexterVoiceStateProvider);
      expect(voiceState.isPlayingAudio, isFalse);
      expect(voiceState.connectionState, DexterConnectionState.connected);
      expect(voiceState.transcripts[1].isPartial, isFalse);
      expect(container.read(dexterVoiceAmplitudeProvider), 0.0);

      // Second audio burst followed by server 'interrupted' flushes playback
      transport.emitServerJson({
        'type': 'audio',
        'data': base64Encode(_constantPcm16(10000, sampleCount: 64)),
      });
      await pumpEventQueue();
      expect(container.read(dexterVoiceStateProvider).isPlayingAudio, isTrue);
      expect(container.read(dexterVoiceAmplitudeProvider), greaterThan(0.0));

      transport.emitServerJson({'type': 'interrupted'});
      await pumpEventQueue();

      expect(audioBridge.stopPlaybackCalls, 1);
      expect(container.read(dexterVoiceStateProvider).isPlayingAudio, isFalse);
      expect(
        container.read(dexterVoiceStateProvider).connectionState,
        DexterConnectionState.connected,
      );
      expect(container.read(dexterVoiceAmplitudeProvider), 0.0);
    });

    test('duplex barge-in flushes audio playback when mic RMS exceeds threshold',
        () async {
      await service.connect(wsUri);
      await service.startMicStream();

      // Start Dexter speaking
      transport.emitServerJson({
        'type': 'audio',
        'data': base64Encode(_constantPcm16(12000, sampleCount: 80)),
      });
      await pumpEventQueue();
      expect(container.read(dexterVoiceStateProvider).isPlayingAudio, isTrue);
      expect(container.read(dexterVoiceAmplitudeProvider), greaterThan(0.0));

      // Quiet ambient noise below default threshold (0.08) should NOT interrupt
      final quietMic = _constantPcm16(300, sampleCount: 80);
      expect(computePcm16Rms(quietMic), lessThan(kDefaultBargeInRmsThreshold));
      audioBridge.pushMicPcm(quietMic);
      await pumpEventQueue();

      expect(audioBridge.stopPlaybackCalls, 0);
      expect(container.read(dexterVoiceStateProvider).isPlayingAudio, isTrue);

      // Loud user speech above threshold MUST barge-in & flush speaker playback
      final speechMic = _constantPcm16(12000, sampleCount: 80);
      expect(
        computePcm16Rms(speechMic),
        greaterThanOrEqualTo(kDefaultBargeInRmsThreshold),
      );
      audioBridge.pushMicPcm(speechMic);
      await pumpEventQueue();

      expect(audioBridge.stopPlaybackCalls, 1);
      expect(container.read(dexterVoiceAmplitudeProvider), 0.0);
      final state = container.read(dexterVoiceStateProvider);
      expect(state.isPlayingAudio, isFalse);
      expect(state.isMicActive, isTrue);
      expect(state.connectionState, DexterConnectionState.listening);

      // Interrupting user speech chunk must still be sent to backend
      expect(
        base64Decode(transport.sentJson.last['data'] as String),
        equals(speechMic),
      );
    });

    test('dispatches tool_action events to Drift repository, SFX, and UI providers',
        () async {
      await service.connect(wsUri);

      // 1) register_pokemon_state: seen -> caught
      transport.emitServerJson({
        'type': 'tool_action',
        'action': 'register_pokemon_state',
        'args': {'pokemon_id': 25, 'name': 'Pikachu', 'state': 'seen'},
      });
      await pumpEventQueue();

      var progress = await repo.getProgressFor(25);
      expect(progress.seen, isTrue);
      expect(progress.caught, isFalse);
      expect(progress.lastSource, 'gemini_live');
      expect(sfxSpy.playedAssets, contains(PokedexSfx.lock.assetPath));

      transport.emitServerJson({
        'type': 'tool_action',
        'action': 'register_pokemon_state',
        'args': {'pokemon_id': 25, 'name': 'Pikachu', 'state': 'caught'},
      });
      await pumpEventQueue();

      progress = await repo.getProgressFor(25);
      expect(progress.seen, isTrue);
      expect(progress.caught, isTrue);
      expect(sfxSpy.playedAssets, contains(PokedexSfx.register.assetPath));

      // Out-of-range pokemon_id (outside 1..151) is safely ignored
      transport.emitServerJson({
        'type': 'tool_action',
        'action': 'register_pokemon_state',
        'args': {'pokemon_id': 152, 'state': 'seen'},
      });
      await pumpEventQueue();

      // 2) navigate_pokedex_ui
      transport.emitServerJson({
        'type': 'tool_action',
        'action': 'navigate_pokedex_ui',
        'args': {'target': 'scanner'},
      });
      await pumpEventQueue();
      expect(
        container.read(activePokedexTabProvider),
        PokedexShellTab.scanner,
      );

      transport.emitServerJson({
        'type': 'tool_action',
        'action': 'navigate_pokedex_ui',
        'args': {
          'target': 'entry_detail',
          'pokemon_id': 6,
          'detail_tab': 'stats',
        },
      });
      await pumpEventQueue();
      expect(container.read(activePokedexTabProvider), PokedexShellTab.dex);
      expect(container.read(selectedPokemonIdProvider), 6);
      expect(container.read(dexterDetailTabProvider), 'stats');
      expect(container.read(dexterActiveDetailTabProvider), 'stats');
      expect(container.read(dexterVoiceStateProvider).activePokemonId, 6);

      transport.emitServerJson({
        'type': 'tool_action',
        'action': 'navigate_pokedex_ui',
        'args': {'target': 'dex_list', 'filter_type': 'electric'},
      });
      await pumpEventQueue();
      expect(container.read(activePokedexTabProvider), PokedexShellTab.dex);
      expect(container.read(selectedPokemonIdProvider), isNull);
      expect(container.read(pokedexTypeFilterProvider), 'Electric');

      // 3) play_pokemon_cry
      transport.emitServerJson({
        'type': 'tool_action',
        'action': 'play_pokemon_cry',
        'args': {'pokemon_id': 25, 'name': 'Pikachu'},
      });
      await pumpEventQueue();
      expect(crySpy.playedAssets, ['audio/cries/25.ogg']);
    });

    test('handles connection, stream, disconnect, and reconnect errors cleanly',
        () async {
      var attempt = 0;
      late _FakeSocketTransport activeTransport;

      final errorContainer = ProviderContainer(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexRepositoryProvider.overrideWithValue(repo),
          pokedexSfxServiceProvider.overrideWithValue(sfxService),
          dexterLiveServiceProvider.overrideWith(
            (ref) {
              final s = GeminiDexterLiveService(
                ref: ref,
                socketConnector: (_) {
                  attempt++;
                  if (attempt == 1) {
                    activeTransport = _FakeSocketTransport(
                      readyError: const SocketException('Connection refused'),
                    );
                  } else {
                    activeTransport = _FakeSocketTransport();
                  }
                  return activeTransport;
                },
                audioBridge: audioBridge,
              );
              ref.onDispose(s.dispose);
              return s;
            },
          ),
        ],
      );
      addTearDown(errorContainer.dispose);

      final testService = errorContainer.read(dexterLiveServiceProvider)
          as GeminiDexterLiveService;

      // Attempt 1 fails cleanly via state without throwing
      await testService.connect(wsUri);
      var voiceState = errorContainer.read(dexterVoiceStateProvider);
      expect(voiceState.connectionState, DexterConnectionState.error);
      expect(voiceState.lastError, contains('Connection refused'));
      expect(testService.isSocketConnected, isFalse);

      // Reconnect succeeds and clears error
      await testService.reconnect();
      voiceState = errorContainer.read(dexterVoiceStateProvider);
      expect(voiceState.connectionState, DexterConnectionState.connected);
      expect(voiceState.lastError, isNull);
      expect(testService.isSocketConnected, isTrue);

      // Mid-stream socket error shuts down mic/playback and surfaces error state
      await testService.startMicStream();
      activeTransport.emitServerJson({
        'type': 'audio',
        'data': base64Encode(_constantPcm16(9000, sampleCount: 40)),
      });
      await pumpEventQueue();

      activeTransport.emitSocketError(const SocketException('Broken pipe'));
      await pumpEventQueue();

      voiceState = errorContainer.read(dexterVoiceStateProvider);
      expect(voiceState.connectionState, DexterConnectionState.error);
      expect(voiceState.isMicActive, isFalse);
      expect(voiceState.isPlayingAudio, isFalse);
      expect(errorContainer.read(dexterVoiceAmplitudeProvider), 0.0);

      // Clean reconnect + intentional disconnect
      await testService.reconnect();
      expect(
        errorContainer.read(dexterVoiceStateProvider).connectionState,
        DexterConnectionState.connected,
      );
      await testService.disconnect();
      voiceState = errorContainer.read(dexterVoiceStateProvider);
      expect(voiceState.connectionState, DexterConnectionState.disconnected);
      expect(voiceState.lastError, isNull);
      expect(testService.isSocketConnected, isFalse);
    });

    test('createDexterLiveService factory binds cleanly to ProviderContainer',
        () async {
      final wiredContainer = ProviderContainer(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexRepositoryProvider.overrideWithValue(repo),
          pokedexSfxServiceProvider.overrideWithValue(sfxService),
          dexterLiveServiceProvider.overrideWith(createDexterLiveService),
        ],
      );

      final created = wiredContainer.read(dexterLiveServiceProvider);
      expect(created, isA<GeminiDexterLiveService>());
      expect(
        wiredContainer.read(dexterVoiceAmplitudeProvider),
        0.0,
      );
      expect(wiredContainer.read(dexterDetailTabProvider), 'info');

      wiredContainer.read(dexterDetailTabProvider.notifier).nextTab();
      expect(wiredContainer.read(dexterDetailTabProvider), 'stats');
      wiredContainer.read(dexterDetailTabProvider.notifier).previousTab();
      expect(wiredContainer.read(dexterDetailTabProvider), 'info');

      wiredContainer.dispose();
    });

    test('handles denied mic permission without activating stream', () async {
      final deniedBridge = _FakePcmAudioBridge(micPermissionGranted: false);
      final deniedContainer = ProviderContainer(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexRepositoryProvider.overrideWithValue(repo),
          pokedexSfxServiceProvider.overrideWithValue(sfxService),
          dexterLiveServiceProvider.overrideWith(
            (ref) {
              final s = GeminiDexterLiveService(
                ref: ref,
                socketConnector: (_) => transport,
                audioBridge: deniedBridge,
              );
              ref.onDispose(s.dispose);
              return s;
            },
          ),
        ],
      );
      addTearDown(deniedContainer.dispose);

      final testService = deniedContainer.read(dexterLiveServiceProvider)
          as GeminiDexterLiveService;
      await testService.connect(wsUri);
      await testService.startMicStream();

      expect(deniedBridge.startRecordingCalls, 0);
      expect(testService.isMicActive, isFalse);
      final voiceState = deniedContainer.read(dexterVoiceStateProvider);
      expect(voiceState.connectionState, DexterConnectionState.error);
      expect(voiceState.lastError, contains('permission denied'));
    });

    test('waits for drain notification after turn_complete when supported',
        () async {
      final drainBridge = _FakePcmAudioBridge(supportsDrainNotification: true);
      final drainContainer = ProviderContainer(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexRepositoryProvider.overrideWithValue(repo),
          pokedexSfxServiceProvider.overrideWithValue(sfxService),
          dexterLiveServiceProvider.overrideWith(
            (ref) {
              final s = GeminiDexterLiveService(
                ref: ref,
                socketConnector: (_) => transport,
                audioBridge: drainBridge,
                playbackDrainGrace: const Duration(milliseconds: 250),
              );
              ref.onDispose(s.dispose);
              return s;
            },
          ),
        ],
      );
      addTearDown(drainContainer.dispose);

      final testService = drainContainer.read(dexterLiveServiceProvider)
          as GeminiDexterLiveService;
      await testService.connect(wsUri);

      transport.emitServerJson({
        'type': 'audio',
        'data': base64Encode(_constantPcm16(12000, sampleCount: 64)),
      });
      transport.emitServerJson({'type': 'turn_complete'});
      await pumpEventQueue();

      // Still speaking until hardware buffer drains
      expect(
        drainContainer.read(dexterVoiceStateProvider).isPlayingAudio,
        isTrue,
      );

      drainBridge.emitPlaybackDrained();
      await pumpEventQueue();

      expect(
        drainContainer.read(dexterVoiceStateProvider).isPlayingAudio,
        isFalse,
      );
      expect(drainContainer.read(dexterVoiceAmplitudeProvider), 0.0);
    });
  });
}

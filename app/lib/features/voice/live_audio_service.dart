import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_pcm_sound/flutter_pcm_sound.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../../core/providers/app_providers.dart';
import '../../core/theme/pokedex_theme.dart';
import '../../data/repositories/pokedex_repository.dart';

/// Sample rate (Hz) expected by the Gemini Live backend for mic audio input.
const int kDexterInputSampleRate = 16000;

/// Sample rate (Hz) emitted by Gemini Live for Dexter's spoken PCM output.
const int kDexterOutputSampleRate = 24000;

/// Mono channel count used for both capture and playback.
const int kDexterAudioChannels = 1;

/// Default normalized RMS threshold above which incoming user speech barges in
/// and immediately flushes Dexter's active playback.
const double kDefaultBargeInRmsThreshold = 0.08;

/// Computes normalized linear RMS amplitude (`0.0..1.0`) for little-endian
/// signed 16-bit PCM bytes.
double computePcm16Rms(Uint8List pcmBytes) {
  final sampleCount = pcmBytes.lengthInBytes ~/ 2;
  if (sampleCount == 0) return 0.0;

  final data = ByteData.sublistView(pcmBytes, 0, sampleCount * 2);
  var sumSquares = 0.0;
  for (var i = 0; i < sampleCount; i++) {
    final normalized = data.getInt16(i * 2, Endian.little) / 32768.0;
    sumSquares += normalized * normalized;
  }

  final rms = math.sqrt(sumSquares / sampleCount);
  if (rms.isNaN || rms.isInfinite) return 0.0;
  return rms.clamp(0.0, 1.0);
}

/// Maps PCM16 linear RMS (`0.0..1.0`) onto a perceptually responsive `0.0..1.0`
/// visual amplitude for pulsing the Pokédex top blue dome lens.
double computeVoiceVisualAmplitude(Uint8List pcmBytes) {
  final rms = computePcm16Rms(pcmBytes);
  if (rms <= 0.0) return 0.0;
  return math.pow(rms, 0.65).toDouble().clamp(0.0, 1.0);
}

/// Real-time voice output amplitude (`0.0..1.0`) for driving the top blue dome lens.
class DexterAmplitudeNotifier extends Notifier<double> {
  @override
  double build() => 0.0;

  void setAmplitude(double value) {
    final clamped = value.isNaN || value.isInfinite ? 0.0 : value.clamp(0.0, 1.0);
    if (state != clamped) {
      state = clamped;
    }
  }

  void reset() {
    if (state != 0.0) {
      state = 0.0;
    }
  }
}

final dexterVoiceAmplitudeProvider =
    NotifierProvider<DexterAmplitudeNotifier, double>(
  DexterAmplitudeNotifier.new,
);

/// Active Pokémon entry detail sub-tab controlled by UI or Dexter voice tools.
class DexterDetailTabNotifier extends Notifier<String> {
  static const List<String> validTabs = ['info', 'stats', 'moves', 'evo'];

  @override
  String build() => 'info';

  void selectTab(String tab) {
    final normalized = tab.trim().toLowerCase();
    if (!validTabs.contains(normalized)) return;
    if (state != normalized) {
      state = normalized;
    }
  }

  void nextTab() {
    final idx = validTabs.indexOf(state);
    state = validTabs[(idx + 1) % validTabs.length];
  }

  void previousTab() {
    final idx = validTabs.indexOf(state);
    state = validTabs[(idx - 1 + validTabs.length) % validTabs.length];
  }
}

final dexterDetailTabProvider =
    NotifierProvider<DexterDetailTabNotifier, String>(
  DexterDetailTabNotifier.new,
);

/// Alias for [dexterDetailTabProvider] for callers referencing the active detail tab.
final dexterActiveDetailTabProvider = dexterDetailTabProvider;

/// Abstracts a bidirectional WebSocket transport so voice tests run headless.
abstract interface class LiveSocketTransport {
  Stream<dynamic> get stream;
  Future<void> get ready;
  int? get closeCode;
  String? get closeReason;
  void sendText(String data);
  Future<void> close([int? closeCode, String? closeReason]);
}

typedef LiveSocketConnector = LiveSocketTransport Function(Uri uri);

/// Production [LiveSocketTransport] backed by [WebSocketChannel].
class WebSocketChannelTransport implements LiveSocketTransport {
  WebSocketChannelTransport(this._channel);

  factory WebSocketChannelTransport.connect(Uri uri) {
    return WebSocketChannelTransport(WebSocketChannel.connect(uri));
  }

  final WebSocketChannel _channel;

  @override
  Stream<dynamic> get stream => _channel.stream;

  @override
  Future<void> get ready => _channel.ready;

  @override
  int? get closeCode => _channel.closeCode;

  @override
  String? get closeReason => _channel.closeReason;

  @override
  void sendText(String data) {
    _channel.sink.add(data);
  }

  @override
  Future<void> close([int? closeCode, String? closeReason]) {
    return _channel.sink.close(closeCode, closeReason);
  }
}

/// Abstracts 16kHz PCM microphone capture and 24kHz PCM speaker playback
/// so unit tests can run without Android audio platform channels.
abstract interface class PcmAudioBridge {
  /// Whether this bridge emits [playbackDrainedStream] notifications when
  /// buffered speaker samples finish playing.
  bool get supportsDrainNotification;

  /// Emits when buffered speaker playback has drained (`remainingFrames == 0`).
  Stream<void> get playbackDrainedStream;

  Future<bool> hasMicPermission({bool request = true});

  Future<Stream<Uint8List>> startRecording({
    int sampleRate = kDexterInputSampleRate,
    int numChannels = kDexterAudioChannels,
  });

  Future<void> stopRecording();

  Future<void> setupPlayback({
    int sampleRate = kDexterOutputSampleRate,
    int channelCount = kDexterAudioChannels,
  });

  Future<void> feedPlayback(Uint8List pcmBytes);

  /// Immediately stops active playback and clears any queued PCM frames.
  Future<void> stopPlayback();

  Future<void> dispose();
}

/// Production [PcmAudioBridge] backed by `record` (16kHz PCM mic stream) and
/// `flutter_pcm_sound` (24kHz PCM speaker output).
class FlutterPcmAudioBridge implements PcmAudioBridge {
  AudioRecorder? _recorder;
  final StreamController<void> _drainedController =
      StreamController<void>.broadcast();

  bool _isPlaybackSetup = false;
  Future<void>? _setupInFlight;
  int _playbackSampleRate = kDexterOutputSampleRate;
  int _playbackChannelCount = kDexterAudioChannels;
  bool _disposed = false;

  AudioRecorder _ensureRecorder() {
    return _recorder ??= AudioRecorder();
  }

  @override
  bool get supportsDrainNotification => true;

  @override
  Stream<void> get playbackDrainedStream => _drainedController.stream;

  @override
  Future<bool> hasMicPermission({bool request = true}) async {
    if (_disposed) return false;
    return _ensureRecorder().hasPermission(request: request);
  }

  @override
  Future<Stream<Uint8List>> startRecording({
    int sampleRate = kDexterInputSampleRate,
    int numChannels = kDexterAudioChannels,
  }) async {
    if (_disposed) {
      throw StateError('FlutterPcmAudioBridge has been disposed.');
    }
    final recorder = _ensureRecorder();
    return recorder.startStream(
      RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: sampleRate,
        numChannels: numChannels,
        autoGain: true,
        echoCancel: true,
        noiseSuppress: true,
      ),
    );
  }

  @override
  Future<void> stopRecording() async {
    final recorder = _recorder;
    if (recorder == null) return;
    try {
      await recorder.stop();
    } catch (e) {
      debugPrint('FlutterPcmAudioBridge.stopRecording warning: $e');
    }
  }

  @override
  Future<void> setupPlayback({
    int sampleRate = kDexterOutputSampleRate,
    int channelCount = kDexterAudioChannels,
  }) async {
    if (_disposed) return;
    _playbackSampleRate = sampleRate;
    _playbackChannelCount = channelCount;

    if (_isPlaybackSetup) return;
    if (_setupInFlight != null) {
      await _setupInFlight;
      return;
    }

    final future = _performSetup(sampleRate, channelCount);
    _setupInFlight = future;
    try {
      await future;
    } finally {
      if (identical(_setupInFlight, future)) {
        _setupInFlight = null;
      }
    }
  }

  Future<void> _performSetup(int sampleRate, int channelCount) async {
    await FlutterPcmSound.setLogLevel(LogLevel.error);
    FlutterPcmSound.setFeedCallback((int remainingFrames) {
      if (remainingFrames == 0 && !_drainedController.isClosed) {
        _drainedController.add(null);
      }
    });
    await FlutterPcmSound.setup(
      sampleRate: sampleRate,
      channelCount: channelCount,
    );
    await FlutterPcmSound.setFeedThreshold(math.max(1, sampleRate ~/ 10));
    _isPlaybackSetup = true;
  }

  @override
  Future<void> feedPlayback(Uint8List pcmBytes) async {
    if (_disposed) return;
    final evenLen = pcmBytes.lengthInBytes & ~1;
    if (evenLen == 0) return;

    if (!_isPlaybackSetup) {
      await setupPlayback(
        sampleRate: _playbackSampleRate,
        channelCount: _playbackChannelCount,
      );
    }
    if (_disposed || !_isPlaybackSetup) return;

    // FlutterPcmSound.feed reads buffer.bytes.buffer.asUint8List(), so guarantee
    // the ByteData spans a tight 0-offset buffer matching evenLen exactly.
    final Uint8List tightBytes;
    if (pcmBytes.offsetInBytes == 0 &&
        pcmBytes.lengthInBytes == pcmBytes.buffer.lengthInBytes &&
        evenLen == pcmBytes.lengthInBytes) {
      tightBytes = pcmBytes;
    } else {
      tightBytes = Uint8List.fromList(pcmBytes.sublist(0, evenLen));
    }

    await FlutterPcmSound.feed(
      PcmArrayInt16(bytes: ByteData.view(tightBytes.buffer)),
    );
  }

  @override
  Future<void> stopPlayback() async {
    _setupInFlight = null;
    if (!_isPlaybackSetup) return;
    _isPlaybackSetup = false;
    FlutterPcmSound.setFeedCallback(null);
    try {
      await FlutterPcmSound.release();
    } catch (e) {
      debugPrint('FlutterPcmAudioBridge.stopPlayback warning: $e');
    }
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    await stopPlayback();
    final recorder = _recorder;
    _recorder = null;
    if (recorder != null) {
      try {
        await recorder.dispose();
      } catch (e) {
        debugPrint('FlutterPcmAudioBridge.dispose recorder warning: $e');
      }
    }
    if (!_drainedController.isClosed) {
      await _drainedController.close();
    }
  }
}

/// Live WebSocket + Dual-Mic + 24kHz PCM playback implementation of [DexterLiveService].
class GeminiDexterLiveService implements DexterLiveService {
  GeminiDexterLiveService({
    required this.ref,
    LiveSocketConnector? socketConnector,
    PcmAudioBridge? audioBridge,
    this.bargeInRmsThreshold = kDefaultBargeInRmsThreshold,
    this.autoReconnect = false,
    this.reconnectDelay = const Duration(seconds: 2),
    this.maxReconnectAttempts = 3,
    this.playbackDrainGrace = const Duration(milliseconds: 900),
  })  : _socketConnector =
            socketConnector ?? WebSocketChannelTransport.connect,
        _audioBridge = audioBridge ?? FlutterPcmAudioBridge();

  final Ref ref;
  final LiveSocketConnector _socketConnector;
  final PcmAudioBridge _audioBridge;

  /// Normalized mic RMS threshold (`0.0..1.0`) required to interrupt Dexter.
  final double bargeInRmsThreshold;

  /// Whether unexpected socket drops automatically attempt bounded reconnects.
  final bool autoReconnect;
  final Duration reconnectDelay;
  final int maxReconnectAttempts;

  /// Fallback timeout after `turn_complete` if a drain-tracking bridge doesn't
  /// emit `remainingFrames == 0`.
  final Duration playbackDrainGrace;

  final StreamController<DexterUiActionEvent> _uiActionController =
      StreamController<DexterUiActionEvent>.broadcast();

  LiveSocketTransport? _transport;
  StreamSubscription<dynamic>? _socketSub;
  StreamSubscription<Uint8List>? _micSub;
  StreamSubscription<void>? _drainSub;
  Timer? _reconnectTimer;
  Timer? _drainFallbackTimer;

  Uri? _activeUri;
  int _connectionGeneration = 0;
  int _micGeneration = 0;
  int _reconnectAttempts = 0;
  int _transcriptSeq = 0;

  bool _disposed = false;
  bool _intentionalDisconnect = false;
  bool _isSocketReady = false;
  bool _isMicActive = false;
  bool _startingMic = false;
  bool _isPlayingAudio = false;
  bool _serverTurnActive = false;
  bool _hasBufferedPlayback = false;
  bool _bargeInPending = false;

  String? _activeUserTranscriptId;
  String _activeUserBuffer = '';
  String? _activeAssistantTranscriptId;
  String _activeAssistantBuffer = '';

  /// Broadcast stream of parsed `tool_action` UI events from Dexter.
  Stream<DexterUiActionEvent> get uiActions => _uiActionController.stream;

  /// Whether the WebSocket transport is currently open and ready.
  bool get isSocketConnected => _transport != null && _isSocketReady;

  /// Whether microphone streaming (duplex or PTT) is currently active.
  bool get isMicActive => _isMicActive;

  /// Resolves the configured `/ws/live` endpoint from [PokedexSettings].
  Uri resolveConfiguredLiveUri() {
    final settings = ref.read(pokedexSettingsProvider).value;
    if (settings != null) {
      return settings.liveWebSocketUri;
    }
    final backendUrl = ref.read(backendUrlProvider);
    return PokedexSettings(backendUrl: backendUrl).liveWebSocketUri;
  }

  /// Connects using the current [PokedexSettings.liveWebSocketUri].
  Future<void> connectToConfiguredBackend() {
    return connect(resolveConfiguredLiveUri());
  }

  @override
  Future<void> connect(Uri wsUri) async {
    if (_disposed) return;

    if (_transport != null && _isSocketReady && _activeUri == wsUri) {
      return;
    }

    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _intentionalDisconnect = false;
    _activeUri = wsUri;

    final gen = ++_connectionGeneration;
    await _teardownSocket();
    if (_disposed || gen != _connectionGeneration) return;

    ref
        .read(dexterVoiceStateProvider.notifier)
        .setConnectionState(DexterConnectionState.connecting);

    LiveSocketTransport transport;
    try {
      transport = _socketConnector(wsUri);
    } catch (e) {
      if (_disposed || gen != _connectionGeneration) return;
      _handleConnectionFailure('Failed to open live socket: $e', gen);
      return;
    }

    _transport = transport;
    _isSocketReady = false;

    _drainSub ??= _audioBridge.playbackDrainedStream.listen((_) {
      _handlePlaybackDrained();
    });

    _socketSub = transport.stream.listen(
      (dynamic message) {
        if (_disposed || gen != _connectionGeneration) return;
        _handleInboundFrame(message);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (_disposed || gen != _connectionGeneration) return;
        _handleSocketError('Live socket error: $error', gen);
      },
      onDone: () {
        if (_disposed || gen != _connectionGeneration) return;
        _handleSocketDone(gen);
      },
      cancelOnError: false,
    );

    try {
      await transport.ready;
    } catch (e) {
      if (_disposed || gen != _connectionGeneration) return;
      await _teardownSocket();
      _handleConnectionFailure('Could not connect to Dexter relay: $e', gen);
      return;
    }

    if (_disposed || gen != _connectionGeneration) {
      await _teardownSocket();
      return;
    }

    _isSocketReady = true;
    _reconnectAttempts = 0;

    final nextState = _isPlayingAudio
        ? DexterConnectionState.speaking
        : _isMicActive
            ? DexterConnectionState.listening
            : DexterConnectionState.connected;
    ref.read(dexterVoiceStateProvider.notifier).setConnectionState(nextState);
  }

  /// Reconnects to the last connected URI (or [PokedexSettings.liveWebSocketUri]).
  Future<void> reconnect() async {
    if (_disposed) return;
    final target = _activeUri ?? resolveConfiguredLiveUri();
    await connect(target);
  }

  @override
  Future<void> disconnect() async {
    if (_disposed) return;
    _intentionalDisconnect = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAttempts = 0;
    _connectionGeneration++;

    await stopMicStream();
    await _stopAudioPlayback(resetState: false);
    await _teardownSocket();

    if (_disposed) return;
    _finalizeOpenTranscripts();
    final notifier = ref.read(dexterVoiceStateProvider.notifier);
    notifier.setMicActive(false);
    notifier.setPlayingAudio(false);
    notifier.setConnectionState(DexterConnectionState.disconnected);
    ref.read(dexterVoiceAmplitudeProvider.notifier).reset();
  }

  @override
  Future<void> startMicStream() async {
    if (_disposed || _isMicActive || _startingMic) return;
    _startingMic = true;

    try {
      if (!isSocketConnected) {
        await connect(_activeUri ?? resolveConfiguredLiveUri());
        if (_disposed || !isSocketConnected) return;
      }

      bool granted;
      try {
        granted = await _audioBridge.hasMicPermission(request: true);
      } catch (e) {
        if (!_disposed) {
          ref
              .read(dexterVoiceStateProvider.notifier)
              .setError('Microphone permission check failed: $e');
        }
        return;
      }
      if (_disposed) return;

      if (!granted) {
        ref
            .read(dexterVoiceStateProvider.notifier)
            .setError('Microphone permission denied.');
        return;
      }

      final micGen = ++_micGeneration;
      Stream<Uint8List> micStream;
      try {
        micStream = await _audioBridge.startRecording(
          sampleRate: kDexterInputSampleRate,
          numChannels: kDexterAudioChannels,
        );
      } catch (e) {
        if (!_disposed) {
          ref
              .read(dexterVoiceStateProvider.notifier)
              .setError('Unable to start microphone stream: $e');
        }
        return;
      }

      if (_disposed || micGen != _micGeneration) {
        await _audioBridge.stopRecording();
        return;
      }

      _isMicActive = true;
      final voiceNotifier = ref.read(dexterVoiceStateProvider.notifier);
      voiceNotifier.setMicActive(true);
      if (!_isPlayingAudio) {
        voiceNotifier.setConnectionState(DexterConnectionState.listening);
      }

      _micSub = micStream.listen(
        (Uint8List pcmBytes) {
          if (_disposed || micGen != _micGeneration) return;
          _handleMicChunk(pcmBytes);
        },
        onError: (Object error, StackTrace stackTrace) {
          if (_disposed || micGen != _micGeneration) return;
          _isMicActive = false;
          ref
              .read(dexterVoiceStateProvider.notifier)
              .setError('Microphone stream error: $error');
        },
        onDone: () {
          if (_disposed || micGen != _micGeneration) return;
          _isMicActive = false;
          final notifier = ref.read(dexterVoiceStateProvider.notifier);
          notifier.setMicActive(false);
          if (isSocketConnected && !_isPlayingAudio) {
            notifier.setConnectionState(DexterConnectionState.connected);
          }
        },
        cancelOnError: false,
      );
    } finally {
      _startingMic = false;
    }
  }

  @override
  Future<void> stopMicStream() async {
    _micGeneration++;
    final sub = _micSub;
    _micSub = null;
    if (sub != null) {
      await sub.cancel();
    }

    if (_isMicActive) {
      _isMicActive = false;
      await _audioBridge.stopRecording();
    }

    if (_disposed) return;
    final notifier = ref.read(dexterVoiceStateProvider.notifier);
    notifier.setMicActive(false);
    if (isSocketConnected && !_isPlayingAudio) {
      notifier.setConnectionState(DexterConnectionState.connected);
    }
  }

  /// Toggles continuous Live Duplex microphone streaming on or off.
  Future<void> toggleDuplexMic() async {
    if (_disposed) return;
    if (_isMicActive) {
      await stopMicStream();
    } else {
      await startMicStream();
    }
  }

  /// Starts Push-to-Talk microphone capture, interrupting any active Dexter
  /// audio output immediately so the Trainer can speak.
  Future<void> startPushToTalk() async {
    if (_disposed) return;
    if (_isPlayingAudio) {
      await _interruptPlaybackForUserSpeech();
    }
    await startMicStream();
  }

  /// Stops Push-to-Talk microphone capture and sends `{"type": "end_turn"}`.
  Future<void> stopPushToTalk() async {
    if (_disposed) return;
    await stopMicStream();
    await endTurn();
  }

  @override
  Future<void> sendVideoFrame(Uint8List jpegBytes) async {
    if (_disposed || jpegBytes.isEmpty || !isSocketConnected) return;
    _sendJson({
      'type': 'video_frame',
      'data': base64Encode(jpegBytes),
      'mime_type': 'image/jpeg',
    });
  }

  @override
  Future<void> sendScanEvent(VisionDetection detection) async {
    if (_disposed || !isSocketConnected) return;

    if (detection.isValidGen1) {
      ref
          .read(dexterVoiceStateProvider.notifier)
          .setActivePokemon(detection.pokemonId);
    }

    final sourceLabel = switch (detection.source) {
      VisionSource.cactusMirage => 'cactus_mirage',
      VisionSource.geminiVision => 'gemini_vision',
    };

    _sendJson({
      'type': 'scan_event',
      'pokemon_id': detection.pokemonId,
      'name': detection.name,
      'confidence': detection.confidence,
      'visual_medium': detection.visualMedium,
      'source': sourceLabel,
      if (detection.box2d != null) 'box_2d': detection.box2d,
      'auto_respond': true,
    });
  }

  @override
  Future<void> sendTextPrompt(String text) async {
    if (_disposed) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty || !isSocketConnected) return;

    if (_isPlayingAudio) {
      await _interruptPlaybackForUserSpeech();
    }

    _finalizeUserTranscript();
    ref.read(dexterVoiceStateProvider.notifier).addTranscript(
          DexterTranscriptEntry(
            id: 'user-${++_transcriptSeq}',
            speaker: 'user',
            text: trimmed,
            timestamp: DateTime.now().toUtc(),
            isPartial: false,
          ),
        );

    _sendJson({
      'type': 'text',
      'text': trimmed,
      'end_turn': true,
    });
  }

  @override
  Future<void> endTurn() async {
    if (_disposed || !isSocketConnected) return;
    _sendJson({'type': 'end_turn'});
  }

  @override
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _intentionalDisconnect = true;
    _connectionGeneration++;
    _micGeneration++;

    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _drainFallbackTimer?.cancel();
    _drainFallbackTimer = null;

    await _micSub?.cancel();
    _micSub = null;
    await _drainSub?.cancel();
    _drainSub = null;
    await _teardownSocket();
    await _audioBridge.dispose();

    if (!_uiActionController.isClosed) {
      await _uiActionController.close();
    }
  }

  void _handleMicChunk(Uint8List pcmBytes) {
    if (_disposed || pcmBytes.isEmpty) return;

    if (_isPlayingAudio && !_bargeInPending) {
      final micRms = computePcm16Rms(pcmBytes);
      if (micRms >= bargeInRmsThreshold) {
        _bargeInPending = true;
        unawaited(_interruptPlaybackForUserSpeech());
      }
    }

    if (isSocketConnected) {
      _sendJson({
        'type': 'audio',
        'data': base64Encode(pcmBytes),
        'mime_type': 'audio/pcm;rate=$kDexterInputSampleRate',
      });
    }
  }

  Future<void> _interruptPlaybackForUserSpeech() async {
    try {
      await _stopAudioPlayback(resetState: true);
    } finally {
      _bargeInPending = false;
    }
  }

  void _handleInboundFrame(dynamic rawMessage) {
    if (rawMessage is! String) return;

    Map<String, dynamic> payload;
    try {
      final decoded = jsonDecode(rawMessage);
      if (decoded is! Map) return;
      payload = Map<String, dynamic>.from(decoded);
    } catch (e) {
      debugPrint('GeminiDexterLiveService ignored malformed frame: $e');
      return;
    }

    final eventType = (payload['type'] ?? '').toString().trim();
    switch (eventType) {
      case 'setup_complete':
        final nextState = _isPlayingAudio
            ? DexterConnectionState.speaking
            : _isMicActive
                ? DexterConnectionState.listening
                : DexterConnectionState.connected;
        ref.read(dexterVoiceStateProvider.notifier).setConnectionState(nextState);
      case 'audio':
        _handleInboundAudio(payload);
      case 'transcript':
        _handleInboundTranscript(payload);
      case 'tool_action':
        unawaited(_handleInboundToolAction(payload));
      case 'turn_complete':
        _handleTurnComplete();
      case 'interrupted':
        unawaited(_handleServerInterrupted());
      case 'error':
        _handleServerError(payload);
      default:
        break;
    }
  }

  void _handleInboundAudio(Map<String, dynamic> payload) {
    final rawData = payload['data'];
    if (rawData is! String || rawData.isEmpty) return;

    Uint8List pcmBytes;
    try {
      pcmBytes = base64Decode(rawData);
    } catch (e) {
      debugPrint('GeminiDexterLiveService invalid inbound audio base64: $e');
      return;
    }
    if (pcmBytes.isEmpty) return;

    _serverTurnActive = true;
    _hasBufferedPlayback = true;
    _drainFallbackTimer?.cancel();
    _drainFallbackTimer = null;

    _isPlayingAudio = true;
    final notifier = ref.read(dexterVoiceStateProvider.notifier);
    notifier.setPlayingAudio(true);
    notifier.setConnectionState(DexterConnectionState.speaking);

    final visualAmp = computeVoiceVisualAmplitude(pcmBytes);
    ref.read(dexterVoiceAmplitudeProvider.notifier).setAmplitude(visualAmp);

    unawaited(_feedAudioSafe(pcmBytes));
  }

  Future<void> _feedAudioSafe(Uint8List pcmBytes) async {
    try {
      await _audioBridge.feedPlayback(pcmBytes);
    } catch (e) {
      debugPrint('GeminiDexterLiveService audio playback feed warning: $e');
    }
  }

  void _handleInboundTranscript(Map<String, dynamic> payload) {
    final rawRole = (payload['role'] ?? 'assistant').toString().trim().toLowerCase();
    final speaker = rawRole == 'user' ? 'user' : 'assistant';
    final text = (payload['text'] ?? '').toString();
    final finished = payload['finished'] == true;
    if (text.isEmpty && !finished) return;

    final now = DateTime.now().toUtc();
    if (speaker == 'user') {
      _finalizeAssistantTranscript();
      final id = _activeUserTranscriptId ??= 'user-${++_transcriptSeq}';
      _activeUserBuffer = _mergeTranscriptText(_activeUserBuffer, text);
      if (_activeUserBuffer.isNotEmpty) {
        ref.read(dexterVoiceStateProvider.notifier).addTranscript(
              DexterTranscriptEntry(
                id: id,
                speaker: 'user',
                text: _activeUserBuffer,
                timestamp: now,
                isPartial: !finished,
              ),
            );
      }
      if (finished) {
        _activeUserTranscriptId = null;
        _activeUserBuffer = '';
      }
    } else {
      _finalizeUserTranscript();
      final id =
          _activeAssistantTranscriptId ??= 'assistant-${++_transcriptSeq}';
      _activeAssistantBuffer =
          _mergeTranscriptText(_activeAssistantBuffer, text);
      if (_activeAssistantBuffer.isNotEmpty) {
        ref.read(dexterVoiceStateProvider.notifier).addTranscript(
              DexterTranscriptEntry(
                id: id,
                speaker: 'assistant',
                text: _activeAssistantBuffer,
                timestamp: now,
                isPartial: !finished,
              ),
            );
      }
      if (finished) {
        _activeAssistantTranscriptId = null;
        _activeAssistantBuffer = '';
      }
    }
  }

  String _mergeTranscriptText(String current, String incoming) {
    if (incoming.isEmpty) return current;
    if (current.isEmpty) return incoming;
    if (incoming.length >= current.length && incoming.startsWith(current)) {
      return incoming;
    }
    return '$current$incoming';
  }

  Future<void> _handleInboundToolAction(Map<String, dynamic> payload) async {
    if (_disposed) return;

    final action = (payload['action'] ?? '').toString().trim();
    final rawArgs = payload['args'];
    final args = rawArgs is Map
        ? Map<String, dynamic>.from(rawArgs)
        : const <String, dynamic>{};

    final pokemonId = _parseKantoId(args['pokemon_id']);
    final status = args['state']?.toString();

    if (!_uiActionController.isClosed) {
      _uiActionController.add(
        DexterUiActionEvent(
          action: action,
          pokemonId: pokemonId,
          status: status,
          payload: args,
        ),
      );
    }

    switch (action) {
      case 'register_pokemon_state':
        if (pokemonId == null) return;
        final stateStr = (status ?? 'seen').trim().toLowerCase();
        final repo = ref.read(pokedexRepositoryProvider);
        if (stateStr == 'caught') {
          await repo.markCaught(pokemonId, source: 'gemini_live');
          if (_disposed) return;
          await ref.read(pokedexSfxServiceProvider).playRegister();
        } else {
          await repo.markSeen(pokemonId, source: 'gemini_live');
          if (_disposed) return;
          await ref.read(pokedexSfxServiceProvider).playLock();
        }
        if (_disposed) return;
        ref.read(dexterVoiceStateProvider.notifier).setActivePokemon(pokemonId);

      case 'navigate_pokedex_ui':
        final target = (args['target'] ?? '').toString().trim().toLowerCase();
        if (target == 'scanner') {
          ref
              .read(activePokedexTabProvider.notifier)
              .selectTab(PokedexShellTab.scanner);
        } else if (target == 'voice') {
          ref
              .read(activePokedexTabProvider.notifier)
              .selectTab(PokedexShellTab.voice);
        } else if (target == 'settings') {
          ref
              .read(activePokedexTabProvider.notifier)
              .selectTab(PokedexShellTab.settings);
        } else if (target == 'home' ||
            target == 'dex_list' ||
            target == 'entry_detail' ||
            target == 'cry_player') {
          ref
              .read(activePokedexTabProvider.notifier)
              .selectTab(PokedexShellTab.dex);
        }

        if (pokemonId != null) {
          ref.read(selectedPokemonIdProvider.notifier).select(pokemonId);
          ref
              .read(dexterVoiceStateProvider.notifier)
              .setActivePokemon(pokemonId);
          if (target == 'cry_player') {
            await ref.read(pokedexSfxServiceProvider).playPokemonCry(pokemonId);
          }
        } else if (target == 'home' || target == 'dex_list') {
          ref.read(selectedPokemonIdProvider.notifier).clear();
        }

        final filterType = args['filter_type']?.toString();
        if (filterType != null && filterType.trim().isNotEmpty) {
          final normalized = _normalizeGen1Type(filterType);
          if (normalized != null) {
            ref.read(pokedexTypeFilterProvider.notifier).setType(normalized);
          } else if (filterType.trim().toLowerCase() == 'all' ||
              filterType.trim().toLowerCase() == 'clear') {
            ref.read(pokedexTypeFilterProvider.notifier).setType(null);
          }
        }

        final detailTab = (args['detail_tab'] ?? args['tab'])?.toString();
        if (detailTab != null && detailTab.trim().isNotEmpty) {
          ref.read(dexterDetailTabProvider.notifier).selectTab(detailTab);
        }

      case 'play_pokemon_cry':
        if (pokemonId == null) return;
        ref.read(dexterVoiceStateProvider.notifier).setActivePokemon(pokemonId);
        await ref.read(pokedexSfxServiceProvider).playPokemonCry(pokemonId);

      default:
        break;
    }
  }

  void _handleTurnComplete() {
    if (_disposed) return;
    _serverTurnActive = false;
    _finalizeOpenTranscripts();

    if (!_audioBridge.supportsDrainNotification || !_hasBufferedPlayback) {
      _finishPlaybackTurn();
      return;
    }

    _drainFallbackTimer?.cancel();
    _drainFallbackTimer = Timer(playbackDrainGrace, () {
      if (_disposed || _serverTurnActive) return;
      _handlePlaybackDrained();
    });
  }

  void _handlePlaybackDrained() {
    if (_disposed) return;
    _hasBufferedPlayback = false;
    _drainFallbackTimer?.cancel();
    _drainFallbackTimer = null;

    if (!_serverTurnActive) {
      _finishPlaybackTurn();
    } else {
      ref.read(dexterVoiceAmplitudeProvider.notifier).reset();
    }
  }

  void _finishPlaybackTurn() {
    if (_disposed) return;
    _isPlayingAudio = false;
    _hasBufferedPlayback = false;
    _drainFallbackTimer?.cancel();
    _drainFallbackTimer = null;

    ref.read(dexterVoiceAmplitudeProvider.notifier).reset();
    final notifier = ref.read(dexterVoiceStateProvider.notifier);
    notifier.setPlayingAudio(false);
    if (isSocketConnected) {
      notifier.setConnectionState(
        _isMicActive
            ? DexterConnectionState.listening
            : DexterConnectionState.connected,
      );
    }
  }

  Future<void> _handleServerInterrupted() async {
    _finalizeAssistantTranscript();
    await _stopAudioPlayback(resetState: true);
  }

  Future<void> _stopAudioPlayback({required bool resetState}) async {
    _serverTurnActive = false;
    _hasBufferedPlayback = false;
    _isPlayingAudio = false;
    _drainFallbackTimer?.cancel();
    _drainFallbackTimer = null;

    try {
      await _audioBridge.stopPlayback();
    } catch (e) {
      debugPrint('GeminiDexterLiveService stopPlayback warning: $e');
    }

    if (_disposed || !resetState) return;
    ref.read(dexterVoiceAmplitudeProvider.notifier).reset();
    final notifier = ref.read(dexterVoiceStateProvider.notifier);
    notifier.setPlayingAudio(false);
    if (isSocketConnected) {
      notifier.setConnectionState(
        _isMicActive
            ? DexterConnectionState.listening
            : DexterConnectionState.connected,
      );
    }
  }

  void _handleServerError(Map<String, dynamic> payload) {
    final code = (payload['code'] ?? '').toString().trim();
    final message =
        (payload['message'] ?? 'Dexter relay reported an error.').toString();
    if (code == 'missing_api_key' || code == 'live_upstream_error') {
      unawaited(stopMicStream());
      unawaited(_stopAudioPlayback(resetState: false));
      if (!_disposed) {
        ref.read(dexterVoiceAmplitudeProvider.notifier).reset();
        final notifier = ref.read(dexterVoiceStateProvider.notifier);
        notifier.setPlayingAudio(false);
        notifier.setError(message);
      }
      return;
    }
    debugPrint('GeminiDexterLiveService relay error [$code]: $message');
  }

  void _handleConnectionFailure(String message, int generation) {
    if (_disposed || generation != _connectionGeneration) return;
    _isSocketReady = false;
    ref.read(dexterVoiceAmplitudeProvider.notifier).reset();
    final notifier = ref.read(dexterVoiceStateProvider.notifier);
    notifier.setPlayingAudio(false);
    notifier.setError(message);
    _scheduleReconnectIfNeeded(generation);
  }

  void _handleSocketError(String message, int generation) {
    if (_disposed || generation != _connectionGeneration) return;
    _isSocketReady = false;
    unawaited(stopMicStream());
    unawaited(_stopAudioPlayback(resetState: false));
    _finalizeOpenTranscripts();

    ref.read(dexterVoiceAmplitudeProvider.notifier).reset();
    final notifier = ref.read(dexterVoiceStateProvider.notifier);
    notifier.setPlayingAudio(false);
    notifier.setError(message);
    _scheduleReconnectIfNeeded(generation);
  }

  void _handleSocketDone(int generation) {
    if (_disposed || generation != _connectionGeneration) return;
    final closeCode = _transport?.closeCode;
    final closeReason = _transport?.closeReason;
    _transport = null;
    _socketSub = null;
    _isSocketReady = false;

    unawaited(stopMicStream());
    unawaited(_stopAudioPlayback(resetState: false));
    _finalizeOpenTranscripts();

    if (_disposed) return;
    ref.read(dexterVoiceAmplitudeProvider.notifier).reset();
    final notifier = ref.read(dexterVoiceStateProvider.notifier);
    notifier.setPlayingAudio(false);

    if (_intentionalDisconnect) {
      notifier.setConnectionState(DexterConnectionState.disconnected);
      return;
    }

    final current = ref.read(dexterVoiceStateProvider);
    if (current.connectionState == DexterConnectionState.error) {
      _scheduleReconnectIfNeeded(generation);
      return;
    }

    if (closeCode != null && closeCode != 1000 && closeCode != 1001) {
      final suffix =
          closeReason != null && closeReason.isNotEmpty ? ' ($closeReason)' : '';
      notifier.setError('Live connection closed [$closeCode]$suffix');
      _scheduleReconnectIfNeeded(generation);
    } else {
      notifier.setConnectionState(DexterConnectionState.disconnected);
      _scheduleReconnectIfNeeded(generation);
    }
  }

  void _scheduleReconnectIfNeeded(int generation) {
    if (!autoReconnect ||
        _disposed ||
        _intentionalDisconnect ||
        _activeUri == null ||
        generation != _connectionGeneration ||
        _reconnectAttempts >= maxReconnectAttempts) {
      return;
    }

    _reconnectTimer?.cancel();
    final attempt = ++_reconnectAttempts;
    final delay = reconnectDelay * attempt;
    _reconnectTimer = Timer(delay, () {
      if (_disposed ||
          _intentionalDisconnect ||
          _activeUri == null ||
          generation != _connectionGeneration) {
        return;
      }
      unawaited(connect(_activeUri!));
    });
  }

  Future<void> _teardownSocket() async {
    final sub = _socketSub;
    _socketSub = null;
    if (sub != null) {
      await sub.cancel();
    }

    final transport = _transport;
    _transport = null;
    _isSocketReady = false;
    if (transport != null) {
      try {
        await transport.close();
      } catch (e) {
        debugPrint('GeminiDexterLiveService socket close warning: $e');
      }
    }
  }

  void _sendJson(Map<String, dynamic> payload) {
    final transport = _transport;
    if (transport == null || !_isSocketReady) return;
    try {
      transport.sendText(jsonEncode(payload));
    } catch (e) {
      if (!_disposed) {
        _handleSocketError('Failed to send live payload: $e', _connectionGeneration);
      }
    }
  }

  void _finalizeOpenTranscripts() {
    _finalizeUserTranscript();
    _finalizeAssistantTranscript();
  }

  void _finalizeUserTranscript() {
    final id = _activeUserTranscriptId;
    if (id != null && _activeUserBuffer.isNotEmpty && !_disposed) {
      ref.read(dexterVoiceStateProvider.notifier).addTranscript(
            DexterTranscriptEntry(
              id: id,
              speaker: 'user',
              text: _activeUserBuffer,
              timestamp: DateTime.now().toUtc(),
              isPartial: false,
            ),
          );
    }
    _activeUserTranscriptId = null;
    _activeUserBuffer = '';
  }

  void _finalizeAssistantTranscript() {
    final id = _activeAssistantTranscriptId;
    if (id != null && _activeAssistantBuffer.isNotEmpty && !_disposed) {
      ref.read(dexterVoiceStateProvider.notifier).addTranscript(
            DexterTranscriptEntry(
              id: id,
              speaker: 'assistant',
              text: _activeAssistantBuffer,
              timestamp: DateTime.now().toUtc(),
              isPartial: false,
            ),
          );
    }
    _activeAssistantTranscriptId = null;
    _activeAssistantBuffer = '';
  }

  static int? _parseKantoId(dynamic rawId) {
    if (rawId is bool || rawId == null) return null;
    int? parsed;
    if (rawId is int) {
      parsed = rawId;
    } else if (rawId is num && rawId == rawId.roundToDouble()) {
      parsed = rawId.toInt();
    } else if (rawId is String) {
      parsed = int.tryParse(rawId.trim());
    }
    if (parsed == null || parsed < 1 || parsed > 151) return null;
    return parsed;
  }

  static String? _normalizeGen1Type(String raw) {
    final needle = raw.trim().toLowerCase();
    for (final gen1Type in PokedexColors.gen1Types) {
      if (gen1Type.toLowerCase() == needle) {
        return gen1Type;
      }
    }
    return null;
  }
}

/// Factory wired into `dexterLiveServiceProvider.overrideWith(createDexterLiveService)`
/// in `main.dart`.
DexterLiveService createDexterLiveService(Ref ref) {
  final service = GeminiDexterLiveService(ref: ref);
  ref.onDispose(service.dispose);
  return service;
}

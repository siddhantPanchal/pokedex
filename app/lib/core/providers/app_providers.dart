import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/pokedex_database.dart';
import '../../data/models/pokemon_model.dart';
import '../../data/repositories/pokedex_repository.dart';
import '../audio/pokedex_sfx_service.dart';

// -----------------------------------------------------------------------------
// Core Singletons & Persistence
// -----------------------------------------------------------------------------

/// Provides the local Drift SQLite database instance.
final pokedexDatabaseProvider = Provider<PokedexDatabase>((ref) {
  final db = PokedexDatabase();
  ref.onDispose(db.close);
  return db;
});

/// Provides the central Kanto catalog + Drift + settings repository.
final pokedexRepositoryProvider = Provider<PokedexRepository>((ref) {
  final db = ref.watch(pokedexDatabaseProvider);
  return PokedexRepository(database: db);
});

/// Provides the 8-bit UI SFX & Pokémon cry player, synced to sound settings.
final pokedexSfxServiceProvider = Provider<PokedexSfxService>((ref) {
  final soundEnabled = ref.watch(soundEnabledProvider);
  final service = PokedexSfxService(muted: !soundEnabled);
  ref.onDispose(service.dispose);
  return service;
});

// -----------------------------------------------------------------------------
// Settings & Mode Providers (Field vs Researcher, Official vs 1996 Pixel, URL)
// -----------------------------------------------------------------------------

class PokedexSettingsNotifier extends AsyncNotifier<PokedexSettings> {
  @override
  Future<PokedexSettings> build() async {
    return ref.read(pokedexRepositoryProvider).loadSettings();
  }

  Future<void> setFieldMode(bool enabled) async {
    final repo = ref.read(pokedexRepositoryProvider);
    final updated = await repo.setFieldMode(enabled);
    state = AsyncData(updated);
  }

  Future<void> toggleFieldMode() async {
    final repo = ref.read(pokedexRepositoryProvider);
    final updated = await repo.toggleFieldMode();
    state = AsyncData(updated);
  }

  Future<void> setSpriteMode(SpriteMode mode) async {
    final repo = ref.read(pokedexRepositoryProvider);
    final updated = await repo.setSpriteMode(mode);
    state = AsyncData(updated);
  }

  Future<void> toggleSpriteMode() async {
    final repo = ref.read(pokedexRepositoryProvider);
    final updated = await repo.toggleSpriteMode();
    state = AsyncData(updated);
  }

  Future<void> setBackendUrl(String url) async {
    final repo = ref.read(pokedexRepositoryProvider);
    final updated = await repo.setBackendUrl(url);
    state = AsyncData(updated);
  }

  Future<void> setSoundEnabled(bool enabled) async {
    final repo = ref.read(pokedexRepositoryProvider);
    final updated = await repo.setSoundEnabled(enabled);
    state = AsyncData(updated);
  }

  Future<void> refresh() async {
    state = const AsyncLoading();
    state = await AsyncValue.guard(
      () => ref.read(pokedexRepositoryProvider).loadSettings(),
    );
  }
}

final pokedexSettingsProvider =
    AsyncNotifierProvider<PokedexSettingsNotifier, PokedexSettings>(
  PokedexSettingsNotifier.new,
);

/// True when Field Mode is active (unseen entries appear as silhouettes).
final fieldModeProvider = Provider<bool>((ref) {
  return ref.watch(pokedexSettingsProvider).value?.fieldMode ?? true;
});

/// Active artwork mode (`official` vs `pixel` 1996 Red/Blue).
final spriteModeProvider = Provider<SpriteMode>((ref) {
  return ref.watch(pokedexSettingsProvider).value?.spriteMode ??
      SpriteMode.official;
});

/// Configured FastAPI backend base URL (defaults to `http://127.0.0.1:8000`).
final backendUrlProvider = Provider<String>((ref) {
  return ref.watch(pokedexSettingsProvider).value?.backendUrl ??
      kDefaultBackendUrl;
});

/// Whether 8-bit UI SFX and Pokémon cries are enabled.
final soundEnabledProvider = Provider<bool>((ref) {
  return ref.watch(pokedexSettingsProvider).value?.soundEnabled ?? true;
});

// -----------------------------------------------------------------------------
// Catalog, Progress & Search/Navigation Providers
// -----------------------------------------------------------------------------

/// Loads the static Kanto #001–#151 catalog from `assets/data/kanto_151.json`.
final kantoCatalogProvider = FutureProvider<List<PokemonModel>>((ref) {
  return ref.watch(pokedexRepositoryProvider).loadCatalog();
});

/// Reactive map of `pokemonId -> PokemonProgressRecord` backed by Drift.
final pokedexProgressMapProvider =
    StreamProvider<Map<int, PokemonProgressRecord>>((ref) {
  return ref.watch(pokedexRepositoryProvider).watchProgressMap();
});

/// Reactive combined list of all 151 Kanto entries with live seen/caught status.
final pokedexEntriesProvider = StreamProvider<List<PokemonEntry>>((ref) {
  return ref.watch(pokedexRepositoryProvider).watchEntries();
});

/// Reactive single-entry lookup for detail screens and scanner/voice cards.
final pokemonEntryProvider =
    StreamProvider.family<PokemonEntry?, int>((ref, pokemonId) async* {
  if (pokemonId < 1 || pokemonId > 151) {
    yield null;
    return;
  }
  final repo = ref.watch(pokedexRepositoryProvider);
  final pokemon = await repo.getPokemonById(pokemonId);
  if (pokemon == null) {
    yield null;
    return;
  }
  await for (final progress in repo.watchProgressFor(pokemonId)) {
    yield PokemonEntry(pokemon: pokemon, progress: progress);
  }
});

/// Reactive count of Seen Kanto Pokémon (`0..151`).
final seenCountProvider = StreamProvider<int>((ref) {
  return ref.watch(pokedexRepositoryProvider).watchSeenCount();
});

/// Reactive count of Caught Kanto Pokémon (`0..151`).
final caughtCountProvider = StreamProvider<int>((ref) {
  return ref.watch(pokedexRepositoryProvider).watchCaughtCount();
});

/// Top-level hardware shell tabs controlled by buttons or Dexter voice tool calls.
enum PokedexShellTab {
  dex,
  scanner,
  voice,
  settings,
}

class ActiveTabNotifier extends Notifier<PokedexShellTab> {
  @override
  PokedexShellTab build() => PokedexShellTab.dex;

  void selectTab(PokedexShellTab tab) => state = tab;
}

final activePokedexTabProvider =
    NotifierProvider<ActiveTabNotifier, PokedexShellTab>(
  ActiveTabNotifier.new,
);

class SelectedPokemonIdNotifier extends Notifier<int?> {
  @override
  int? build() => null;

  void select(int? pokemonId) {
    if (pokemonId != null && (pokemonId < 1 || pokemonId > 151)) return;
    state = pokemonId;
  }

  void clear() => state = null;
}

final selectedPokemonIdProvider =
    NotifierProvider<SelectedPokemonIdNotifier, int?>(
  SelectedPokemonIdNotifier.new,
);

class SearchQueryNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) => state = query;
  void clear() => state = '';
}

final pokedexSearchQueryProvider =
    NotifierProvider<SearchQueryNotifier, String>(
  SearchQueryNotifier.new,
);

class TypeFilterNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void setType(String? type) => state = type;
  void toggleType(String type) {
    state = state?.toLowerCase() == type.toLowerCase() ? null : type;
  }
}

final pokedexTypeFilterProvider =
    NotifierProvider<TypeFilterNotifier, String?>(
  TypeFilterNotifier.new,
);

/// Filtered Kanto entries respecting search query, type filter, and Field Mode masking.
final filteredPokedexEntriesProvider =
    Provider<AsyncValue<List<PokemonEntry>>>((ref) {
  final entriesAsync = ref.watch(pokedexEntriesProvider);
  final query = ref.watch(pokedexSearchQueryProvider).trim().toLowerCase();
  final typeFilter = ref.watch(pokedexTypeFilterProvider)?.trim().toLowerCase();
  final fieldMode = ref.watch(fieldModeProvider);

  return entriesAsync.whenData((entries) {
    return entries.where((entry) {
      final revealed = entry.isRevealed(fieldMode: fieldMode);
      if (typeFilter != null && typeFilter.isNotEmpty) {
        if (!revealed) return false;
        final hasType = entry.pokemon.types.any(
          (t) => t.toLowerCase() == typeFilter,
        );
        if (!hasType) return false;
      }

      if (query.isEmpty) return true;

      final idText = entry.id.toString();
      final padded = entry.pokemon.paddedId.toLowerCase();
      if (idText == query || padded.contains(query)) return true;

      if (!revealed) return false;
      return entry.pokemon.name.toLowerCase().contains(query) ||
          entry.pokemon.genus.toLowerCase().contains(query);
    }).toList(growable: false);
  });
});

// -----------------------------------------------------------------------------
// Vision / Scanner Feature Contracts (Wave 2 Scanner Worker)
// -----------------------------------------------------------------------------

enum VisionSource {
  cactusMirage,
  geminiVision,
}

/// Normalized detection result from on-device Cactus Mirage or backend Gemini Vision.
@immutable
class VisionDetection {
  const VisionDetection({
    required this.pokemonId,
    required this.name,
    required this.confidence,
    required this.source,
    this.box2d,
    this.visualMedium = 'unknown',
    this.timestamp,
  });

  final int pokemonId;
  final String name;
  final double confidence;
  final VisionSource source;

  /// Bounding box `[ymin, xmin, ymax, xmax]` normalized to `0..1000`.
  final List<int>? box2d;
  final String visualMedium;
  final DateTime? timestamp;

  bool get isValidGen1 => pokemonId >= 1 && pokemonId <= 151;
}

@immutable
class ScannerStatusState {
  const ScannerStatusState({
    this.isCameraReady = false,
    this.isScanning = false,
    this.isModelLoaded = false,
    this.activeDetection,
    this.statusMessage = 'STANDBY',
    this.lastError,
  });

  final bool isCameraReady;
  final bool isScanning;
  final bool isModelLoaded;
  final VisionDetection? activeDetection;
  final String statusMessage;
  final String? lastError;

  ScannerStatusState copyWith({
    bool? isCameraReady,
    bool? isScanning,
    bool? isModelLoaded,
    VisionDetection? activeDetection,
    bool clearDetection = false,
    String? statusMessage,
    String? lastError,
    bool clearError = false,
  }) {
    return ScannerStatusState(
      isCameraReady: isCameraReady ?? this.isCameraReady,
      isScanning: isScanning ?? this.isScanning,
      isModelLoaded: isModelLoaded ?? this.isModelLoaded,
      activeDetection:
          clearDetection ? null : (activeDetection ?? this.activeDetection),
      statusMessage: statusMessage ?? this.statusMessage,
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Service interface implemented by Wave 2 Scanner feature (Cactus Mirage + Gemini Vision).
abstract interface class VisionPipelineService {
  Future<void> initialize();
  Future<List<VisionDetection>> identifyFrame(
    Uint8List jpegBytes, {
    List<VisionDetection> mirageHints = const [],
  });
  Future<void> dispose();
}

class _UnboundVisionPipelineService implements VisionPipelineService {
  @override
  Future<void> initialize() async {}

  @override
  Future<List<VisionDetection>> identifyFrame(
    Uint8List jpegBytes, {
    List<VisionDetection> mirageHints = const [],
  }) async {
    return const [];
  }

  @override
  Future<void> dispose() async {}
}

/// Overridden by Wave 2 Scanner feature with the concrete Cactus Mirage + Gemini Vision pipeline.
final visionPipelineServiceProvider = Provider<VisionPipelineService>((ref) {
  final service = _UnboundVisionPipelineService();
  ref.onDispose(service.dispose);
  return service;
});

class ScannerStatusNotifier extends Notifier<ScannerStatusState> {
  @override
  ScannerStatusState build() => const ScannerStatusState();

  void setCameraReady(bool ready) {
    state = state.copyWith(isCameraReady: ready, clearError: true);
  }

  void setModelLoaded(bool loaded) {
    state = state.copyWith(isModelLoaded: loaded);
  }

  void setScanning(bool scanning, {String? statusMessage}) {
    state = state.copyWith(
      isScanning: scanning,
      statusMessage: statusMessage ?? (scanning ? 'SCANNING...' : 'STANDBY'),
      clearError: true,
    );
  }

  void setDetection(VisionDetection detection, {String? statusMessage}) {
    state = state.copyWith(
      isScanning: false,
      activeDetection: detection,
      statusMessage: statusMessage ?? 'LOCKED #${detection.pokemonId.toString().padLeft(3, '0')}',
      clearError: true,
    );
  }

  void clearDetection() {
    state = state.copyWith(clearDetection: true, statusMessage: 'STANDBY');
  }

  void setError(String message) {
    state = state.copyWith(
      isScanning: false,
      lastError: message,
      statusMessage: 'SCAN ERROR',
    );
  }
}

final scannerStatusProvider =
    NotifierProvider<ScannerStatusNotifier, ScannerStatusState>(
  ScannerStatusNotifier.new,
);

// -----------------------------------------------------------------------------
// Voice / Gemini Live ("Dexter") Contracts (Wave 2 Voice Worker)
// -----------------------------------------------------------------------------

enum DexterConnectionState {
  disconnected,
  connecting,
  connected,
  listening,
  speaking,
  error,
}

@immutable
class DexterTranscriptEntry {
  const DexterTranscriptEntry({
    required this.id,
    required this.speaker,
    required this.text,
    required this.timestamp,
    this.isPartial = false,
  });

  final String id;
  final String speaker;
  final String text;
  final DateTime timestamp;
  final bool isPartial;
}

@immutable
class DexterUiActionEvent {
  const DexterUiActionEvent({
    required this.action,
    this.pokemonId,
    this.status,
    this.payload = const {},
  });

  final String action;
  final int? pokemonId;
  final String? status;
  final Map<String, dynamic> payload;
}

@immutable
class DexterVoiceState {
  const DexterVoiceState({
    this.connectionState = DexterConnectionState.disconnected,
    this.isMicActive = false,
    this.isPlayingAudio = false,
    this.transcripts = const [],
    this.activePokemonId,
    this.lastError,
  });

  final DexterConnectionState connectionState;
  final bool isMicActive;
  final bool isPlayingAudio;
  final List<DexterTranscriptEntry> transcripts;
  final int? activePokemonId;
  final String? lastError;

  bool get isConnected =>
      connectionState == DexterConnectionState.connected ||
      connectionState == DexterConnectionState.listening ||
      connectionState == DexterConnectionState.speaking;

  DexterVoiceState copyWith({
    DexterConnectionState? connectionState,
    bool? isMicActive,
    bool? isPlayingAudio,
    List<DexterTranscriptEntry>? transcripts,
    int? activePokemonId,
    bool clearActivePokemon = false,
    String? lastError,
    bool clearError = false,
  }) {
    return DexterVoiceState(
      connectionState: connectionState ?? this.connectionState,
      isMicActive: isMicActive ?? this.isMicActive,
      isPlayingAudio: isPlayingAudio ?? this.isPlayingAudio,
      transcripts: transcripts ?? this.transcripts,
      activePokemonId:
          clearActivePokemon ? null : (activePokemonId ?? this.activePokemonId),
      lastError: clearError ? null : (lastError ?? this.lastError),
    );
  }
}

/// Service contract implemented by Wave 2 Voice worker (Gemini Live WS + 16k/24k PCM).
abstract interface class DexterLiveService {
  Future<void> connect(Uri wsUri);
  Future<void> disconnect();
  Future<void> startMicStream();
  Future<void> stopMicStream();
  Future<void> sendVideoFrame(Uint8List jpegBytes);
  Future<void> sendScanEvent(VisionDetection detection);
  Future<void> sendTextPrompt(String text);
  Future<void> endTurn();
  Future<void> dispose();
}

class _UnboundDexterLiveService implements DexterLiveService {
  @override
  Future<void> connect(Uri wsUri) async {}

  @override
  Future<void> disconnect() async {}

  @override
  Future<void> startMicStream() async {}

  @override
  Future<void> stopMicStream() async {}

  @override
  Future<void> sendVideoFrame(Uint8List jpegBytes) async {}

  @override
  Future<void> sendScanEvent(VisionDetection detection) async {}

  @override
  Future<void> sendTextPrompt(String text) async {}

  @override
  Future<void> endTurn() async {}

  @override
  Future<void> dispose() async {}
}

/// Overridden by Wave 2 Voice feature with the live WebSocket + PCM audio relay.
final dexterLiveServiceProvider = Provider<DexterLiveService>((ref) {
  final service = _UnboundDexterLiveService();
  ref.onDispose(service.dispose);
  return service;
});

class DexterVoiceStateNotifier extends Notifier<DexterVoiceState> {
  @override
  DexterVoiceState build() => const DexterVoiceState();

  void setConnectionState(DexterConnectionState connectionState) {
    state = state.copyWith(
      connectionState: connectionState,
      clearError: connectionState != DexterConnectionState.error,
    );
  }

  void setMicActive(bool active) {
    state = state.copyWith(isMicActive: active);
  }

  void setPlayingAudio(bool playing) {
    state = state.copyWith(isPlayingAudio: playing);
  }

  void setActivePokemon(int? pokemonId) {
    state = state.copyWith(
      activePokemonId: pokemonId,
      clearActivePokemon: pokemonId == null,
    );
  }

  void addTranscript(DexterTranscriptEntry entry) {
    final next = [...state.transcripts];
    final existingIdx = next.indexWhere((e) => e.id == entry.id);
    if (existingIdx >= 0) {
      next[existingIdx] = entry;
    } else {
      next.add(entry);
    }
    state = state.copyWith(transcripts: List.unmodifiable(next));
  }

  void clearTranscripts() {
    state = state.copyWith(transcripts: const []);
  }

  void setError(String message) {
    state = state.copyWith(
      connectionState: DexterConnectionState.error,
      isMicActive: false,
      lastError: message,
    );
  }
}

final dexterVoiceStateProvider =
    NotifierProvider<DexterVoiceStateNotifier, DexterVoiceState>(
  DexterVoiceStateNotifier.new,
);

// -----------------------------------------------------------------------------
// Derived Hardware LED Status
// -----------------------------------------------------------------------------

enum PokedexLedStatus {
  standby,
  ready,
  scanning,
  listening,
  speaking,
  alert,
}

final pokedexLedStatusProvider = Provider<PokedexLedStatus>((ref) {
  final scanner = ref.watch(scannerStatusProvider);
  final voice = ref.watch(dexterVoiceStateProvider);

  if (scanner.lastError != null ||
      voice.connectionState == DexterConnectionState.error) {
    return PokedexLedStatus.alert;
  }
  if (voice.isPlayingAudio ||
      voice.connectionState == DexterConnectionState.speaking) {
    return PokedexLedStatus.speaking;
  }
  if (voice.isMicActive ||
      voice.connectionState == DexterConnectionState.listening) {
    return PokedexLedStatus.listening;
  }
  if (scanner.isScanning) {
    return PokedexLedStatus.scanning;
  }
  if (voice.isConnected || scanner.isCameraReady) {
    return PokedexLedStatus.ready;
  }
  return PokedexLedStatus.standby;
});

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../db/pokedex_database.dart';
import '../models/pokemon_model.dart';

/// Default local FastAPI backend URL (use `adb reverse tcp:8000 tcp:8000` on USB devices).
const String kDefaultBackendUrl = 'http://127.0.0.1:8000';

/// Persisted user preferences for the Pokédex shell.
@immutable
class PokedexSettings {
  const PokedexSettings({
    this.fieldMode = true,
    this.spriteMode = SpriteMode.official,
    this.backendUrl = kDefaultBackendUrl,
    this.soundEnabled = true,
  });

  /// When `true` (Field Mode), unseen Pokémon appear as silhouettes / masked entries.
  /// When `false` (Researcher Mode), all 151 Kanto entries are unlocked for study.
  final bool fieldMode;

  /// Switches between official artwork and 1996 Red/Blue pixel sprites.
  final SpriteMode spriteMode;

  /// Base HTTP URL of the Gemini Live / Vision backend relay.
  final String backendUrl;

  /// Controls whether 8-bit UI SFX and Pokémon cries are audible.
  final bool soundEnabled;

  /// Normalized HTTP base URL without a trailing slash.
  String get normalizedBackendUrl => normalizeBackendUrl(backendUrl);

  /// Derives the WebSocket `/ws/live` endpoint URI from [backendUrl].
  Uri get liveWebSocketUri {
    final base = Uri.parse(normalizedBackendUrl);
    final wsScheme = base.scheme == 'https' ? 'wss' : 'ws';
    final cleanPath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return base.replace(
      scheme: wsScheme,
      path: '$cleanPath/ws/live',
    );
  }

  /// Derives the HTTP `/api/v1/vision/identify` endpoint URI from [backendUrl].
  Uri get visionIdentifyUri {
    final base = Uri.parse(normalizedBackendUrl);
    final cleanPath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    return base.replace(path: '$cleanPath/api/v1/vision/identify');
  }

  PokedexSettings copyWith({
    bool? fieldMode,
    SpriteMode? spriteMode,
    String? backendUrl,
    bool? soundEnabled,
  }) {
    return PokedexSettings(
      fieldMode: fieldMode ?? this.fieldMode,
      spriteMode: spriteMode ?? this.spriteMode,
      backendUrl: backendUrl != null
          ? normalizeBackendUrl(backendUrl)
          : this.backendUrl,
      soundEnabled: soundEnabled ?? this.soundEnabled,
    );
  }

  static String normalizeBackendUrl(String raw) {
    var trimmed = raw.trim();
    if (trimmed.isEmpty) return kDefaultBackendUrl;
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      trimmed = 'http://$trimmed';
    }
    while (trimmed.endsWith('/') && trimmed.length > 'http://x'.length) {
      trimmed = trimmed.substring(0, trimmed.length - 1);
    }
    return trimmed;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PokedexSettings &&
            fieldMode == other.fieldMode &&
            spriteMode == other.spriteMode &&
            backendUrl == other.backendUrl &&
            soundEnabled == other.soundEnabled;
  }

  @override
  int get hashCode =>
      Object.hash(fieldMode, spriteMode, backendUrl, soundEnabled);
}

/// Coordinates Kanto #001–#151 catalog loading, Drift progress persistence,
/// and SharedPreferences-backed Field/Researcher, Sprite, and Backend URL settings.
class PokedexRepository {
  PokedexRepository({
    required this.database,
    AssetBundle? assetBundle,
    Future<SharedPreferences> Function()? preferencesLoader,
    List<PokemonModel>? seedCatalog,
  })  : _assetBundle = assetBundle ?? rootBundle,
        _preferencesLoader =
            preferencesLoader ?? SharedPreferences.getInstance,
        _cachedCatalog = seedCatalog == null
            ? null
            : List.unmodifiable(
                [...seedCatalog]..sort((a, b) => a.id.compareTo(b.id)),
              );

  static const String catalogAssetPath = 'assets/data/kanto_151.json';

  static const String _keyFieldMode = 'pokedex.field_mode';
  static const String _keySpriteMode = 'pokedex.sprite_mode';
  static const String _keyBackendUrl = 'pokedex.backend_url';
  static const String _keySoundEnabled = 'pokedex.sound_enabled';

  final PokedexDatabase database;
  final AssetBundle _assetBundle;
  final Future<SharedPreferences> Function() _preferencesLoader;

  List<PokemonModel>? _cachedCatalog;
  bool _usedFallbackCatalog = false;
  PokedexSettings _memorySettings = const PokedexSettings();

  /// True when [loadCatalog] had to fall back to the built-in test/offline stub catalog.
  bool get usedFallbackCatalog => _usedFallbackCatalog;

  /// Loads and caches the Gen-1 Kanto #001–#151 dataset from `assets/data/kanto_151.json`.
  ///
  /// Falls back gracefully to a built-in Kanto catalog in headless tests when
  /// the asset bundle is unavailable.
  Future<List<PokemonModel>> loadCatalog({bool forceReload = false}) async {
    if (!forceReload && _cachedCatalog != null) {
      return _cachedCatalog!;
    }

    try {
      final rawJson = await _assetBundle.loadString(catalogAssetPath);
      final parsed = parseCatalogJson(rawJson);
      if (parsed.isNotEmpty) {
        _usedFallbackCatalog = false;
        _cachedCatalog = parsed;
        return _cachedCatalog!;
      }
    } catch (e) {
      debugPrint(
        'PokedexRepository: falling back from $catalogAssetPath ($e)',
      );
    }

    _usedFallbackCatalog = true;
    _cachedCatalog = _buildFallbackCatalog();
    return _cachedCatalog!;
  }

  /// Parses raw JSON text from `kanto_151.json` into sorted Kanto models (`1..151`).
  static List<PokemonModel> parseCatalogJson(String rawJson) {
    final decoded = jsonDecode(rawJson);
    final List<dynamic> list;
    if (decoded is List<dynamic>) {
      list = decoded;
    } else if (decoded is Map<String, dynamic> &&
        decoded['pokemon'] is List<dynamic>) {
      list = decoded['pokemon'] as List<dynamic>;
    } else {
      throw const FormatException(
        'Expected kanto_151.json to be a JSON array or {"pokemon": [...]}.',
      );
    }

    final models = list
        .whereType<Map>()
        .map((e) => PokemonModel.fromJson(Map<String, dynamic>.from(e)))
        .where((p) => p.id >= 1 && p.id <= 151)
        .toList()
      ..sort((a, b) => a.id.compareTo(b.id));

    return List.unmodifiable(models);
  }

  Future<PokemonModel?> getPokemonById(int id) async {
    if (id < 1 || id > 151) return null;
    final catalog = await loadCatalog();
    for (final pokemon in catalog) {
      if (pokemon.id == id) return pokemon;
    }
    return null;
  }

  Future<PokemonModel?> findPokemonByName(String name) async {
    final needle = name.trim().toLowerCase();
    if (needle.isEmpty) return null;
    final catalog = await loadCatalog();
    for (final pokemon in catalog) {
      if (pokemon.name.toLowerCase() == needle) return pokemon;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Drift Persistence & Reactive Streams
  // ---------------------------------------------------------------------------

  Stream<Map<int, PokemonProgressRecord>> watchProgressMap() {
    return database.watchAllProgress().map((rows) {
      return {
        for (final row in rows) row.pokemonId: _toRecord(row),
      };
    });
  }

  Stream<PokemonProgressRecord> watchProgressFor(int pokemonId) {
    return database.watchProgressFor(pokemonId).map(
          (row) =>
              row == null ? PokemonProgressRecord(pokemonId: pokemonId) : _toRecord(row),
        );
  }

  Stream<int> watchSeenCount() => database.watchSeenCount();

  Stream<int> watchCaughtCount() => database.watchCaughtCount();

  /// Reactively combines the loaded Kanto catalog with live Drift progress rows.
  Stream<List<PokemonEntry>> watchEntries() async* {
    final catalog = await loadCatalog();
    await for (final progressMap in watchProgressMap()) {
      yield catalog
          .map(
            (pokemon) => PokemonEntry(
              pokemon: pokemon,
              progress: progressMap[pokemon.id] ??
                  PokemonProgressRecord(pokemonId: pokemon.id),
            ),
          )
          .toList(growable: false);
    }
  }

  Future<PokemonProgressRecord> getProgressFor(int pokemonId) async {
    final row = await database.getProgressFor(pokemonId);
    if (row == null) {
      return PokemonProgressRecord(pokemonId: pokemonId);
    }
    return _toRecord(row);
  }

  Future<void> markSeen(int pokemonId, {String? source}) {
    return database.markSeen(pokemonId, source: source);
  }

  Future<void> markCaught(int pokemonId, {String? source}) {
    return database.markCaught(pokemonId, source: source);
  }

  Future<void> setProgress({
    required int pokemonId,
    required bool seen,
    required bool caught,
    String? source,
    String? notes,
  }) {
    return database.setProgress(
      pokemonId: pokemonId,
      seen: seen,
      caught: caught,
      source: source,
      notes: notes,
    );
  }

  Future<void> updateNotes(int pokemonId, String? notes) {
    return database.updateNotes(pokemonId, notes);
  }

  Future<int> resetProgress() => database.resetAllProgress();

  // ---------------------------------------------------------------------------
  // Settings Persistence (Field/Researcher, SpriteMode, Backend URL, Sound)
  // ---------------------------------------------------------------------------

  Future<PokedexSettings> loadSettings() async {
    try {
      final prefs = await _preferencesLoader();
      final fieldMode = prefs.getBool(_keyFieldMode) ?? true;
      final spriteName = prefs.getString(_keySpriteMode);
      final spriteMode = SpriteMode.values.firstWhere(
        (m) => m.name == spriteName,
        orElse: () => SpriteMode.official,
      );
      final backendUrl = PokedexSettings.normalizeBackendUrl(
        prefs.getString(_keyBackendUrl) ?? kDefaultBackendUrl,
      );
      final soundEnabled = prefs.getBool(_keySoundEnabled) ?? true;

      _memorySettings = PokedexSettings(
        fieldMode: fieldMode,
        spriteMode: spriteMode,
        backendUrl: backendUrl,
        soundEnabled: soundEnabled,
      );
    } catch (e) {
      debugPrint('PokedexRepository: using in-memory settings fallback ($e)');
    }
    return _memorySettings;
  }

  Future<PokedexSettings> saveSettings(PokedexSettings settings) async {
    final normalized = settings.copyWith(
      backendUrl: PokedexSettings.normalizeBackendUrl(settings.backendUrl),
    );
    _memorySettings = normalized;

    try {
      final prefs = await _preferencesLoader();
      await prefs.setBool(_keyFieldMode, normalized.fieldMode);
      await prefs.setString(_keySpriteMode, normalized.spriteMode.name);
      await prefs.setString(_keyBackendUrl, normalized.backendUrl);
      await prefs.setBool(_keySoundEnabled, normalized.soundEnabled);
    } catch (e) {
      debugPrint('PokedexRepository: failed to persist settings ($e)');
    }
    return normalized;
  }

  Future<PokedexSettings> setFieldMode(bool enabled) async {
    final current = await loadSettings();
    return saveSettings(current.copyWith(fieldMode: enabled));
  }

  Future<PokedexSettings> toggleFieldMode() async {
    final current = await loadSettings();
    return saveSettings(current.copyWith(fieldMode: !current.fieldMode));
  }

  Future<PokedexSettings> setSpriteMode(SpriteMode mode) async {
    final current = await loadSettings();
    return saveSettings(current.copyWith(spriteMode: mode));
  }

  Future<PokedexSettings> toggleSpriteMode() async {
    final current = await loadSettings();
    final next = current.spriteMode == SpriteMode.official
        ? SpriteMode.pixel
        : SpriteMode.official;
    return saveSettings(current.copyWith(spriteMode: next));
  }

  Future<PokedexSettings> setBackendUrl(String url) async {
    final current = await loadSettings();
    return saveSettings(current.copyWith(backendUrl: url));
  }

  Future<PokedexSettings> setSoundEnabled(bool enabled) async {
    final current = await loadSettings();
    return saveSettings(current.copyWith(soundEnabled: enabled));
  }

  static PokemonProgressRecord _toRecord(PokemonProgressRow row) {
    return PokemonProgressRecord(
      pokemonId: row.pokemonId,
      seen: row.seen,
      caught: row.caught,
      seenCount: row.seenCount,
      firstSeenAt: row.firstSeenAt?.toUtc(),
      caughtAt: row.caughtAt?.toUtc(),
      lastSource: row.lastSource,
      notes: row.notes,
    );
  }

  /// Provides deterministic Gen-1 fallback records when running headless unit
  /// tests without bundled JSON assets.
  static List<PokemonModel> _buildFallbackCatalog() {
    const iconic = <int, Map<String, Object>>{
      1: {
        'name': 'Bulbasaur',
        'genus': 'Seed Pokémon',
        'types': ['Grass', 'Poison'],
        'height_m': 0.7,
        'weight_kg': 6.9,
        'habitat': 'Grassland',
        'rb':
            'A strange seed was planted on its back at birth. The plant sprouts and grows with this Pokémon.',
        'yellow':
            'It can go for days without eating a single morsel. In the bulb on its back, it stores energy.',
      },
      4: {
        'name': 'Charmander',
        'genus': 'Lizard Pokémon',
        'types': ['Fire'],
        'height_m': 0.6,
        'weight_kg': 8.5,
        'habitat': 'Mountain',
        'rb':
            'Obviously prefers hot places. When it rains, steam is said to spout from the tip of its tail.',
        'yellow':
            'The flame at the tip of its tail makes a sound as it burns. You can only hear it in quiet places.',
      },
      7: {
        'name': 'Squirtle',
        'genus': 'Tiny Turtle Pokémon',
        'types': ['Water'],
        'height_m': 0.5,
        'weight_kg': 9.0,
        'habitat': 'Waters-edge',
        'rb':
            'After birth, its back swells and hardens into a shell. Powerfully sprays foam from its mouth.',
        'yellow':
            'Shoots water at prey while in the water. Withdraws into its shell when in danger.',
      },
      25: {
        'name': 'Pikachu',
        'genus': 'Mouse Pokémon',
        'types': ['Electric'],
        'height_m': 0.4,
        'weight_kg': 6.0,
        'habitat': 'Forest',
        'rb':
            'When several of these Pokémon gather, their electricity could build and cause lightning storms.',
        'yellow':
            'It keeps its tail raised to monitor its surroundings. If you yank its tail, it will try to bite you.',
      },
      150: {
        'name': 'Mewtwo',
        'genus': 'Genetic Pokémon',
        'types': ['Psychic'],
        'height_m': 2.0,
        'weight_kg': 122.0,
        'habitat': 'Rare',
        'rb':
            'It was created by a scientist after years of horrific gene splicing and DNA engineering experiments.',
        'yellow':
            'Its DNA is almost the same as Mew\'s. However, its size and disposition are vastly different.',
      },
      151: {
        'name': 'Mew',
        'genus': 'New Species Pokémon',
        'types': ['Psychic'],
        'height_m': 0.4,
        'weight_kg': 4.0,
        'habitat': 'Rare',
        'rb':
            'So rare that it is still said to be a mirage by many experts. Only a few people have seen it worldwide.',
        'yellow':
            'When viewed through a microscope, this Pokémon\'s short, fine, delicate hair can be seen.',
      },
    };

    return List<PokemonModel>.unmodifiable(
      List<PokemonModel>.generate(151, (index) {
        final id = index + 1;
        final spec = iconic[id];
        if (spec != null) {
          return PokemonModel(
            id: id,
            name: spec['name']! as String,
            genus: spec['genus']! as String,
            types: spec['types']! as List<String>,
            heightM: spec['height_m']! as double,
            weightKg: spec['weight_kg']! as double,
            baseStats: const PokemonBaseStats(
              hp: 50,
              atk: 55,
              def: 50,
              spAtk: 60,
              spDef: 60,
              spd: 65,
            ),
            flavorTextRedBlue: spec['rb']! as String,
            flavorTextYellow: spec['yellow']! as String,
            evolutionChain: [
              PokemonEvolutionStage(
                id: id,
                name: spec['name']! as String,
                stage: 1,
                trigger: 'Base',
              ),
            ],
            habitat: spec['habitat']! as String,
            notableMoves: const ['Tackle', 'Growl'],
          );
        }

        final padded = id.toString().padLeft(3, '0');
        return PokemonModel(
          id: id,
          name: 'Kanto #$padded',
          genus: 'Kanto Pokémon',
          types: const ['Normal'],
          heightM: 1.0,
          weightKg: 10.0,
          baseStats: const PokemonBaseStats(
            hp: 50,
            atk: 50,
            def: 50,
            spAtk: 50,
            spDef: 50,
            spd: 50,
          ),
          flavorTextRedBlue: 'Kanto Registry #$padded specimen.',
          flavorTextYellow: 'Kanto Registry #$padded specimen.',
          evolutionChain: [
            PokemonEvolutionStage(
              id: id,
              name: 'Kanto #$padded',
              stage: 1,
              trigger: 'Base',
            ),
          ],
          habitat: 'Kanto',
          notableMoves: const ['Tackle'],
        );
      }),
    );
  }
}

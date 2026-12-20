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
import 'package:app/core/theme/pokedex_theme.dart';
import 'package:app/data/db/pokedex_database.dart';
import 'package:app/data/models/pokemon_model.dart';
import 'package:app/data/repositories/pokedex_repository.dart';

class _FakeAssetBundle extends CachingAssetBundle {
  _FakeAssetBundle(this.assets);

  final Map<String, String> assets;

  @override
  Future<ByteData> load(String key) async {
    final value = assets[key];
    if (value == null) {
      throw FlutterError('Missing asset: $key');
    }
    final bytes = Uint8List.fromList(utf8.encode(value));
    return ByteData.view(bytes.buffer);
  }

  @override
  Future<String> loadString(String key, {bool cache = true}) async {
    final value = assets[key];
    if (value == null) {
      throw FlutterError('Missing asset: $key');
    }
    return value;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('PokedexDatabase (Drift in-memory)', () {
    late PokedexDatabase db;

    setUp(() {
      db = PokedexDatabase.memory();
    });

    tearDown(() async {
      await db.close();
    });

    test('validates Kanto #001-#151 range', () async {
      await expectLater(db.markSeen(0), throwsRangeError);
      await expectLater(db.markSeen(152), throwsRangeError);
      await expectLater(db.markCaught(-1), throwsRangeError);
      await expectLater(db.getProgressFor(999), throwsRangeError);
    });

    test('markSeen and markCaught persist counts, timestamps, and streams',
        () async {
      expect(await db.watchSeenCount().first, 0);
      expect(await db.watchCaughtCount().first, 0);

      final t1 = DateTime.utc(2026, 1, 1, 10, 0);
      await db.markSeen(25, source: 'cactus_mirage', timestamp: t1);

      var row = await db.getProgressFor(25);
      expect(row, isNotNull);
      expect(row!.seen, isTrue);
      expect(row.caught, isFalse);
      expect(row.seenCount, 1);
      expect(row.firstSeenAt?.toUtc(), t1);
      expect(row.caughtAt, isNull);
      expect(row.lastSource, 'cactus_mirage');
      expect(await db.watchSeenCount().first, 1);
      expect(await db.watchCaughtCount().first, 0);

      // Re-scanning increments seenCount without overwriting firstSeenAt.
      final t2 = DateTime.utc(2026, 1, 1, 10, 5);
      await db.markSeen(25, source: 'gemini_vision', timestamp: t2);
      row = await db.getProgressFor(25);
      expect(row!.seenCount, 2);
      expect(row.firstSeenAt?.toUtc(), t1);
      expect(row.lastSource, 'gemini_vision');

      // Catching preserves seen state and records caughtAt.
      final t3 = DateTime.utc(2026, 1, 1, 10, 10);
      await db.markCaught(25, source: 'gemini_live', timestamp: t3);
      row = await db.getProgressFor(25);
      expect(row!.seen, isTrue);
      expect(row.caught, isTrue);
      expect(row.caughtAt?.toUtc(), t3);
      expect(row.lastSource, 'gemini_live');
      expect(await db.watchSeenCount().first, 1);
      expect(await db.watchCaughtCount().first, 1);
    });

    test('setProgress enforces caught => seen and clears row when unseen',
        () async {
      await db.setProgress(
        pokemonId: 1,
        seen: false,
        caught: true,
        source: 'manual',
      );
      var row = await db.getProgressFor(1);
      expect(row, isNotNull);
      expect(row!.seen, isTrue);
      expect(row.caught, isTrue);

      await db.setProgress(pokemonId: 1, seen: false, caught: false);
      row = await db.getProgressFor(1);
      expect(row, isNull);
      expect(await db.watchSeenCount().first, 0);
      expect(await db.watchCaughtCount().first, 0);
    });

    test('watchAllProgress emits reactive updates and notes persist', () async {
      final emissions = <List<int>>[];
      final sub = db.watchAllProgress().listen(
            (rows) => emissions.add(rows.map((r) => r.pokemonId).toList()),
          );

      await pumpEventQueue();
      await db.markSeen(7, source: 'manual');
      await db.markCaught(4, source: 'manual');
      await db.updateNotes(7, 'Spotted near Cerulean Cape.');
      await pumpEventQueue();

      expect(emissions.first, isEmpty);
      expect(emissions.last, [4, 7]);

      final squirtle = await db.getProgressFor(7);
      expect(squirtle?.notes, 'Spotted near Cerulean Cape.');

      await db.resetAllProgress();
      await pumpEventQueue();
      expect(emissions.last, isEmpty);

      await sub.cancel();
    });
  });

  group('PokedexRepository (catalog, settings, and fallback)', () {
    late PokedexDatabase db;

    setUp(() {
      SharedPreferences.setMockInitialValues({});
      db = PokedexDatabase.memory();
    });

    tearDown(() async {
      await db.close();
    });

    test('parses bundled JSON asset and resolves sprite/cry paths', () async {
      final fakeJson = jsonEncode([
        {
          'id': 25,
          'name': 'Pikachu',
          'genus': 'Mouse Pokémon',
          'types': ['Electric'],
          'height_m': 0.4,
          'weight_kg': 6.0,
          'base_stats': {
            'hp': 35,
            'atk': 55,
            'def': 40,
            'sp_atk': 50,
            'sp_def': 50,
            'spd': 90,
          },
          'flavor_text_red_blue': 'Electric pouches.',
          'flavor_text_yellow': 'Stores electricity.',
          'evolution_chain': [
            {
              'id': 25,
              'name': 'Pikachu',
              'stage': 1,
              'trigger': 'Base',
              'from_id': null,
            },
            {
              'id': 26,
              'name': 'Raichu',
              'stage': 2,
              'trigger': 'Thunder Stone',
              'from_id': 25,
            },
          ],
          'habitat': 'Forest',
          'notable_moves': ['Thunder Shock', 'Quick Attack'],
        },
        {
          'id': 1,
          'name': 'Bulbasaur',
          'genus': 'Seed Pokémon',
          'types': ['Grass', 'Poison'],
          'height_m': 0.7,
          'weight_kg': 6.9,
          'base_stats': {
            'hp': 45,
            'atk': 49,
            'def': 49,
            'sp_atk': 65,
            'sp_def': 65,
            'spd': 45,
          },
          'flavor_text_red_blue': 'Seed planted on its back.',
          'flavor_text_yellow': 'Stores energy in bulb.',
          'evolution_chain': [],
          'habitat': 'Grassland',
          'notable_moves': ['Vine Whip'],
        },
      ]);

      final repo = PokedexRepository(
        database: db,
        assetBundle: _FakeAssetBundle({
          PokedexRepository.catalogAssetPath: fakeJson,
        }),
      );

      final catalog = await repo.loadCatalog();
      expect(repo.usedFallbackCatalog, isFalse);
      expect(catalog.map((p) => p.id).toList(), [1, 25]);

      final pikachu = await repo.findPokemonByName('pikachu');
      expect(pikachu, isNotNull);
      expect(pikachu!.paddedId, '#025');
      expect(pikachu.baseStats.total, 320);
      expect(pikachu.evolutionChain, hasLength(2));
      expect(
        pikachu.spriteAssetPath(SpriteMode.official),
        'assets/images/official/25.png',
      );
      expect(
        pikachu.spriteAssetPath(SpriteMode.pixel),
        'assets/images/pixel/25.png',
      );
      expect(pikachu.cryAssetPath, 'assets/audio/cries/25.ogg');
    });

    test('falls back gracefully when kanto_151.json asset is unavailable',
        () async {
      final repo = PokedexRepository(
        database: db,
        assetBundle: _FakeAssetBundle(const {}),
      );

      final catalog = await repo.loadCatalog();
      expect(repo.usedFallbackCatalog, isTrue);
      expect(catalog, hasLength(151));
      expect((await repo.getPokemonById(1))?.name, 'Bulbasaur');
      expect((await repo.getPokemonById(25))?.name, 'Pikachu');
      expect((await repo.getPokemonById(151))?.name, 'Mew');
    });

    test('parses real assets/data/kanto_151.json if generated on disk',
        () async {
      final jsonFile = File('assets/data/kanto_151.json');
      if (!jsonFile.existsSync()) return;

      final models =
          PokedexRepository.parseCatalogJson(await jsonFile.readAsString());
      expect(models, hasLength(151));
      expect(models.first.id, 1);
      expect(models.first.name, 'Bulbasaur');
      expect(models.last.id, 151);
      expect(models.last.name, 'Mew');
    });

    test('persists Field/Researcher mode, SpriteMode, and backendUrl',
        () async {
      final repo = PokedexRepository(
        database: db,
        assetBundle: _FakeAssetBundle(const {}),
      );

      final defaults = await repo.loadSettings();
      expect(defaults.fieldMode, isTrue);
      expect(defaults.spriteMode, SpriteMode.official);
      expect(defaults.backendUrl, 'http://127.0.0.1:8000');
      expect(
        defaults.liveWebSocketUri.toString(),
        'ws://127.0.0.1:8000/ws/live',
      );
      expect(
        defaults.visionIdentifyUri.toString(),
        'http://127.0.0.1:8000/api/v1/vision/identify',
      );

      await repo.toggleFieldMode();
      await repo.toggleSpriteMode();
      await repo.setBackendUrl('https://kanto.example.com/');
      await repo.setSoundEnabled(false);

      // Read back through a fresh repository instance sharing SharedPreferences.
      final repo2 = PokedexRepository(
        database: db,
        assetBundle: _FakeAssetBundle(const {}),
      );
      final loaded = await repo2.loadSettings();
      expect(loaded.fieldMode, isFalse);
      expect(loaded.spriteMode, SpriteMode.pixel);
      expect(loaded.backendUrl, 'https://kanto.example.com');
      expect(
        loaded.liveWebSocketUri.toString(),
        'wss://kanto.example.com/ws/live',
      );
      expect(loaded.soundEnabled, isFalse);
    });
  });

  group('Riverpod provider contracts & Gen-1 theme tokens', () {
    test('all 15 Gen-1 type colors are registered', () {
      expect(PokedexColors.gen1Types, hasLength(15));
      expect(PokedexColors.typeColor('Fire'), const Color(0xFFEE8130));
      expect(PokedexColors.typeColor('psychic'), const Color(0xFFF95587));
      expect(PokedexColors.pokedexRed, const Color(0xFFDC0A2D));
      expect(PokedexColors.sensorBlue, const Color(0xFF28AAFD));
      expect(PokedexColors.ledGreen, const Color(0xFF52AE5F));
      expect(PokedexColors.chassisBezel, const Color(0xFFDEDEDE));
    });

    test('filteredPokedexEntriesProvider respects Field vs Researcher mode',
        () async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = PokedexRepository(
        database: db,
        assetBundle: _FakeAssetBundle(const {}),
      );

      final container = ProviderContainer(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexRepositoryProvider.overrideWithValue(repo),
          pokedexSfxServiceProvider.overrideWithValue(PokedexSfxService.noop()),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      final sub = container.listen(filteredPokedexEntriesProvider, (_, _) {});
      addTearDown(sub.close);

      await container.read(pokedexSettingsProvider.future);
      await container.read(pokedexEntriesProvider.future);
      await pumpEventQueue();

      // In Field Mode (default true), searching 'Pikachu' hides unseen Pikachu.
      container.read(pokedexSearchQueryProvider.notifier).setQuery('Pikachu');
      expect(container.read(filteredPokedexEntriesProvider).value, isEmpty);

      // Searching by ID still locates #025 (and #125 contains '25').
      container.read(pokedexSearchQueryProvider.notifier).setQuery('25');
      expect(
        container.read(filteredPokedexEntriesProvider).value?.map((e) => e.id),
        [25, 125],
      );
      container.read(pokedexSearchQueryProvider.notifier).setQuery('#025');
      expect(
        container.read(filteredPokedexEntriesProvider).value?.map((e) => e.id),
        [25],
      );

      // Mark Pikachu seen -> now name search finds Pikachu even in Field Mode.
      await repo.markSeen(25, source: 'cactus_mirage');
      await pumpEventQueue();
      container.read(pokedexSearchQueryProvider.notifier).setQuery('Pikachu');
      expect(
        container.read(filteredPokedexEntriesProvider).value?.map((e) => e.id),
        [25],
      );

      // Switching to Researcher Mode reveals all entries including Charmander.
      await container.read(pokedexSettingsProvider.notifier).setFieldMode(false);
      container.read(pokedexSearchQueryProvider.notifier).setQuery('Charmander');
      expect(
        container.read(filteredPokedexEntriesProvider).value?.map((e) => e.id),
        [4],
      );
    });

    test('pokedexLedStatusProvider reflects scanner and Dexter voice states', () {
      final db = PokedexDatabase.memory();
      final container = ProviderContainer(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexSfxServiceProvider.overrideWithValue(PokedexSfxService.noop()),
        ],
      );
      addTearDown(() async {
        container.dispose();
        await db.close();
      });

      expect(container.read(pokedexLedStatusProvider), PokedexLedStatus.standby);

      container.read(scannerStatusProvider.notifier).setScanning(true);
      expect(
        container.read(pokedexLedStatusProvider),
        PokedexLedStatus.scanning,
      );

      container
          .read(dexterVoiceStateProvider.notifier)
          .setConnectionState(DexterConnectionState.listening);
      expect(
        container.read(pokedexLedStatusProvider),
        PokedexLedStatus.listening,
      );

      container
          .read(dexterVoiceStateProvider.notifier)
          .setConnectionState(DexterConnectionState.speaking);
      expect(
        container.read(pokedexLedStatusProvider),
        PokedexLedStatus.speaking,
      );

      container.read(scannerStatusProvider.notifier).setError('Camera busy');
      expect(container.read(pokedexLedStatusProvider), PokedexLedStatus.alert);
    });
  });
}

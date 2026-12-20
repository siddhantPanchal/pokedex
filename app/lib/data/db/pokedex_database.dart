import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:drift_flutter/drift_flutter.dart';

part 'pokedex_database.g.dart';

/// Drift table tracking per-Pokémon discovery (`seen`/`caught`) progress for Kanto #001-#151.
@DataClassName('PokemonProgressRow')
class PokemonProgress extends Table {
  IntColumn get pokemonId => integer()();
  BoolColumn get seen => boolean().withDefault(const Constant(false))();
  BoolColumn get caught => boolean().withDefault(const Constant(false))();
  IntColumn get seenCount => integer().withDefault(const Constant(0))();
  DateTimeColumn get firstSeenAt => dateTime().nullable()();
  DateTimeColumn get caughtAt => dateTime().nullable()();
  TextColumn get lastSource => text().nullable()();
  TextColumn get notes => text().nullable()();

  @override
  Set<Column<Object>> get primaryKey => {pokemonId};
}

/// Local SQLite database powered by Drift for Kanto Pokédex persistence.
@DriftDatabase(tables: [PokemonProgress])
class PokedexDatabase extends _$PokedexDatabase {
  PokedexDatabase([QueryExecutor? executor])
    : super(executor ?? _openConnection());

  /// In-memory Drift constructor for deterministic unit and widget tests.
  PokedexDatabase.memory() : super(NativeDatabase.memory());

  @override
  int get schemaVersion => 1;

  static QueryExecutor _openConnection() {
    return driftDatabase(name: 'kanto_pokedex');
  }

  /// Watches all progress rows ordered by Pokédex number.
  Stream<List<PokemonProgressRow>> watchAllProgress() {
    return (select(
      pokemonProgress,
    )..orderBy([(t) => OrderingTerm.asc(t.pokemonId)])).watch();
  }

  /// Watches progress for a single Kanto Pokémon (`1..151`).
  Stream<PokemonProgressRow?> watchProgressFor(int pokemonId) async* {
    _validateKantoId(pokemonId);
    yield* (select(
      pokemonProgress,
    )..where((t) => t.pokemonId.equals(pokemonId))).watchSingleOrNull();
  }

  /// Reactively watches the total number of seen Pokémon (`seen == true`).
  Stream<int> watchSeenCount() {
    final countExpr = pokemonProgress.pokemonId.count();
    final query = selectOnly(pokemonProgress)
      ..addColumns([countExpr])
      ..where(pokemonProgress.seen.equals(true));
    return query.map((row) => row.read(countExpr) ?? 0).watchSingle();
  }

  /// Reactively watches the total number of caught Pokémon (`caught == true`).
  Stream<int> watchCaughtCount() {
    final countExpr = pokemonProgress.pokemonId.count();
    final query = selectOnly(pokemonProgress)
      ..addColumns([countExpr])
      ..where(pokemonProgress.caught.equals(true));
    return query.map((row) => row.read(countExpr) ?? 0).watchSingle();
  }

  /// Fetches all persisted progress rows once.
  Future<List<PokemonProgressRow>> getAllProgress() {
    return (select(
      pokemonProgress,
    )..orderBy([(t) => OrderingTerm.asc(t.pokemonId)])).get();
  }

  /// Fetches persisted progress for [pokemonId] (`1..151`), if any.
  Future<PokemonProgressRow?> getProgressFor(int pokemonId) async {
    _validateKantoId(pokemonId);
    return (select(
      pokemonProgress,
    )..where((t) => t.pokemonId.equals(pokemonId))).getSingleOrNull();
  }

  /// Marks [pokemonId] as seen, incrementing [seenCount] and preserving caught state.
  Future<void> markSeen(
    int pokemonId, {
    String? source,
    DateTime? timestamp,
  }) async {
    _validateKantoId(pokemonId);
    final now = timestamp ?? DateTime.now().toUtc();

    await transaction(() async {
      final existing = await getProgressFor(pokemonId);
      if (existing == null) {
        await into(pokemonProgress).insert(
          PokemonProgressCompanion.insert(
            pokemonId: Value(pokemonId),
            seen: const Value(true),
            caught: const Value(false),
            seenCount: const Value(1),
            firstSeenAt: Value(now),
            lastSource: Value(source),
          ),
        );
        return;
      }

      await (update(
        pokemonProgress,
      )..where((t) => t.pokemonId.equals(pokemonId))).write(
        PokemonProgressCompanion(
          seen: const Value(true),
          seenCount: Value(existing.seenCount + 1),
          firstSeenAt: Value(existing.firstSeenAt ?? now),
          lastSource: source != null ? Value(source) : const Value.absent(),
        ),
      );
    });
  }

  /// Marks [pokemonId] as both seen and caught.
  Future<void> markCaught(
    int pokemonId, {
    String? source,
    DateTime? timestamp,
  }) async {
    _validateKantoId(pokemonId);
    final now = timestamp ?? DateTime.now().toUtc();

    await transaction(() async {
      final existing = await getProgressFor(pokemonId);
      if (existing == null) {
        await into(pokemonProgress).insert(
          PokemonProgressCompanion.insert(
            pokemonId: Value(pokemonId),
            seen: const Value(true),
            caught: const Value(true),
            seenCount: const Value(1),
            firstSeenAt: Value(now),
            caughtAt: Value(now),
            lastSource: Value(source),
          ),
        );
        return;
      }

      await (update(
        pokemonProgress,
      )..where((t) => t.pokemonId.equals(pokemonId))).write(
        PokemonProgressCompanion(
          seen: const Value(true),
          caught: const Value(true),
          seenCount: Value(existing.seenCount == 0 ? 1 : existing.seenCount),
          firstSeenAt: Value(existing.firstSeenAt ?? now),
          caughtAt: Value(existing.caughtAt ?? now),
          lastSource: source != null ? Value(source) : const Value.absent(),
        ),
      );
    });
  }

  /// Explicitly updates seen/caught flags for [pokemonId] (enforcing `caught => seen`).
  Future<void> setProgress({
    required int pokemonId,
    required bool seen,
    required bool caught,
    String? source,
    String? notes,
    DateTime? timestamp,
  }) async {
    _validateKantoId(pokemonId);
    final now = timestamp ?? DateTime.now().toUtc();
    final effectiveSeen = seen || caught;

    await transaction(() async {
      final existing = await getProgressFor(pokemonId);
      if (!effectiveSeen) {
        if (existing != null) {
          await (delete(
            pokemonProgress,
          )..where((t) => t.pokemonId.equals(pokemonId))).go();
        }
        return;
      }

      if (existing == null) {
        await into(pokemonProgress).insert(
          PokemonProgressCompanion.insert(
            pokemonId: Value(pokemonId),
            seen: const Value(true),
            caught: Value(caught),
            seenCount: const Value(1),
            firstSeenAt: Value(now),
            caughtAt: Value(caught ? now : null),
            lastSource: Value(source),
            notes: Value(notes),
          ),
        );
        return;
      }

      await (update(
        pokemonProgress,
      )..where((t) => t.pokemonId.equals(pokemonId))).write(
        PokemonProgressCompanion(
          seen: const Value(true),
          caught: Value(caught),
          seenCount: Value(existing.seenCount == 0 ? 1 : existing.seenCount),
          firstSeenAt: Value(existing.firstSeenAt ?? now),
          caughtAt: Value(caught ? (existing.caughtAt ?? now) : null),
          lastSource: source != null ? Value(source) : const Value.absent(),
          notes: notes != null ? Value(notes) : const Value.absent(),
        ),
      );
    });
  }

  /// Updates optional field notes for [pokemonId]. Creates a seen entry if missing.
  Future<void> updateNotes(int pokemonId, String? notes) async {
    _validateKantoId(pokemonId);
    final now = DateTime.now().toUtc();

    await transaction(() async {
      final existing = await getProgressFor(pokemonId);
      if (existing == null) {
        await into(pokemonProgress).insert(
          PokemonProgressCompanion.insert(
            pokemonId: Value(pokemonId),
            seen: const Value(true),
            seenCount: const Value(1),
            firstSeenAt: Value(now),
            notes: Value(notes),
          ),
        );
        return;
      }

      await (update(pokemonProgress)
            ..where((t) => t.pokemonId.equals(pokemonId)))
          .write(PokemonProgressCompanion(notes: Value(notes)));
    });
  }

  /// Clears all saved Pokédex discovery progress.
  Future<int> resetAllProgress() => delete(pokemonProgress).go();

  static void _validateKantoId(int pokemonId) {
    if (pokemonId < 1 || pokemonId > 151) {
      throw RangeError.range(
        pokemonId,
        1,
        151,
        'pokemonId',
        'Kanto Pokédex supports only IDs #001–#151.',
      );
    }
  }
}

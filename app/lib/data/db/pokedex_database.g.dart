// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'pokedex_database.dart';

// ignore_for_file: type=lint
class $PokemonProgressTable extends PokemonProgress
    with TableInfo<$PokemonProgressTable, PokemonProgressRow> {
  @override
  final GeneratedDatabase attachedDatabase;
  final String? _alias;
  $PokemonProgressTable(this.attachedDatabase, [this._alias]);
  static const VerificationMeta _pokemonIdMeta = const VerificationMeta(
    'pokemonId',
  );
  @override
  late final GeneratedColumn<int> pokemonId = GeneratedColumn<int>(
    'pokemon_id',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _seenMeta = const VerificationMeta('seen');
  @override
  late final GeneratedColumn<bool> seen = GeneratedColumn<bool>(
    'seen',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("seen" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _caughtMeta = const VerificationMeta('caught');
  @override
  late final GeneratedColumn<bool> caught = GeneratedColumn<bool>(
    'caught',
    aliasedName,
    false,
    type: DriftSqlType.bool,
    requiredDuringInsert: false,
    defaultConstraints: GeneratedColumn.constraintIsAlways(
      'CHECK ("caught" IN (0, 1))',
    ),
    defaultValue: const Constant(false),
  );
  static const VerificationMeta _seenCountMeta = const VerificationMeta(
    'seenCount',
  );
  @override
  late final GeneratedColumn<int> seenCount = GeneratedColumn<int>(
    'seen_count',
    aliasedName,
    false,
    type: DriftSqlType.int,
    requiredDuringInsert: false,
    defaultValue: const Constant(0),
  );
  static const VerificationMeta _firstSeenAtMeta = const VerificationMeta(
    'firstSeenAt',
  );
  @override
  late final GeneratedColumn<DateTime> firstSeenAt = GeneratedColumn<DateTime>(
    'first_seen_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _caughtAtMeta = const VerificationMeta(
    'caughtAt',
  );
  @override
  late final GeneratedColumn<DateTime> caughtAt = GeneratedColumn<DateTime>(
    'caught_at',
    aliasedName,
    true,
    type: DriftSqlType.dateTime,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _lastSourceMeta = const VerificationMeta(
    'lastSource',
  );
  @override
  late final GeneratedColumn<String> lastSource = GeneratedColumn<String>(
    'last_source',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  static const VerificationMeta _notesMeta = const VerificationMeta('notes');
  @override
  late final GeneratedColumn<String> notes = GeneratedColumn<String>(
    'notes',
    aliasedName,
    true,
    type: DriftSqlType.string,
    requiredDuringInsert: false,
  );
  @override
  List<GeneratedColumn> get $columns => [
    pokemonId,
    seen,
    caught,
    seenCount,
    firstSeenAt,
    caughtAt,
    lastSource,
    notes,
  ];
  @override
  String get aliasedName => _alias ?? actualTableName;
  @override
  String get actualTableName => $name;
  static const String $name = 'pokemon_progress';
  @override
  VerificationContext validateIntegrity(
    Insertable<PokemonProgressRow> instance, {
    bool isInserting = false,
  }) {
    final context = VerificationContext();
    final data = instance.toColumns(true);
    if (data.containsKey('pokemon_id')) {
      context.handle(
        _pokemonIdMeta,
        pokemonId.isAcceptableOrUnknown(data['pokemon_id']!, _pokemonIdMeta),
      );
    }
    if (data.containsKey('seen')) {
      context.handle(
        _seenMeta,
        seen.isAcceptableOrUnknown(data['seen']!, _seenMeta),
      );
    }
    if (data.containsKey('caught')) {
      context.handle(
        _caughtMeta,
        caught.isAcceptableOrUnknown(data['caught']!, _caughtMeta),
      );
    }
    if (data.containsKey('seen_count')) {
      context.handle(
        _seenCountMeta,
        seenCount.isAcceptableOrUnknown(data['seen_count']!, _seenCountMeta),
      );
    }
    if (data.containsKey('first_seen_at')) {
      context.handle(
        _firstSeenAtMeta,
        firstSeenAt.isAcceptableOrUnknown(
          data['first_seen_at']!,
          _firstSeenAtMeta,
        ),
      );
    }
    if (data.containsKey('caught_at')) {
      context.handle(
        _caughtAtMeta,
        caughtAt.isAcceptableOrUnknown(data['caught_at']!, _caughtAtMeta),
      );
    }
    if (data.containsKey('last_source')) {
      context.handle(
        _lastSourceMeta,
        lastSource.isAcceptableOrUnknown(data['last_source']!, _lastSourceMeta),
      );
    }
    if (data.containsKey('notes')) {
      context.handle(
        _notesMeta,
        notes.isAcceptableOrUnknown(data['notes']!, _notesMeta),
      );
    }
    return context;
  }

  @override
  Set<GeneratedColumn> get $primaryKey => {pokemonId};
  @override
  PokemonProgressRow map(Map<String, dynamic> data, {String? tablePrefix}) {
    final effectivePrefix = tablePrefix != null ? '$tablePrefix.' : '';
    return PokemonProgressRow(
      pokemonId: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}pokemon_id'],
      )!,
      seen: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}seen'],
      )!,
      caught: attachedDatabase.typeMapping.read(
        DriftSqlType.bool,
        data['${effectivePrefix}caught'],
      )!,
      seenCount: attachedDatabase.typeMapping.read(
        DriftSqlType.int,
        data['${effectivePrefix}seen_count'],
      )!,
      firstSeenAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}first_seen_at'],
      ),
      caughtAt: attachedDatabase.typeMapping.read(
        DriftSqlType.dateTime,
        data['${effectivePrefix}caught_at'],
      ),
      lastSource: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}last_source'],
      ),
      notes: attachedDatabase.typeMapping.read(
        DriftSqlType.string,
        data['${effectivePrefix}notes'],
      ),
    );
  }

  @override
  $PokemonProgressTable createAlias(String alias) {
    return $PokemonProgressTable(attachedDatabase, alias);
  }
}

class PokemonProgressRow extends DataClass
    implements Insertable<PokemonProgressRow> {
  final int pokemonId;
  final bool seen;
  final bool caught;
  final int seenCount;
  final DateTime? firstSeenAt;
  final DateTime? caughtAt;
  final String? lastSource;
  final String? notes;
  const PokemonProgressRow({
    required this.pokemonId,
    required this.seen,
    required this.caught,
    required this.seenCount,
    this.firstSeenAt,
    this.caughtAt,
    this.lastSource,
    this.notes,
  });
  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    map['pokemon_id'] = Variable<int>(pokemonId);
    map['seen'] = Variable<bool>(seen);
    map['caught'] = Variable<bool>(caught);
    map['seen_count'] = Variable<int>(seenCount);
    if (!nullToAbsent || firstSeenAt != null) {
      map['first_seen_at'] = Variable<DateTime>(firstSeenAt);
    }
    if (!nullToAbsent || caughtAt != null) {
      map['caught_at'] = Variable<DateTime>(caughtAt);
    }
    if (!nullToAbsent || lastSource != null) {
      map['last_source'] = Variable<String>(lastSource);
    }
    if (!nullToAbsent || notes != null) {
      map['notes'] = Variable<String>(notes);
    }
    return map;
  }

  PokemonProgressCompanion toCompanion(bool nullToAbsent) {
    return PokemonProgressCompanion(
      pokemonId: Value(pokemonId),
      seen: Value(seen),
      caught: Value(caught),
      seenCount: Value(seenCount),
      firstSeenAt: firstSeenAt == null && nullToAbsent
          ? const Value.absent()
          : Value(firstSeenAt),
      caughtAt: caughtAt == null && nullToAbsent
          ? const Value.absent()
          : Value(caughtAt),
      lastSource: lastSource == null && nullToAbsent
          ? const Value.absent()
          : Value(lastSource),
      notes: notes == null && nullToAbsent
          ? const Value.absent()
          : Value(notes),
    );
  }

  factory PokemonProgressRow.fromJson(
    Map<String, dynamic> json, {
    ValueSerializer? serializer,
  }) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return PokemonProgressRow(
      pokemonId: serializer.fromJson<int>(json['pokemonId']),
      seen: serializer.fromJson<bool>(json['seen']),
      caught: serializer.fromJson<bool>(json['caught']),
      seenCount: serializer.fromJson<int>(json['seenCount']),
      firstSeenAt: serializer.fromJson<DateTime?>(json['firstSeenAt']),
      caughtAt: serializer.fromJson<DateTime?>(json['caughtAt']),
      lastSource: serializer.fromJson<String?>(json['lastSource']),
      notes: serializer.fromJson<String?>(json['notes']),
    );
  }
  @override
  Map<String, dynamic> toJson({ValueSerializer? serializer}) {
    serializer ??= driftRuntimeOptions.defaultSerializer;
    return <String, dynamic>{
      'pokemonId': serializer.toJson<int>(pokemonId),
      'seen': serializer.toJson<bool>(seen),
      'caught': serializer.toJson<bool>(caught),
      'seenCount': serializer.toJson<int>(seenCount),
      'firstSeenAt': serializer.toJson<DateTime?>(firstSeenAt),
      'caughtAt': serializer.toJson<DateTime?>(caughtAt),
      'lastSource': serializer.toJson<String?>(lastSource),
      'notes': serializer.toJson<String?>(notes),
    };
  }

  PokemonProgressRow copyWith({
    int? pokemonId,
    bool? seen,
    bool? caught,
    int? seenCount,
    Value<DateTime?> firstSeenAt = const Value.absent(),
    Value<DateTime?> caughtAt = const Value.absent(),
    Value<String?> lastSource = const Value.absent(),
    Value<String?> notes = const Value.absent(),
  }) => PokemonProgressRow(
    pokemonId: pokemonId ?? this.pokemonId,
    seen: seen ?? this.seen,
    caught: caught ?? this.caught,
    seenCount: seenCount ?? this.seenCount,
    firstSeenAt: firstSeenAt.present ? firstSeenAt.value : this.firstSeenAt,
    caughtAt: caughtAt.present ? caughtAt.value : this.caughtAt,
    lastSource: lastSource.present ? lastSource.value : this.lastSource,
    notes: notes.present ? notes.value : this.notes,
  );
  PokemonProgressRow copyWithCompanion(PokemonProgressCompanion data) {
    return PokemonProgressRow(
      pokemonId: data.pokemonId.present ? data.pokemonId.value : this.pokemonId,
      seen: data.seen.present ? data.seen.value : this.seen,
      caught: data.caught.present ? data.caught.value : this.caught,
      seenCount: data.seenCount.present ? data.seenCount.value : this.seenCount,
      firstSeenAt: data.firstSeenAt.present
          ? data.firstSeenAt.value
          : this.firstSeenAt,
      caughtAt: data.caughtAt.present ? data.caughtAt.value : this.caughtAt,
      lastSource: data.lastSource.present
          ? data.lastSource.value
          : this.lastSource,
      notes: data.notes.present ? data.notes.value : this.notes,
    );
  }

  @override
  String toString() {
    return (StringBuffer('PokemonProgressRow(')
          ..write('pokemonId: $pokemonId, ')
          ..write('seen: $seen, ')
          ..write('caught: $caught, ')
          ..write('seenCount: $seenCount, ')
          ..write('firstSeenAt: $firstSeenAt, ')
          ..write('caughtAt: $caughtAt, ')
          ..write('lastSource: $lastSource, ')
          ..write('notes: $notes')
          ..write(')'))
        .toString();
  }

  @override
  int get hashCode => Object.hash(
    pokemonId,
    seen,
    caught,
    seenCount,
    firstSeenAt,
    caughtAt,
    lastSource,
    notes,
  );
  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      (other is PokemonProgressRow &&
          other.pokemonId == this.pokemonId &&
          other.seen == this.seen &&
          other.caught == this.caught &&
          other.seenCount == this.seenCount &&
          other.firstSeenAt == this.firstSeenAt &&
          other.caughtAt == this.caughtAt &&
          other.lastSource == this.lastSource &&
          other.notes == this.notes);
}

class PokemonProgressCompanion extends UpdateCompanion<PokemonProgressRow> {
  final Value<int> pokemonId;
  final Value<bool> seen;
  final Value<bool> caught;
  final Value<int> seenCount;
  final Value<DateTime?> firstSeenAt;
  final Value<DateTime?> caughtAt;
  final Value<String?> lastSource;
  final Value<String?> notes;
  const PokemonProgressCompanion({
    this.pokemonId = const Value.absent(),
    this.seen = const Value.absent(),
    this.caught = const Value.absent(),
    this.seenCount = const Value.absent(),
    this.firstSeenAt = const Value.absent(),
    this.caughtAt = const Value.absent(),
    this.lastSource = const Value.absent(),
    this.notes = const Value.absent(),
  });
  PokemonProgressCompanion.insert({
    this.pokemonId = const Value.absent(),
    this.seen = const Value.absent(),
    this.caught = const Value.absent(),
    this.seenCount = const Value.absent(),
    this.firstSeenAt = const Value.absent(),
    this.caughtAt = const Value.absent(),
    this.lastSource = const Value.absent(),
    this.notes = const Value.absent(),
  });
  static Insertable<PokemonProgressRow> custom({
    Expression<int>? pokemonId,
    Expression<bool>? seen,
    Expression<bool>? caught,
    Expression<int>? seenCount,
    Expression<DateTime>? firstSeenAt,
    Expression<DateTime>? caughtAt,
    Expression<String>? lastSource,
    Expression<String>? notes,
  }) {
    return RawValuesInsertable({
      if (pokemonId != null) 'pokemon_id': pokemonId,
      if (seen != null) 'seen': seen,
      if (caught != null) 'caught': caught,
      if (seenCount != null) 'seen_count': seenCount,
      if (firstSeenAt != null) 'first_seen_at': firstSeenAt,
      if (caughtAt != null) 'caught_at': caughtAt,
      if (lastSource != null) 'last_source': lastSource,
      if (notes != null) 'notes': notes,
    });
  }

  PokemonProgressCompanion copyWith({
    Value<int>? pokemonId,
    Value<bool>? seen,
    Value<bool>? caught,
    Value<int>? seenCount,
    Value<DateTime?>? firstSeenAt,
    Value<DateTime?>? caughtAt,
    Value<String?>? lastSource,
    Value<String?>? notes,
  }) {
    return PokemonProgressCompanion(
      pokemonId: pokemonId ?? this.pokemonId,
      seen: seen ?? this.seen,
      caught: caught ?? this.caught,
      seenCount: seenCount ?? this.seenCount,
      firstSeenAt: firstSeenAt ?? this.firstSeenAt,
      caughtAt: caughtAt ?? this.caughtAt,
      lastSource: lastSource ?? this.lastSource,
      notes: notes ?? this.notes,
    );
  }

  @override
  Map<String, Expression> toColumns(bool nullToAbsent) {
    final map = <String, Expression>{};
    if (pokemonId.present) {
      map['pokemon_id'] = Variable<int>(pokemonId.value);
    }
    if (seen.present) {
      map['seen'] = Variable<bool>(seen.value);
    }
    if (caught.present) {
      map['caught'] = Variable<bool>(caught.value);
    }
    if (seenCount.present) {
      map['seen_count'] = Variable<int>(seenCount.value);
    }
    if (firstSeenAt.present) {
      map['first_seen_at'] = Variable<DateTime>(firstSeenAt.value);
    }
    if (caughtAt.present) {
      map['caught_at'] = Variable<DateTime>(caughtAt.value);
    }
    if (lastSource.present) {
      map['last_source'] = Variable<String>(lastSource.value);
    }
    if (notes.present) {
      map['notes'] = Variable<String>(notes.value);
    }
    return map;
  }

  @override
  String toString() {
    return (StringBuffer('PokemonProgressCompanion(')
          ..write('pokemonId: $pokemonId, ')
          ..write('seen: $seen, ')
          ..write('caught: $caught, ')
          ..write('seenCount: $seenCount, ')
          ..write('firstSeenAt: $firstSeenAt, ')
          ..write('caughtAt: $caughtAt, ')
          ..write('lastSource: $lastSource, ')
          ..write('notes: $notes')
          ..write(')'))
        .toString();
  }
}

abstract class _$PokedexDatabase extends GeneratedDatabase {
  _$PokedexDatabase(QueryExecutor e) : super(e);
  $PokedexDatabaseManager get managers => $PokedexDatabaseManager(this);
  late final $PokemonProgressTable pokemonProgress = $PokemonProgressTable(
    this,
  );
  @override
  Iterable<TableInfo<Table, Object?>> get allTables =>
      allSchemaEntities.whereType<TableInfo<Table, Object?>>();
  @override
  List<DatabaseSchemaEntity> get allSchemaEntities => [pokemonProgress];
}

typedef $$PokemonProgressTableCreateCompanionBuilder =
    PokemonProgressCompanion Function({
      Value<int> pokemonId,
      Value<bool> seen,
      Value<bool> caught,
      Value<int> seenCount,
      Value<DateTime?> firstSeenAt,
      Value<DateTime?> caughtAt,
      Value<String?> lastSource,
      Value<String?> notes,
    });
typedef $$PokemonProgressTableUpdateCompanionBuilder =
    PokemonProgressCompanion Function({
      Value<int> pokemonId,
      Value<bool> seen,
      Value<bool> caught,
      Value<int> seenCount,
      Value<DateTime?> firstSeenAt,
      Value<DateTime?> caughtAt,
      Value<String?> lastSource,
      Value<String?> notes,
    });

class $$PokemonProgressTableFilterComposer
    extends Composer<_$PokedexDatabase, $PokemonProgressTable> {
  $$PokemonProgressTableFilterComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnFilters<int> get pokemonId => $composableBuilder(
    column: $table.pokemonId,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get seen => $composableBuilder(
    column: $table.seen,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<bool> get caught => $composableBuilder(
    column: $table.caught,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<int> get seenCount => $composableBuilder(
    column: $table.seenCount,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<DateTime> get caughtAt => $composableBuilder(
    column: $table.caughtAt,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get lastSource => $composableBuilder(
    column: $table.lastSource,
    builder: (column) => ColumnFilters(column),
  );

  ColumnFilters<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnFilters(column),
  );
}

class $$PokemonProgressTableOrderingComposer
    extends Composer<_$PokedexDatabase, $PokemonProgressTable> {
  $$PokemonProgressTableOrderingComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  ColumnOrderings<int> get pokemonId => $composableBuilder(
    column: $table.pokemonId,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get seen => $composableBuilder(
    column: $table.seen,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<bool> get caught => $composableBuilder(
    column: $table.caught,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<int> get seenCount => $composableBuilder(
    column: $table.seenCount,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<DateTime> get caughtAt => $composableBuilder(
    column: $table.caughtAt,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get lastSource => $composableBuilder(
    column: $table.lastSource,
    builder: (column) => ColumnOrderings(column),
  );

  ColumnOrderings<String> get notes => $composableBuilder(
    column: $table.notes,
    builder: (column) => ColumnOrderings(column),
  );
}

class $$PokemonProgressTableAnnotationComposer
    extends Composer<_$PokedexDatabase, $PokemonProgressTable> {
  $$PokemonProgressTableAnnotationComposer({
    required super.$db,
    required super.$table,
    super.joinBuilder,
    super.$addJoinBuilderToRootComposer,
    super.$removeJoinBuilderFromRootComposer,
  });
  GeneratedColumn<int> get pokemonId =>
      $composableBuilder(column: $table.pokemonId, builder: (column) => column);

  GeneratedColumn<bool> get seen =>
      $composableBuilder(column: $table.seen, builder: (column) => column);

  GeneratedColumn<bool> get caught =>
      $composableBuilder(column: $table.caught, builder: (column) => column);

  GeneratedColumn<int> get seenCount =>
      $composableBuilder(column: $table.seenCount, builder: (column) => column);

  GeneratedColumn<DateTime> get firstSeenAt => $composableBuilder(
    column: $table.firstSeenAt,
    builder: (column) => column,
  );

  GeneratedColumn<DateTime> get caughtAt =>
      $composableBuilder(column: $table.caughtAt, builder: (column) => column);

  GeneratedColumn<String> get lastSource => $composableBuilder(
    column: $table.lastSource,
    builder: (column) => column,
  );

  GeneratedColumn<String> get notes =>
      $composableBuilder(column: $table.notes, builder: (column) => column);
}

class $$PokemonProgressTableTableManager
    extends
        RootTableManager<
          _$PokedexDatabase,
          $PokemonProgressTable,
          PokemonProgressRow,
          $$PokemonProgressTableFilterComposer,
          $$PokemonProgressTableOrderingComposer,
          $$PokemonProgressTableAnnotationComposer,
          $$PokemonProgressTableCreateCompanionBuilder,
          $$PokemonProgressTableUpdateCompanionBuilder,
          (
            PokemonProgressRow,
            BaseReferences<
              _$PokedexDatabase,
              $PokemonProgressTable,
              PokemonProgressRow
            >,
          ),
          PokemonProgressRow,
          PrefetchHooks Function()
        > {
  $$PokemonProgressTableTableManager(
    _$PokedexDatabase db,
    $PokemonProgressTable table,
  ) : super(
        TableManagerState(
          db: db,
          table: table,
          createFilteringComposer: () =>
              $$PokemonProgressTableFilterComposer($db: db, $table: table),
          createOrderingComposer: () =>
              $$PokemonProgressTableOrderingComposer($db: db, $table: table),
          createComputedFieldComposer: () =>
              $$PokemonProgressTableAnnotationComposer($db: db, $table: table),
          updateCompanionCallback:
              ({
                Value<int> pokemonId = const Value.absent(),
                Value<bool> seen = const Value.absent(),
                Value<bool> caught = const Value.absent(),
                Value<int> seenCount = const Value.absent(),
                Value<DateTime?> firstSeenAt = const Value.absent(),
                Value<DateTime?> caughtAt = const Value.absent(),
                Value<String?> lastSource = const Value.absent(),
                Value<String?> notes = const Value.absent(),
              }) => PokemonProgressCompanion(
                pokemonId: pokemonId,
                seen: seen,
                caught: caught,
                seenCount: seenCount,
                firstSeenAt: firstSeenAt,
                caughtAt: caughtAt,
                lastSource: lastSource,
                notes: notes,
              ),
          createCompanionCallback:
              ({
                Value<int> pokemonId = const Value.absent(),
                Value<bool> seen = const Value.absent(),
                Value<bool> caught = const Value.absent(),
                Value<int> seenCount = const Value.absent(),
                Value<DateTime?> firstSeenAt = const Value.absent(),
                Value<DateTime?> caughtAt = const Value.absent(),
                Value<String?> lastSource = const Value.absent(),
                Value<String?> notes = const Value.absent(),
              }) => PokemonProgressCompanion.insert(
                pokemonId: pokemonId,
                seen: seen,
                caught: caught,
                seenCount: seenCount,
                firstSeenAt: firstSeenAt,
                caughtAt: caughtAt,
                lastSource: lastSource,
                notes: notes,
              ),
          withReferenceMapper: (p0) => p0
              .map(
                (e) => (
                  e.readTable<$PokemonProgressTable, PokemonProgressRow>(table),
                  BaseReferences<
                    _$PokedexDatabase,
                    $PokemonProgressTable,
                    PokemonProgressRow
                  >(db, table, e),
                ),
              )
              .toList(),
          prefetchHooksCallback: null,
        ),
      );
}

typedef $$PokemonProgressTableProcessedTableManager =
    ProcessedTableManager<
      _$PokedexDatabase,
      $PokemonProgressTable,
      PokemonProgressRow,
      $$PokemonProgressTableFilterComposer,
      $$PokemonProgressTableOrderingComposer,
      $$PokemonProgressTableAnnotationComposer,
      $$PokemonProgressTableCreateCompanionBuilder,
      $$PokemonProgressTableUpdateCompanionBuilder,
      (
        PokemonProgressRow,
        BaseReferences<
          _$PokedexDatabase,
          $PokemonProgressTable,
          PokemonProgressRow
        >,
      ),
      PokemonProgressRow,
      PrefetchHooks Function()
    >;

class $PokedexDatabaseManager {
  final _$PokedexDatabase _db;
  $PokedexDatabaseManager(this._db);
  $$PokemonProgressTableTableManager get pokemonProgress =>
      $$PokemonProgressTableTableManager(_db, _db.pokemonProgress);
}

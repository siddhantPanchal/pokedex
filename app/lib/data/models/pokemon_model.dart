import 'package:flutter/foundation.dart';

/// Controls whether Pokémon artwork displays official Ken Sugimori-style art or 1996 Red/Blue sprites.
enum SpriteMode {
  official,
  pixel;

  String get label => switch (this) {
        SpriteMode.official => 'OFFICIAL',
        SpriteMode.pixel => '1996 PIXEL',
      };
}

/// Discovery state for a Kanto Pokédex entry.
enum PokemonDiscoveryStatus {
  unknown,
  seen,
  caught,
}

/// Base stats for a Gen-1 Kanto Pokémon.
@immutable
class PokemonBaseStats {
  const PokemonBaseStats({
    required this.hp,
    required this.atk,
    required this.def,
    required this.spAtk,
    required this.spDef,
    required this.spd,
  });

  factory PokemonBaseStats.fromJson(Map<String, dynamic> json) {
    return PokemonBaseStats(
      hp: _readInt(json['hp']),
      atk: _readInt(json['atk'] ?? json['attack']),
      def: _readInt(json['def'] ?? json['defense']),
      spAtk: _readInt(json['sp_atk'] ?? json['special_attack']),
      spDef: _readInt(json['sp_def'] ?? json['special_defense']),
      spd: _readInt(json['spd'] ?? json['speed']),
    );
  }

  final int hp;
  final int atk;
  final int def;
  final int spAtk;
  final int spDef;
  final int spd;

  int get total => hp + atk + def + spAtk + spDef + spd;

  Map<String, dynamic> toJson() => {
        'hp': hp,
        'atk': atk,
        'def': def,
        'sp_atk': spAtk,
        'sp_def': spDef,
        'spd': spd,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PokemonBaseStats &&
            hp == other.hp &&
            atk == other.atk &&
            def == other.def &&
            spAtk == other.spAtk &&
            spDef == other.spDef &&
            spd == other.spd;
  }

  @override
  int get hashCode => Object.hash(hp, atk, def, spAtk, spDef, spd);
}

/// A single Kanto evolution stage inside a Pokémon's evolution chain.
@immutable
class PokemonEvolutionStage {
  const PokemonEvolutionStage({
    required this.id,
    required this.name,
    required this.stage,
    required this.trigger,
    this.fromId,
  });

  factory PokemonEvolutionStage.fromJson(Map<String, dynamic> json) {
    return PokemonEvolutionStage(
      id: _readInt(json['id']),
      name: (json['name'] ?? '').toString(),
      stage: _readInt(json['stage'], fallback: 1),
      trigger: (json['trigger'] ?? 'Base').toString(),
      fromId: json['from_id'] == null ? null : _readInt(json['from_id']),
    );
  }

  final int id;
  final String name;
  final int stage;
  final String trigger;
  final int? fromId;

  String get paddedId => '#${id.toString().padLeft(3, '0')}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'stage': stage,
        'trigger': trigger,
        'from_id': fromId,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PokemonEvolutionStage &&
            id == other.id &&
            name == other.name &&
            stage == other.stage &&
            trigger == other.trigger &&
            fromId == other.fromId;
  }

  @override
  int get hashCode => Object.hash(id, name, stage, trigger, fromId);
}

/// Immutable Gen-1 Kanto Pokémon catalog record (`#001`–`#151`).
@immutable
class PokemonModel {
  const PokemonModel({
    required this.id,
    required this.name,
    required this.genus,
    required this.types,
    required this.heightM,
    required this.weightKg,
    required this.baseStats,
    required this.flavorTextRedBlue,
    required this.flavorTextYellow,
    required this.evolutionChain,
    required this.habitat,
    required this.notableMoves,
  });

  factory PokemonModel.fromJson(Map<String, dynamic> json) {
    final rawTypes = (json['types'] as List<dynamic>? ?? const [])
        .map((e) => e.toString())
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    final rawStats = json['base_stats'];
    final stats = rawStats is Map<String, dynamic>
        ? PokemonBaseStats.fromJson(rawStats)
        : rawStats is Map
            ? PokemonBaseStats.fromJson(Map<String, dynamic>.from(rawStats))
            : const PokemonBaseStats(
                hp: 0,
                atk: 0,
                def: 0,
                spAtk: 0,
                spDef: 0,
                spd: 0,
              );

    final rawEvolution = json['evolution_chain'] as List<dynamic>? ?? const [];
    final evolutionStages = <PokemonEvolutionStage>[];
    for (final stageItem in rawEvolution) {
      if (stageItem is Map<String, dynamic>) {
        evolutionStages.add(PokemonEvolutionStage.fromJson(stageItem));
      } else if (stageItem is Map) {
        evolutionStages.add(
          PokemonEvolutionStage.fromJson(Map<String, dynamic>.from(stageItem)),
        );
      }
    }

    final rawMoves = (json['notable_moves'] as List<dynamic>? ?? const [])
        .map((e) {
          if (e is Map) {
            return (e['name'] ?? '').toString();
          }
          return e.toString();
        })
        .where((e) => e.isNotEmpty)
        .toList(growable: false);

    return PokemonModel(
      id: _readInt(json['id']),
      name: (json['name'] ?? '').toString(),
      genus: (json['genus'] ?? '').toString(),
      types: List.unmodifiable(rawTypes),
      heightM: _readDouble(json['height_m']),
      weightKg: _readDouble(json['weight_kg']),
      baseStats: stats,
      flavorTextRedBlue: (json['flavor_text_red_blue'] ?? '').toString(),
      flavorTextYellow: (json['flavor_text_yellow'] ?? '').toString(),
      evolutionChain: List.unmodifiable(evolutionStages),
      habitat: (json['habitat'] ?? 'Unknown').toString(),
      notableMoves: List.unmodifiable(rawMoves),
    );
  }

  final int id;
  final String name;
  final String genus;
  final List<String> types;
  final double heightM;
  final double weightKg;
  final PokemonBaseStats baseStats;
  final String flavorTextRedBlue;
  final String flavorTextYellow;
  final List<PokemonEvolutionStage> evolutionChain;
  final String habitat;
  final List<String> notableMoves;

  /// Canonical `#001`–`#151` display index.
  String get paddedId => '#${id.toString().padLeft(3, '0')}';

  /// Asset path for official artwork (`assets/images/official/<id>.png`) or
  /// 1996 Red/Blue pixel sprite (`assets/images/pixel/<id>.png`).
  String spriteAssetPath(SpriteMode mode) => switch (mode) {
        SpriteMode.official => 'assets/images/official/$id.png',
        SpriteMode.pixel => 'assets/images/pixel/$id.png',
      };

  /// Asset path for the 8-bit Pokémon cry (`assets/audio/cries/<id>.ogg`).
  String get cryAssetPath => 'assets/audio/cries/$id.ogg';

  /// Relative path expected by `AudioPlayer` `AssetSource` (`audio/cries/<id>.ogg`).
  String get cryAudioSourcePath => 'audio/cries/$id.ogg';

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'genus': genus,
        'types': types,
        'height_m': heightM,
        'weight_kg': weightKg,
        'base_stats': baseStats.toJson(),
        'flavor_text_red_blue': flavorTextRedBlue,
        'flavor_text_yellow': flavorTextYellow,
        'evolution_chain': evolutionChain.map((e) => e.toJson()).toList(),
        'habitat': habitat,
        'notable_moves': notableMoves,
      };

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PokemonModel &&
            id == other.id &&
            name == other.name &&
            genus == other.genus;
  }

  @override
  int get hashCode => Object.hash(id, name, genus);
}

/// Persisted discovery progress for a single Kanto Pokémon.
@immutable
class PokemonProgressRecord {
  const PokemonProgressRecord({
    required this.pokemonId,
    this.seen = false,
    this.caught = false,
    this.seenCount = 0,
    this.firstSeenAt,
    this.caughtAt,
    this.lastSource,
    this.notes,
  });

  final int pokemonId;
  final bool seen;
  final bool caught;
  final int seenCount;
  final DateTime? firstSeenAt;
  final DateTime? caughtAt;
  final String? lastSource;
  final String? notes;

  PokemonDiscoveryStatus get status {
    if (caught) return PokemonDiscoveryStatus.caught;
    if (seen) return PokemonDiscoveryStatus.seen;
    return PokemonDiscoveryStatus.unknown;
  }

  bool get isDiscovered => seen || caught;

  PokemonProgressRecord copyWith({
    int? pokemonId,
    bool? seen,
    bool? caught,
    int? seenCount,
    DateTime? firstSeenAt,
    DateTime? caughtAt,
    String? lastSource,
    String? notes,
  }) {
    return PokemonProgressRecord(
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
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is PokemonProgressRecord &&
            pokemonId == other.pokemonId &&
            seen == other.seen &&
            caught == other.caught &&
            seenCount == other.seenCount &&
            firstSeenAt == other.firstSeenAt &&
            caughtAt == other.caughtAt &&
            lastSource == other.lastSource &&
            notes == other.notes;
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
}

/// Combined catalog data + persisted progress for UI rendering.
@immutable
class PokemonEntry {
  const PokemonEntry({
    required this.pokemon,
    required this.progress,
  });

  final PokemonModel pokemon;
  final PokemonProgressRecord progress;

  int get id => pokemon.id;
  bool get isSeen => progress.seen || progress.caught;
  bool get isCaught => progress.caught;
  bool get isUnknown => !isSeen;
  PokemonDiscoveryStatus get status => progress.status;

  /// Returns true when [fieldMode] is disabled (Researcher Mode) or the entry
  /// has been seen/caught.
  bool isRevealed({required bool fieldMode}) => !fieldMode || isSeen;
}

int _readInt(dynamic value, {int fallback = 0}) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  if (value is String) return int.tryParse(value) ?? fallback;
  return fallback;
}

double _readDouble(dynamic value, {double fallback = 0.0}) {
  if (value is double) return value;
  if (value is num) return value.toDouble();
  if (value is String) return double.tryParse(value) ?? fallback;
  return fallback;
}

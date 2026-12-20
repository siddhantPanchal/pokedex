import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Detail sub-tabs inside the Pokédex entry view, toggled via D-Pad Left/Right
/// or direct tap (`INFO | STATS | MOVES | EVO`).
enum PokedexDetailTab {
  info('info', 'INFO'),
  stats('stats', 'STATS'),
  moves('moves', 'MOVES'),
  evo('evo', 'EVO');

  const PokedexDetailTab(this.keyName, this.label);

  final String keyName;
  final String label;

  static PokedexDetailTab fromKey(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final tab in values) {
      if (tab.keyName == normalized) return tab;
    }
    return PokedexDetailTab.info;
  }
}

class PokedexDetailTabNotifier extends Notifier<PokedexDetailTab> {
  @override
  PokedexDetailTab build() => PokedexDetailTab.info;

  void select(PokedexDetailTab tab) => state = tab;

  void selectByKey(String key) => state = PokedexDetailTab.fromKey(key);

  void step(int delta) {
    const tabs = PokedexDetailTab.values;
    final nextIndex = (state.index + delta) % tabs.length;
    state = tabs[nextIndex < 0 ? nextIndex + tabs.length : nextIndex];
  }
}

final pokedexDetailTabProvider =
    NotifierProvider<PokedexDetailTabNotifier, PokedexDetailTab>(
  PokedexDetailTabNotifier.new,
);

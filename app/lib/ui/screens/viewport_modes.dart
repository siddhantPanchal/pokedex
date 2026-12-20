import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/audio/pokedex_sfx_service.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/pokedex_theme.dart';
import '../../data/models/pokemon_model.dart';
import '../../data/repositories/pokedex_repository.dart';
import '../pokedex_ui_state.dart';

/// Content rendered inside the recessed `#DEDEDE` CRT viewport bezel for all
/// four Pokédex shell modes (`scanner`, `dex`, `voice`, `settings`).
class PokedexViewportModes extends ConsumerWidget {
  const PokedexViewportModes({
    super.key,
    this.scannerViewportBuilder,
    this.onTriggerScan,
    this.onToggleVoice,
    this.onPushToTalkStart,
    this.onPushToTalkEnd,
    this.onSendTextPrompt,
    this.activeDetailTab,
    this.onDetailTabChanged,
    this.scrollController,
  });

  final WidgetBuilder? scannerViewportBuilder;
  final VoidCallback? onTriggerScan;
  final VoidCallback? onToggleVoice;
  final VoidCallback? onPushToTalkStart;
  final VoidCallback? onPushToTalkEnd;
  final ValueChanged<String>? onSendTextPrompt;
  final PokedexDetailTab? activeDetailTab;
  final ValueChanged<PokedexDetailTab>? onDetailTabChanged;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeTab = ref.watch(activePokedexTabProvider);
    return switch (activeTab) {
      PokedexShellTab.scanner => _ScannerModeViewport(
          scannerViewportBuilder: scannerViewportBuilder,
          onTriggerScan: onTriggerScan,
        ),
      PokedexShellTab.dex => _DexModeViewport(
          activeDetailTab:
              activeDetailTab ?? ref.watch(pokedexDetailTabProvider),
          onDetailTabChanged: onDetailTabChanged ??
              (tab) => ref.read(pokedexDetailTabProvider.notifier).select(tab),
          scrollController: scrollController,
        ),
      PokedexShellTab.voice => _VoiceConsoleViewport(
          onToggleVoice: onToggleVoice,
          onPushToTalkStart: onPushToTalkStart,
          onPushToTalkEnd: onPushToTalkEnd,
          onSendTextPrompt: onSendTextPrompt,
          scrollController: scrollController,
        ),
      PokedexShellTab.settings => _SettingsModeViewport(
          scrollController: scrollController,
        ),
    };
  }
}

void _playUiFeedback(WidgetRef ref, {PokedexSfx sfx = PokedexSfx.beep}) {
  HapticFeedback.lightImpact();
  ref.read(pokedexSfxServiceProvider).playSfx(sfx);
}

// =============================================================================
// 1. Scanner Mode (PokedexShellTab.scanner)
// =============================================================================

class _ScannerModeViewport extends ConsumerWidget {
  const _ScannerModeViewport({
    required this.scannerViewportBuilder,
    required this.onTriggerScan,
  });

  final WidgetBuilder? scannerViewportBuilder;
  final VoidCallback? onTriggerScan;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scannerState = ref.watch(scannerStatusProvider);
    final detection = scannerState.activeDetection;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(5),
            child: scannerViewportBuilder != null
                ? scannerViewportBuilder!(context)
                : _ScannerStandbyPlaceholder(scannerState: scannerState),
          ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            color: PokedexColors.crtScreenDeep,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: PokedexColors.crtInkMuted.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: scannerState.lastError != null
                      ? PokedexColors.ledRed
                      : scannerState.isScanning
                          ? PokedexColors.ledYellow
                          : PokedexColors.ledGreen,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  scannerState.statusMessage,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PokedexTypography.pressStart2P(
                    size: 7.5,
                    color: PokedexColors.crtGreen,
                  ),
                ),
              ),
              if (detection != null && detection.isValidGen1) ...[
                const SizedBox(width: 6),
                _MiniCrtButton(
                  key: const ValueKey('scanner_open_entry_button'),
                  label: 'OPEN #${detection.pokemonId.toString().padLeft(3, '0')}',
                  color: PokedexColors.sensorBlueDark,
                  onTap: () {
                    _playUiFeedback(ref);
                    ref
                        .read(selectedPokemonIdProvider.notifier)
                        .select(detection.pokemonId);
                    ref
                        .read(activePokedexTabProvider.notifier)
                        .selectTab(PokedexShellTab.dex);
                  },
                ),
              ],
              const SizedBox(width: 6),
              _MiniCrtButton(
                key: const ValueKey('scanner_quick_scan_button'),
                label: scannerState.isScanning ? 'LOCKING' : 'SCAN',
                color: PokedexColors.pokedexRed,
                onTap: () {
                  _playUiFeedback(ref, sfx: PokedexSfx.scan);
                  onTriggerScan?.call();
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _ScannerStandbyPlaceholder extends StatelessWidget {
  const _ScannerStandbyPlaceholder({required this.scannerState});

  final ScannerStatusState scannerState;

  @override
  Widget build(BuildContext context) {
    final detection = scannerState.activeDetection;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxHeight < 150;
        return Container(
          key: const ValueKey('scanner_placeholder_viewport'),
          decoration: BoxDecoration(
            color: const Color(0xFF0E1711),
            border: Border.all(
              color: PokedexColors.crtInkMuted.withValues(alpha: 0.4),
            ),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _ReticlePainter(
                  accentColor: scannerState.isScanning
                      ? PokedexColors.ledYellow
                      : PokedexColors.sensorBlue,
                ),
              ),
              Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.center_focus_strong,
                        size: compact ? 24 : 34,
                        color: scannerState.isScanning
                            ? PokedexColors.ledYellow
                            : PokedexColors.sensorBlueGlow,
                      ),
                      SizedBox(height: compact ? 4 : 8),
                      Text(
                        detection != null
                            ? '#${detection.pokemonId.toString().padLeft(3, '0')} ${detection.name.toUpperCase()}'
                            : 'OPTICAL SCANNER READY',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: PokedexTypography.pressStart2P(
                          size: compact ? 8 : 9.5,
                          color: PokedexColors.crtInkLight,
                        ),
                      ),
                      if (!compact) ...[
                        const SizedBox(height: 4),
                        Text(
                          scannerState.lastError ??
                              'PRESS A OR SCAN TO IDENTIFY KANTO SPECIES',
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: PokedexTypography.vt323(
                            size: 16,
                            color: PokedexColors.crtInkMuted,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _ReticlePainter extends CustomPainter {
  const _ReticlePainter({required this.accentColor});

  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = accentColor.withValues(alpha: 0.65)
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    const pad = 12.0;
    const len = 14.0;
    final r = Rect.fromLTWH(pad, pad, size.width - pad * 2, size.height - pad * 2);
    if (r.width <= 0 || r.height <= 0) return;

    // Top-left
    canvas.drawLine(r.topLeft, r.topLeft + const Offset(len, 0), paint);
    canvas.drawLine(r.topLeft, r.topLeft + const Offset(0, len), paint);
    // Top-right
    canvas.drawLine(r.topRight, r.topRight + const Offset(-len, 0), paint);
    canvas.drawLine(r.topRight, r.topRight + const Offset(0, len), paint);
    // Bottom-left
    canvas.drawLine(r.bottomLeft, r.bottomLeft + const Offset(len, 0), paint);
    canvas.drawLine(r.bottomLeft, r.bottomLeft + const Offset(0, -len), paint);
    // Bottom-right
    canvas.drawLine(r.bottomRight, r.bottomRight + const Offset(-len, 0), paint);
    canvas.drawLine(r.bottomRight, r.bottomRight + const Offset(0, -len), paint);
  }

  @override
  bool shouldRepaint(covariant _ReticlePainter oldDelegate) =>
      oldDelegate.accentColor != accentColor;
}

// =============================================================================
// 2. Dex Entry & Directory Mode (PokedexShellTab.dex)
// =============================================================================

class _DexModeViewport extends ConsumerWidget {
  const _DexModeViewport({
    required this.activeDetailTab,
    required this.onDetailTabChanged,
    this.scrollController,
  });

  final PokedexDetailTab activeDetailTab;
  final ValueChanged<PokedexDetailTab> onDetailTabChanged;
  final ScrollController? scrollController;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedId = ref.watch(selectedPokemonIdProvider);
    if (selectedId == null) {
      return _DexDirectoryView(scrollController: scrollController);
    }
    return _DexEntryDetailView(
      pokemonId: selectedId,
      activeDetailTab: activeDetailTab,
      onDetailTabChanged: onDetailTabChanged,
    );
  }
}

class _DexDirectoryView extends ConsumerStatefulWidget {
  const _DexDirectoryView({this.scrollController});

  final ScrollController? scrollController;

  @override
  ConsumerState<_DexDirectoryView> createState() => _DexDirectoryViewState();
}

class _DexDirectoryViewState extends ConsumerState<_DexDirectoryView> {
  late final TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    _searchController = TextEditingController(
      text: ref.read(pokedexSearchQueryProvider),
    );
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final seenCount = ref.watch(seenCountProvider).value ?? 0;
    final caughtCount = ref.watch(caughtCountProvider).value ?? 0;
    final fieldMode = ref.watch(fieldModeProvider);
    final spriteMode = ref.watch(spriteModeProvider);
    final activeType = ref.watch(pokedexTypeFilterProvider);
    final entriesAsync = ref.watch(filteredPokedexEntriesProvider);

    return Column(
      key: const ValueKey('dex_directory_view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // SEEN/CAUGHT counter + Search Bar
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              decoration: BoxDecoration(
                color: PokedexColors.crtScreenDeep,
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: PokedexColors.crtGreen.withValues(alpha: 0.45),
                ),
              ),
              child: Text(
                'S:$seenCount C:$caughtCount',
                style: PokedexTypography.pressStart2P(
                  size: 7.5,
                  color: PokedexColors.crtGreen,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: SizedBox(
                height: 28,
                child: TextField(
                  key: const ValueKey('dex_search_input'),
                  controller: _searchController,
                  style: PokedexTypography.vt323(
                    size: 17,
                    color: PokedexColors.crtInkLight,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'SEARCH # OR NAME...',
                    hintStyle: PokedexTypography.vt323(
                      size: 16,
                      color: PokedexColors.crtInkMuted,
                    ),
                    filled: true,
                    fillColor: PokedexColors.crtScreenDeep,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(5),
                      borderSide: BorderSide(
                        color: PokedexColors.crtInkMuted.withValues(alpha: 0.4),
                      ),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(5),
                      borderSide: BorderSide(
                        color: PokedexColors.crtInkMuted.withValues(alpha: 0.4),
                      ),
                    ),
                    suffixIcon: _searchController.text.isEmpty
                        ? null
                        : InkWell(
                            onTap: () {
                              _searchController.clear();
                              ref
                                  .read(pokedexSearchQueryProvider.notifier)
                                  .clear();
                              setState(() {});
                            },
                            child: const Icon(
                              Icons.close,
                              size: 14,
                              color: PokedexColors.crtInkMuted,
                            ),
                          ),
                  ),
                  onChanged: (value) {
                    ref
                        .read(pokedexSearchQueryProvider.notifier)
                        .setQuery(value);
                    setState(() {});
                  },
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        // Gen-1 Type filter strip
        SizedBox(
          height: 26,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              Padding(
                padding: const EdgeInsets.only(right: 5),
                child: InkWell(
                  key: const ValueKey('type_filter_all'),
                  onTap: () {
                    _playUiFeedback(ref);
                    ref.read(pokedexTypeFilterProvider.notifier).setType(null);
                  },
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: activeType == null
                          ? PokedexColors.ledYellow
                          : PokedexColors.crtScreenDeep,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: PokedexColors.inkDark,
                        width: 1.5,
                      ),
                    ),
                    child: Center(
                      child: Text(
                        'ALL',
                        style: PokedexTypography.pressStart2P(
                          size: 7.5,
                          color: activeType == null
                              ? PokedexColors.inkDark
                              : PokedexColors.crtInkLight,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              for (final type in PokedexColors.gen1Types)
                Padding(
                  padding: const EdgeInsets.only(right: 5),
                  child: GestureDetector(
                    key: ValueKey('type_filter_${type.toLowerCase()}'),
                    onTap: () {
                      _playUiFeedback(ref);
                      ref
                          .read(pokedexTypeFilterProvider.notifier)
                          .toggleType(type);
                    },
                    child: Opacity(
                      opacity: activeType == null ||
                              activeType.toLowerCase() == type.toLowerCase()
                          ? 1.0
                          : 0.45,
                      child: Container(
                        decoration: activeType?.toLowerCase() ==
                                type.toLowerCase()
                            ? BoxDecoration(
                                borderRadius: BorderRadius.circular(7),
                                border: Border.all(
                                  color: PokedexColors.inkLight,
                                  width: 1.5,
                                ),
                              )
                            : null,
                        child: PokedexTypePill(type: type, compact: true),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 5),
        // #001-#151 Entries list
        Expanded(
          child: entriesAsync.when(
            loading: () => Center(
              child: Text(
                'LOADING KANTO #001-#151...',
                style: PokedexTypography.pressStart2P(
                  size: 8.5,
                  color: PokedexColors.crtGreen,
                ),
              ),
            ),
            error: (err, _) => Center(
              child: Text(
                'DEX ERROR: $err',
                style: PokedexTypography.vt323(
                  size: 16,
                  color: PokedexColors.ledRed,
                ),
              ),
            ),
            data: (entries) {
              if (entries.isEmpty) {
                return Center(
                  child: Text(
                    fieldMode
                        ? 'NO MATCHING SEEN ENTRIES'
                        : 'NO POKÉMON MATCH FILTER',
                    style: PokedexTypography.pressStart2P(
                      size: 8,
                      color: PokedexColors.crtInkMuted,
                    ),
                  ),
                );
              }
              return ListView.separated(
                controller: widget.scrollController,
                itemCount: entries.length,
                separatorBuilder: (_, _) => const SizedBox(height: 4),
                itemBuilder: (context, index) {
                  final entry = entries[index];
                  final revealed = entry.isRevealed(fieldMode: fieldMode);
                  return InkWell(
                    key: ValueKey('dex_entry_row_${entry.id}'),
                    borderRadius: BorderRadius.circular(6),
                    onTap: () {
                      _playUiFeedback(ref);
                      ref
                          .read(selectedPokemonIdProvider.notifier)
                          .select(entry.id);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: PokedexColors.crtScreenDeep,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: entry.isCaught
                              ? PokedexColors.ledGreen.withValues(alpha: 0.65)
                              : PokedexColors.crtInkMuted
                                  .withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          Text(
                            entry.pokemon.paddedId,
                            style: PokedexTypography.pressStart2P(
                              size: 8.5,
                              color: PokedexColors.crtInkMuted,
                            ),
                          ),
                          const SizedBox(width: 8),
                          SizedBox(
                            width: 28,
                            height: 28,
                            child: _PokemonSpriteImage(
                              pokemon: entry.pokemon,
                              spriteMode: spriteMode,
                              masked: !revealed,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              revealed
                                  ? entry.pokemon.name.toUpperCase()
                                  : '???',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: PokedexTypography.pressStart2P(
                                size: 9,
                                color: revealed
                                    ? PokedexColors.crtInkLight
                                    : PokedexColors.crtInkMuted,
                              ),
                            ),
                          ),
                          if (revealed && entry.pokemon.types.isNotEmpty) ...[
                            PokedexTypePill(
                              type: entry.pokemon.types.first,
                              compact: true,
                            ),
                            const SizedBox(width: 6),
                          ],
                          Icon(
                            entry.isCaught
                                ? Icons.catching_pokemon
                                : entry.isSeen
                                    ? Icons.visibility
                                    : Icons.help_outline,
                            size: 16,
                            color: entry.isCaught
                                ? PokedexColors.ledRed
                                : entry.isSeen
                                    ? PokedexColors.ledGreen
                                    : PokedexColors.crtInkMuted,
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}

class _DexEntryDetailView extends ConsumerWidget {
  const _DexEntryDetailView({
    required this.pokemonId,
    required this.activeDetailTab,
    required this.onDetailTabChanged,
  });

  final int pokemonId;
  final PokedexDetailTab activeDetailTab;
  final ValueChanged<PokedexDetailTab> onDetailTabChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final entryAsync = ref.watch(pokemonEntryProvider(pokemonId));
    final fieldMode = ref.watch(fieldModeProvider);
    final spriteMode = ref.watch(spriteModeProvider);

    return entryAsync.when(
      loading: () => Center(
        child: Text(
          'LOADING #${pokemonId.toString().padLeft(3, '0')}...',
          style: PokedexTypography.pressStart2P(
            size: 8.5,
            color: PokedexColors.crtGreen,
          ),
        ),
      ),
      error: (err, _) => Center(
        child: Text(
          'ERROR: $err',
          style: PokedexTypography.vt323(
            size: 16,
            color: PokedexColors.ledRed,
          ),
        ),
      ),
      data: (entry) {
        if (entry == null) {
          return Center(
            child: Text(
              'NO DATA IN KANTO #001-#151',
              style: PokedexTypography.pressStart2P(
                size: 8.5,
                color: PokedexColors.ledRed,
              ),
            ),
          );
        }

        final pokemon = entry.pokemon;
        final revealed = entry.isRevealed(fieldMode: fieldMode);
        final displayName = revealed ? pokemon.name.toUpperCase() : '???';

        return Column(
          key: ValueKey('dex_detail_view_${pokemon.id}'),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top bar: Back to directory + #ID + Sprite Mode Toggle
            Row(
              children: [
                _MiniCrtButton(
                  key: const ValueKey('dex_back_to_list'),
                  label: '< LIST',
                  color: PokedexColors.dpadCharcoal,
                  onTap: () {
                    _playUiFeedback(ref);
                    ref.read(selectedPokemonIdProvider.notifier).clear();
                  },
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    '${pokemon.paddedId} $displayName',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: PokedexTypography.pressStart2P(
                      size: 8.5,
                      color: PokedexColors.crtInkLight,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                _MiniCrtButton(
                  key: const ValueKey('detail_sprite_mode_toggle'),
                  label: spriteMode.label,
                  color: PokedexColors.sensorBlueDark,
                  onTap: () {
                    _playUiFeedback(ref);
                    ref.read(pokedexSettingsProvider.notifier).toggleSpriteMode();
                  },
                ),
              ],
            ),
            const SizedBox(height: 5),
            // Detail Tab Strip: INFO | STATS | MOVES | EVO
            Row(
              children: [
                for (final tab in PokedexDetailTab.values) ...[
                  Expanded(
                    child: InkWell(
                      key: ValueKey('detail_tab_${tab.keyName}'),
                      onTap: () {
                        _playUiFeedback(ref);
                        onDetailTabChanged(tab);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        decoration: BoxDecoration(
                          color: activeDetailTab == tab
                              ? PokedexColors.ledGreen
                              : PokedexColors.crtScreenDeep,
                          borderRadius: BorderRadius.circular(4),
                          border: Border.all(
                            color: activeDetailTab == tab
                                ? PokedexColors.crtInkLight
                                : PokedexColors.crtInkMuted
                                    .withValues(alpha: 0.4),
                          ),
                        ),
                        child: Center(
                          child: Text(
                            tab.label,
                            style: PokedexTypography.pressStart2P(
                              size: 7.5,
                              color: activeDetailTab == tab
                                  ? PokedexColors.inkDark
                                  : PokedexColors.crtInkLight,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  if (tab != PokedexDetailTab.evo) const SizedBox(width: 4),
                ],
              ],
            ),
            const SizedBox(height: 5),
            // Scrollable entry hero + active detail tab content
            Expanded(
              child: SingleChildScrollView(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Hero Row: Artwork + Name/Genus/Types + Seen/Caught actions
                    Container(
                      padding: const EdgeInsets.all(7),
                      decoration: BoxDecoration(
                        color: PokedexColors.crtScreenDeep,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color:
                              PokedexColors.crtInkMuted.withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Container(
                            key: !revealed
                                ? const ValueKey('detail_silhouette_mask')
                                : const ValueKey('detail_artwork_frame'),
                            width: 72,
                            height: 72,
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: PokedexColors.crtGreen.withValues(
                                alpha: revealed ? 0.16 : 0.08,
                              ),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(
                                color: PokedexColors.crtInkMuted
                                    .withValues(alpha: 0.45),
                              ),
                            ),
                            child: _PokemonSpriteImage(
                              pokemon: pokemon,
                              spriteMode: spriteMode,
                              masked: !revealed,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  displayName,
                                  style: PokedexTypography.pressStart2P(
                                    size: 10.5,
                                    color: PokedexColors.crtInkLight,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  revealed ? pokemon.genus : '??? Pokémon',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: PokedexTypography.vt323(
                                    size: 16,
                                    color: PokedexColors.crtInkMuted,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                if (revealed)
                                  Wrap(
                                    spacing: 4,
                                    runSpacing: 4,
                                    children: [
                                      for (final type in pokemon.types)
                                        PokedexTypePill(
                                          type: type,
                                          compact: true,
                                        ),
                                    ],
                                  )
                                else
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 7,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: PokedexColors.dpadCharcoal,
                                      borderRadius: BorderRadius.circular(5),
                                      border: Border.all(
                                        color: PokedexColors.crtInkMuted,
                                      ),
                                    ),
                                    child: Text(
                                      '??? TYPE',
                                      style: PokedexTypography.pressStart2P(
                                        size: 7.5,
                                        color: PokedexColors.crtInkMuted,
                                      ),
                                    ),
                                  ),
                                const SizedBox(height: 6),
                                Wrap(
                                  spacing: 5,
                                  runSpacing: 4,
                                  children: [
                                    _MiniCrtButton(
                                      key: const ValueKey(
                                        'detail_mark_seen_button',
                                      ),
                                      label: entry.isSeen ? 'SEEN ✓' : 'SEEN',
                                      color: entry.isSeen
                                          ? PokedexColors.ledGreen
                                          : PokedexColors.dpadCharcoal,
                                      foregroundColor: entry.isSeen
                                          ? PokedexColors.inkDark
                                          : PokedexColors.inkLight,
                                      onTap: () async {
                                        HapticFeedback.lightImpact();
                                        final repo = ref.read(
                                          pokedexRepositoryProvider,
                                        );
                                        final sfx = ref.read(
                                          pokedexSfxServiceProvider,
                                        );
                                        if (!entry.isSeen) {
                                          await repo.markSeen(
                                            pokemon.id,
                                            source: 'manual',
                                          );
                                          await sfx.playRegister();
                                        } else if (!entry.isCaught) {
                                          await repo.setProgress(
                                            pokemonId: pokemon.id,
                                            seen: false,
                                            caught: false,
                                          );
                                          await sfx.playBeep();
                                        }
                                      },
                                    ),
                                    _MiniCrtButton(
                                      key: const ValueKey(
                                        'detail_mark_caught_button',
                                      ),
                                      label:
                                          entry.isCaught ? 'CAUGHT ●' : 'CAUGHT',
                                      color: entry.isCaught
                                          ? PokedexColors.pokedexRed
                                          : PokedexColors.dpadCharcoal,
                                      onTap: () async {
                                        HapticFeedback.lightImpact();
                                        final repo = ref.read(
                                          pokedexRepositoryProvider,
                                        );
                                        final sfx = ref.read(
                                          pokedexSfxServiceProvider,
                                        );
                                        if (!entry.isCaught) {
                                          await repo.markCaught(
                                            pokemon.id,
                                            source: 'manual',
                                          );
                                          await sfx.playRegister();
                                          await sfx.playPokemonCry(pokemon.id);
                                        } else {
                                          await repo.setProgress(
                                            pokemonId: pokemon.id,
                                            seen: true,
                                            caught: false,
                                          );
                                          await sfx.playBeep();
                                        }
                                      },
                                    ),
                                    _MiniCrtButton(
                                      key: const ValueKey('detail_cry_button'),
                                      label: 'CRY',
                                      color: PokedexColors.sensorBlueDark,
                                      onTap: () {
                                        HapticFeedback.lightImpact();
                                        ref
                                            .read(pokedexSfxServiceProvider)
                                            .playPokemonCry(pokemon.id);
                                      },
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    // Active Detail Tab Panel
                    _DetailTabContent(
                      pokemon: pokemon,
                      revealed: revealed,
                      tab: activeDetailTab,
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _DetailTabContent extends ConsumerWidget {
  const _DetailTabContent({
    required this.pokemon,
    required this.revealed,
    required this.tab,
  });

  final PokemonModel pokemon;
  final bool revealed;
  final PokedexDetailTab tab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!revealed) {
      return Container(
        key: const ValueKey('detail_masked_notice'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: PokedexColors.crtScreenDeep,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: PokedexColors.crtInkMuted.withValues(alpha: 0.4),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'UNIDENTIFIED KANTO SPECIMEN',
              style: PokedexTypography.pressStart2P(
                size: 8.5,
                color: PokedexColors.ledYellow,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Field Mode is active. Scan this Pokémon, mark SEEN, or switch to Researcher Mode in Settings to unlock full data.',
              style: PokedexTypography.vt323(
                size: 17,
                color: PokedexColors.crtInkLight,
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      key: ValueKey('detail_panel_${tab.keyName}'),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: PokedexColors.crtScreenDeep,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: PokedexColors.crtInkMuted.withValues(alpha: 0.35),
        ),
      ),
      child: switch (tab) {
        PokedexDetailTab.info => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'HT: ${pokemon.heightM.toStringAsFixed(1)}m   '
                'WT: ${pokemon.weightKg.toStringAsFixed(1)}kg   '
                'HABITAT: ${pokemon.habitat.toUpperCase()}',
                style: PokedexTypography.pressStart2P(
                  size: 7.5,
                  color: PokedexColors.crtGreen,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                pokemon.flavorTextRedBlue,
                style: PokedexTypography.vt323(
                  size: 18,
                  color: PokedexColors.crtInkLight,
                ),
              ),
              if (pokemon.flavorTextYellow.isNotEmpty &&
                  pokemon.flavorTextYellow != pokemon.flavorTextRedBlue) ...[
                const SizedBox(height: 4),
                Text(
                  'YELLOW: ${pokemon.flavorTextYellow}',
                  style: PokedexTypography.vt323(
                    size: 16.5,
                    color: PokedexColors.crtInkMuted,
                  ),
                ),
              ],
            ],
          ),
        PokedexDetailTab.stats => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _StatBarRow(label: 'HP ', value: pokemon.baseStats.hp),
              _StatBarRow(label: 'ATK', value: pokemon.baseStats.atk),
              _StatBarRow(label: 'DEF', value: pokemon.baseStats.def),
              _StatBarRow(label: 'SPA', value: pokemon.baseStats.spAtk),
              _StatBarRow(label: 'SPD', value: pokemon.baseStats.spDef),
              _StatBarRow(label: 'SPE', value: pokemon.baseStats.spd),
              const SizedBox(height: 4),
              Text(
                'BASE STAT TOTAL: ${pokemon.baseStats.total}',
                style: PokedexTypography.pressStart2P(
                  size: 7.5,
                  color: PokedexColors.ledYellow,
                ),
              ),
            ],
          ),
        PokedexDetailTab.moves => Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final move in pokemon.notableMoves)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: PokedexColors.crtScreenDark,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(
                      color: PokedexColors.crtGreen.withValues(alpha: 0.55),
                    ),
                  ),
                  child: Text(
                    move.toUpperCase(),
                    style: PokedexTypography.vt323(
                      size: 16,
                      color: PokedexColors.crtInkLight,
                    ),
                  ),
                ),
            ],
          ),
        PokedexDetailTab.evo => pokemon.evolutionChain.isEmpty
            ? Text(
                'NO KANTO EVOLUTIONS RECORDED.',
                style: PokedexTypography.vt323(
                  size: 17,
                  color: PokedexColors.crtInkMuted,
                ),
              )
            : Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (var i = 0; i < pokemon.evolutionChain.length; i++) ...[
                    if (i > 0)
                      const Icon(
                        Icons.arrow_forward,
                        size: 14,
                        color: PokedexColors.ledYellow,
                      ),
                    InkWell(
                      onTap: () {
                        final targetId = pokemon.evolutionChain[i].id;
                        if (targetId >= 1 && targetId <= 151) {
                          _playUiFeedback(ref);
                          ref
                              .read(selectedPokemonIdProvider.notifier)
                              .select(targetId);
                        }
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: pokemon.evolutionChain[i].id == pokemon.id
                              ? PokedexColors.sensorBlueDark
                              : PokedexColors.crtScreenDark,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: pokemon.evolutionChain[i].id == pokemon.id
                                ? PokedexColors.sensorBlueGlow
                                : PokedexColors.crtInkMuted,
                          ),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${pokemon.evolutionChain[i].paddedId} '
                              '${pokemon.evolutionChain[i].name.toUpperCase()}',
                              style: PokedexTypography.pressStart2P(
                                size: 7.5,
                                color: PokedexColors.crtInkLight,
                              ),
                            ),
                            Text(
                              pokemon.evolutionChain[i].trigger,
                              style: PokedexTypography.vt323(
                                size: 14.5,
                                color: PokedexColors.ledYellow,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
      },
    );
  }
}

class _StatBarRow extends StatelessWidget {
  const _StatBarRow({required this.label, required this.value});

  final String label;
  final int value;

  @override
  Widget build(BuildContext context) {
    final ratio = (value / 160).clamp(0.04, 1.0);
    final barColor = value >= 100
        ? PokedexColors.ledGreen
        : value >= 65
            ? PokedexColors.sensorBlue
            : PokedexColors.ledYellow;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 34,
            child: Text(
              label,
              style: PokedexTypography.pressStart2P(
                size: 7.5,
                color: PokedexColors.crtInkMuted,
              ),
            ),
          ),
          SizedBox(
            width: 34,
            child: Text(
              '$value',
              style: PokedexTypography.vt323(
                size: 16,
                color: PokedexColors.crtInkLight,
              ),
            ),
          ),
          Expanded(
            child: Container(
              height: 8,
              decoration: BoxDecoration(
                color: PokedexColors.crtScreenDark,
                borderRadius: BorderRadius.circular(4),
              ),
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: ratio,
                child: Container(
                  decoration: BoxDecoration(
                    color: barColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// =============================================================================
// 3. Voice Console Mode (PokedexShellTab.voice)
// =============================================================================

class _VoiceConsoleViewport extends ConsumerStatefulWidget {
  const _VoiceConsoleViewport({
    this.onToggleVoice,
    this.onPushToTalkStart,
    this.onPushToTalkEnd,
    this.onSendTextPrompt,
    this.scrollController,
  });

  final VoidCallback? onToggleVoice;
  final VoidCallback? onPushToTalkStart;
  final VoidCallback? onPushToTalkEnd;
  final ValueChanged<String>? onSendTextPrompt;
  final ScrollController? scrollController;

  @override
  ConsumerState<_VoiceConsoleViewport> createState() =>
      _VoiceConsoleViewportState();
}

class _VoiceConsoleViewportState extends ConsumerState<_VoiceConsoleViewport> {
  late final TextEditingController _promptController;
  bool _pttHeld = false;

  static const _quickPrompts = [
    'Weaknesses?',
    'Evolutions?',
    'Habitat?',
  ];

  @override
  void initState() {
    super.initState();
    _promptController = TextEditingController();
  }

  @override
  void dispose() {
    _promptController.dispose();
    super.dispose();
  }

  void _sendPrompt(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return;
    _playUiFeedback(ref);
    if (widget.onSendTextPrompt != null) {
      widget.onSendTextPrompt!(text);
    } else {
      ref.read(dexterLiveServiceProvider).sendTextPrompt(text);
    }
    _promptController.clear();
  }

  @override
  Widget build(BuildContext context) {
    final voiceState = ref.watch(dexterVoiceStateProvider);

    return Column(
      key: const ValueKey('voice_console_view'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Top live status + Duplex & Push-to-Talk hold pad
        Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: PokedexColors.crtScreenDeep,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(
                  color: voiceState.isConnected
                      ? PokedexColors.ledGreen
                      : PokedexColors.crtInkMuted.withValues(alpha: 0.4),
                ),
              ),
              child: Text(
                voiceState.connectionState.name.toUpperCase(),
                style: PokedexTypography.pressStart2P(
                  size: 7,
                  color: voiceState.connectionState == DexterConnectionState.error
                      ? PokedexColors.ledRed
                      : voiceState.isConnected
                          ? PokedexColors.ledGreen
                          : PokedexColors.crtInkMuted,
                ),
              ),
            ),
            const SizedBox(width: 6),
            _MiniCrtButton(
              key: const ValueKey('voice_duplex_toggle'),
              label: voiceState.isMicActive ? 'DUPLEX ON' : 'DUPLEX',
              color: voiceState.isMicActive
                  ? PokedexColors.ledGreen
                  : PokedexColors.sensorBlueDark,
              foregroundColor: voiceState.isMicActive
                  ? PokedexColors.inkDark
                  : PokedexColors.inkLight,
              onTap: () {
                _playUiFeedback(ref);
                widget.onToggleVoice?.call();
              },
            ),
            const SizedBox(width: 6),
            Expanded(
              child: GestureDetector(
                key: const ValueKey('voice_ptt_pad'),
                onTapDown: (_) {
                  setState(() => _pttHeld = true);
                  HapticFeedback.lightImpact();
                  widget.onPushToTalkStart?.call();
                },
                onTapUp: (_) {
                  setState(() => _pttHeld = false);
                  widget.onPushToTalkEnd?.call();
                },
                onTapCancel: () {
                  setState(() => _pttHeld = false);
                  widget.onPushToTalkEnd?.call();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  decoration: BoxDecoration(
                    color: _pttHeld
                        ? PokedexColors.ledYellow
                        : PokedexColors.pokedexRed,
                    borderRadius: BorderRadius.circular(5),
                    border: Border.all(color: PokedexColors.inkDark, width: 1.5),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    _pttHeld ? 'TALKING...' : 'HOLD PTT',
                    style: PokedexTypography.pressStart2P(
                      size: 7.5,
                      color: _pttHeld
                          ? PokedexColors.inkDark
                          : PokedexColors.inkLight,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 5),
        // Transcript log
        Expanded(
          child: Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
              color: PokedexColors.crtScreenDeep,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: PokedexColors.crtInkMuted.withValues(alpha: 0.35),
              ),
            ),
            child: voiceState.transcripts.isEmpty
                ? Center(
                    child: Text(
                      voiceState.lastError ??
                          'DEXTER LIVE VOICE READY.\nTAP DUPLEX, HOLD PTT, OR ASK BELOW.',
                      textAlign: TextAlign.center,
                      style: PokedexTypography.vt323(
                        size: 16.5,
                        color: voiceState.lastError != null
                            ? PokedexColors.ledRed
                            : PokedexColors.crtInkMuted,
                      ),
                    ),
                  )
                : ListView.builder(
                    controller: widget.scrollController,
                    itemCount: voiceState.transcripts.length,
                    itemBuilder: (context, index) {
                      final entry = voiceState.transcripts[index];
                      final isDexter =
                          entry.speaker.toLowerCase().contains('dexter') ||
                              entry.speaker.toLowerCase() == 'model';
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: RichText(
                          text: TextSpan(
                            children: [
                              TextSpan(
                                text: '${entry.speaker.toUpperCase()}: ',
                                style: PokedexTypography.pressStart2P(
                                  size: 7.5,
                                  color: isDexter
                                      ? PokedexColors.crtGreen
                                      : PokedexColors.ledYellow,
                                ),
                              ),
                              TextSpan(
                                text: entry.text,
                                style: PokedexTypography.vt323(
                                  size: 17,
                                  color: PokedexColors.crtInkLight,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
        const SizedBox(height: 5),
        // Quick prompt chips
        SizedBox(
          height: 24,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: _quickPrompts.length,
            separatorBuilder: (_, _) => const SizedBox(width: 5),
            itemBuilder: (context, index) {
              final prompt = _quickPrompts[index];
              return _MiniCrtButton(
                key: ValueKey('voice_quick_prompt_$index'),
                label: prompt,
                color: PokedexColors.dpadCharcoal,
                onTap: () => _sendPrompt(prompt),
              );
            },
          ),
        ),
        const SizedBox(height: 5),
        // Text fallback input
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 30,
                child: TextField(
                  key: const ValueKey('voice_text_input'),
                  controller: _promptController,
                  style: PokedexTypography.vt323(
                    size: 17,
                    color: PokedexColors.crtInkLight,
                  ),
                  decoration: InputDecoration(
                    isDense: true,
                    hintText: 'ASK DEXTER...',
                    hintStyle: PokedexTypography.vt323(
                      size: 16,
                      color: PokedexColors.crtInkMuted,
                    ),
                    filled: true,
                    fillColor: PokedexColors.crtScreenDeep,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(5),
                      borderSide: BorderSide(
                        color: PokedexColors.crtInkMuted.withValues(alpha: 0.4),
                      ),
                    ),
                  ),
                  onSubmitted: _sendPrompt,
                ),
              ),
            ),
            const SizedBox(width: 6),
            _MiniCrtButton(
              key: const ValueKey('voice_send_button'),
              label: 'SEND',
              color: PokedexColors.ledGreen,
              foregroundColor: PokedexColors.inkDark,
              onTap: () => _sendPrompt(_promptController.text),
            ),
          ],
        ),
      ],
    );
  }
}

// =============================================================================
// 4. Settings Mode (PokedexShellTab.settings)
// =============================================================================

class _SettingsModeViewport extends ConsumerStatefulWidget {
  const _SettingsModeViewport({this.scrollController});

  final ScrollController? scrollController;

  @override
  ConsumerState<_SettingsModeViewport> createState() =>
      _SettingsModeViewportState();
}

class _SettingsModeViewportState extends ConsumerState<_SettingsModeViewport> {
  late final TextEditingController _urlController;
  bool _dirtyUrl = false;
  bool _confirmReset = false;
  String? _savedBanner;

  @override
  void initState() {
    super.initState();
    final initialUrl =
        ref.read(pokedexSettingsProvider).value?.backendUrl ?? kDefaultBackendUrl;
    _urlController = TextEditingController(text: initialUrl);
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(pokedexSettingsProvider);
    final settings = settingsAsync.value ?? const PokedexSettings();

    if (!_dirtyUrl && _urlController.text != settings.backendUrl) {
      _urlController.text = settings.backendUrl;
    }

    return ListView(
      key: const ValueKey('settings_mode_view'),
      controller: widget.scrollController,
      padding: EdgeInsets.zero,
      children: [
        // Field Mode vs Researcher Toggle
        _SettingsTile(
          title: 'DISCOVERY MODE',
          subtitle: settings.fieldMode
              ? 'FIELD MODE (UNSEEN MASKED ???)'
              : 'RESEARCHER MODE (ALL 151 OPEN)',
          trailing: _MiniCrtButton(
            key: const ValueKey('settings_field_researcher_toggle'),
            label: settings.fieldMode ? 'FIELD' : 'RESEARCHER',
            color: settings.fieldMode
                ? PokedexColors.pokedexRed
                : PokedexColors.ledGreen,
            foregroundColor: settings.fieldMode
                ? PokedexColors.inkLight
                : PokedexColors.inkDark,
            onTap: () {
              _playUiFeedback(ref);
              ref.read(pokedexSettingsProvider.notifier).toggleFieldMode();
            },
          ),
        ),
        const SizedBox(height: 6),
        // Official vs 1996 Pixel Sprite Toggle
        _SettingsTile(
          title: 'ARTWORK STYLE',
          subtitle: settings.spriteMode == SpriteMode.official
              ? 'OFFICIAL SUGIMORI ART'
              : '1996 RED/BLUE PIXEL SPRITE',
          trailing: _MiniCrtButton(
            key: const ValueKey('settings_sprite_mode_toggle'),
            label: settings.spriteMode.label,
            color: PokedexColors.sensorBlueDark,
            onTap: () {
              _playUiFeedback(ref);
              ref.read(pokedexSettingsProvider.notifier).toggleSpriteMode();
            },
          ),
        ),
        const SizedBox(height: 6),
        // 8-bit SFX Mute Toggle
        _SettingsTile(
          title: '8-BIT AUDIO & CRIES',
          subtitle: settings.soundEnabled ? 'SFX & CRIES ENABLED' : 'MUTED',
          trailing: _MiniCrtButton(
            key: const ValueKey('settings_sound_mute_toggle'),
            label: settings.soundEnabled ? 'SFX ON' : 'MUTED',
            color: settings.soundEnabled
                ? PokedexColors.ledGreen
                : PokedexColors.dpadCharcoal,
            foregroundColor: settings.soundEnabled
                ? PokedexColors.inkDark
                : PokedexColors.inkLight,
            onTap: () {
              HapticFeedback.lightImpact();
              final next = !settings.soundEnabled;
              ref.read(pokedexSettingsProvider.notifier).setSoundEnabled(next);
              if (next) {
                ref.read(pokedexSfxServiceProvider).playBeep();
              }
            },
          ),
        ),
        const SizedBox(height: 6),
        // Backend URL Editor
        Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(
            color: PokedexColors.crtScreenDeep,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: PokedexColors.crtInkMuted.withValues(alpha: 0.35),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'BACKEND URL',
                style: PokedexTypography.pressStart2P(
                  size: 8,
                  color: PokedexColors.crtGreen,
                ),
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 30,
                      child: TextField(
                        key: const ValueKey('settings_backend_url_input'),
                        controller: _urlController,
                        style: PokedexTypography.vt323(
                          size: 16.5,
                          color: PokedexColors.crtInkLight,
                        ),
                        decoration: InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: PokedexColors.crtScreenDark,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 5,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(5),
                            borderSide: BorderSide(
                              color: PokedexColors.crtInkMuted
                                  .withValues(alpha: 0.45),
                            ),
                          ),
                        ),
                        onChanged: (_) => _dirtyUrl = true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  _MiniCrtButton(
                    key: const ValueKey('settings_save_url_button'),
                    label: 'SAVE',
                    color: PokedexColors.ledGreen,
                    foregroundColor: PokedexColors.inkDark,
                    onTap: () async {
                      _playUiFeedback(ref, sfx: PokedexSfx.register);
                      final raw = _urlController.text;
                      await ref
                          .read(pokedexSettingsProvider.notifier)
                          .setBackendUrl(raw);
                      _dirtyUrl = false;
                      if (mounted) {
                        setState(() {
                          _savedBanner = 'SAVED';
                        });
                      }
                    },
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                _savedBanner != null
                    ? 'BACKEND URL $_savedBanner (${settings.normalizedBackendUrl})'
                    : 'USB Tip: run "adb reverse tcp:8000 tcp:8000"',
                style: PokedexTypography.vt323(
                  size: 15,
                  color: _savedBanner != null
                      ? PokedexColors.ledGreen
                      : PokedexColors.crtInkMuted,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        // Reset Progress Button
        _SettingsTile(
          title: 'RESET PROGRESS',
          subtitle: _confirmReset
              ? 'TAP AGAIN TO WIPE SEEN/CAUGHT DATA'
              : 'CLEAR LOCAL DRIFT DISCOVERY DATA',
          trailing: _MiniCrtButton(
            key: const ValueKey('settings_reset_progress_button'),
            label: _confirmReset ? 'CONFIRM?' : 'RESET',
            color: _confirmReset
                ? PokedexColors.ledRed
                : PokedexColors.dpadCharcoal,
            onTap: () async {
              HapticFeedback.lightImpact();
              if (!_confirmReset) {
                ref.read(pokedexSfxServiceProvider).playBeep();
                setState(() => _confirmReset = true);
                return;
              }
              await ref.read(pokedexRepositoryProvider).resetProgress();
              await ref.read(pokedexSfxServiceProvider).playError();
              if (mounted) {
                setState(() => _confirmReset = false);
              }
            },
          ),
        ),
      ],
    );
  }
}

class _SettingsTile extends StatelessWidget {
  const _SettingsTile({
    required this.title,
    required this.subtitle,
    required this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget trailing;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: PokedexColors.crtScreenDeep,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: PokedexColors.crtInkMuted.withValues(alpha: 0.35),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: PokedexTypography.pressStart2P(
                    size: 7.5,
                    color: PokedexColors.crtGreen,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PokedexTypography.vt323(
                    size: 15.5,
                    color: PokedexColors.crtInkLight,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          trailing,
        ],
      ),
    );
  }
}

// =============================================================================
// Shared CRT Helpers
// =============================================================================

class _MiniCrtButton extends StatelessWidget {
  const _MiniCrtButton({
    super.key,
    required this.label,
    required this.color,
    required this.onTap,
    this.foregroundColor = PokedexColors.inkLight,
  });

  final String label;
  final Color color;
  final Color foregroundColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: color,
      borderRadius: BorderRadius.circular(5),
      child: InkWell(
        borderRadius: BorderRadius.circular(5),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(5),
            border: Border.all(color: PokedexColors.inkDark, width: 1.5),
          ),
          child: Text(
            label,
            style: PokedexTypography.pressStart2P(
              size: 7.5,
              color: foregroundColor,
              height: 1.1,
            ),
          ),
        ),
      ),
    );
  }
}

class _PokemonSpriteImage extends StatelessWidget {
  const _PokemonSpriteImage({
    required this.pokemon,
    required this.spriteMode,
    required this.masked,
  });

  final PokemonModel pokemon;
  final SpriteMode spriteMode;
  final bool masked;

  @override
  Widget build(BuildContext context) {
    final img = Image.asset(
      pokemon.spriteAssetPath(spriteMode),
      fit: BoxFit.contain,
      filterQuality: spriteMode == SpriteMode.pixel
          ? FilterQuality.none
          : FilterQuality.medium,
      errorBuilder: (_, _, _) => Icon(
        Icons.catching_pokemon,
        color: masked
            ? const Color(0xFF0A140C)
            : PokedexColors.crtInkMuted,
      ),
    );

    if (!masked) return img;
    return ColorFiltered(
      colorFilter: const ColorFilter.mode(
        Color(0xFF0A140C),
        BlendMode.srcIn,
      ),
      child: img,
    );
  }
}

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mix/mix.dart';

import '../../core/audio/pokedex_sfx_service.dart';
import '../../core/providers/app_providers.dart';
import '../../core/theme/pokedex_theme.dart';
import '../../data/models/pokemon_model.dart';
import '../../data/repositories/pokedex_repository.dart';
import '../pokedex_ui_state.dart';
import '../screens/viewport_modes.dart';
import 'clamshell_boot_cover.dart';
import 'pokedex_hardware_controls.dart';

/// Adaptive Gen-1 Kanto Pokédex ("Dexter") hardware shell.
///
/// Renders the iconic front Portrait chassis (`390x844`) with a slide-out
/// 0–9 Blue Keypad drawer, and expands in Landscape (`844x390`) into the
/// Two-Flap Open Kanto Clamshell joined by a cylindrical crimson hinge.
class PokedexChassis extends ConsumerStatefulWidget {
  const PokedexChassis({
    super.key,
    this.scannerViewportBuilder,
    this.voiceAmplitude = 0.0,
    this.onToggleVoice,
    this.onPushToTalkStart,
    this.onPushToTalkEnd,
    this.onTriggerScan,
    this.onSendTextPrompt,
    this.activeDetailTab,
    this.onDetailTabChanged,
    this.showBootCover = true,
    this.autoOpenBootCover = true,
    this.bootCoverController,
  });

  final WidgetBuilder? scannerViewportBuilder;
  final double voiceAmplitude;
  final VoidCallback? onToggleVoice;
  final VoidCallback? onPushToTalkStart;
  final VoidCallback? onPushToTalkEnd;
  final VoidCallback? onTriggerScan;
  final ValueChanged<String>? onSendTextPrompt;

  /// Optional external detail tab override (`'info'|'stats'|'moves'|'evo'`).
  final String? activeDetailTab;
  final ValueChanged<String>? onDetailTabChanged;

  /// Passed to [ClamshellBootCover]; set `false` in tests to skip closed cover.
  final bool showBootCover;
  final bool autoOpenBootCover;
  final ClamshellBootCoverController? bootCoverController;

  @override
  ConsumerState<PokedexChassis> createState() => _PokedexChassisState();
}

class _PokedexChassisState extends ConsumerState<PokedexChassis> {
  String _digitBuffer = '';
  String? _keypadError;
  bool _keypadDrawerOpen = false;

  late final ScrollController _viewportScrollController;
  late final ClamshellBootCoverController _fallbackBootController;

  ClamshellBootCoverController get _bootController =>
      widget.bootCoverController ?? _fallbackBootController;

  @override
  void initState() {
    super.initState();
    _viewportScrollController = ScrollController();
    _fallbackBootController = ClamshellBootCoverController(
      initiallyOpen: !widget.showBootCover,
    );
  }

  @override
  void dispose() {
    _viewportScrollController.dispose();
    _fallbackBootController.dispose();
    super.dispose();
  }

  PokedexDetailTab get _resolvedDetailTab {
    if (widget.activeDetailTab != null) {
      return PokedexDetailTab.fromKey(widget.activeDetailTab);
    }
    return ref.watch(pokedexDetailTabProvider);
  }

  void _setDetailTab(PokedexDetailTab tab) {
    ref.read(pokedexDetailTabProvider.notifier).select(tab);
    widget.onDetailTabChanged?.call(tab.keyName);
  }

  void _stepDetailTab(int delta) {
    final current = widget.activeDetailTab != null
        ? PokedexDetailTab.fromKey(widget.activeDetailTab)
        : ref.read(pokedexDetailTabProvider);
    const tabs = PokedexDetailTab.values;
    final nextIdx = (current.index + delta) % tabs.length;
    final nextTab = tabs[nextIdx < 0 ? nextIdx + tabs.length : nextIdx];
    _setDetailTab(nextTab);
  }

  void _feedback({PokedexSfx sfx = PokedexSfx.beep}) {
    HapticFeedback.lightImpact();
    ref.read(pokedexSfxServiceProvider).playSfx(sfx);
  }

  void _selectTab(PokedexShellTab tab) {
    _feedback(
      sfx: tab == PokedexShellTab.scanner ? PokedexSfx.scan : PokedexSfx.beep,
    );
    ref.read(activePokedexTabProvider.notifier).selectTab(tab);
  }

  void _handleDPadVertical(int delta) {
    _feedback();
    final activeTab = ref.read(activePokedexTabProvider);
    if (activeTab == PokedexShellTab.voice ||
        activeTab == PokedexShellTab.settings) {
      if (_viewportScrollController.hasClients) {
        final target = (_viewportScrollController.offset + delta * 72).clamp(
          0.0,
          _viewportScrollController.position.maxScrollExtent,
        );
        _viewportScrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOut,
        );
        return;
      }
    }

    final currentId = ref.read(selectedPokemonIdProvider);
    final int nextId;
    if (currentId == null) {
      nextId = delta > 0 ? 1 : 151;
    } else {
      final candidate = currentId + delta;
      if (candidate > 151) {
        nextId = 1;
      } else if (candidate < 1) {
        nextId = 151;
      } else {
        nextId = candidate;
      }
    }
    ref.read(selectedPokemonIdProvider.notifier).select(nextId);
  }

  void _handleDPadHorizontal(int delta) {
    _feedback();
    _stepDetailTab(delta);
  }

  void _handleKeypadDigit(int digit) {
    HapticFeedback.lightImpact();
    final sfx = ref.read(pokedexSfxServiceProvider);
    final next = _digitBuffer.length >= 3 ? '$digit' : '$_digitBuffer$digit';
    setState(() {
      _digitBuffer = next;
      _keypadError = null;
    });

    if (next.length == 3) {
      final parsed = int.tryParse(next);
      if (parsed != null && parsed >= 1 && parsed <= 151) {
        sfx.playLock();
        ref.read(selectedPokemonIdProvider.notifier).select(parsed);
        ref
            .read(activePokedexTabProvider.notifier)
            .selectTab(PokedexShellTab.dex);
      } else {
        sfx.playError();
        setState(() {
          _keypadError = 'ERR 001-151';
        });
      }
    } else {
      sfx.playBeep();
    }
  }

  void _handleKeypadClear() {
    _feedback();
    setState(() {
      _digitBuffer = '';
      _keypadError = null;
    });
  }

  void _handleKeypadConfirm() {
    HapticFeedback.lightImpact();
    final sfx = ref.read(pokedexSfxServiceProvider);
    if (_digitBuffer.isEmpty) {
      sfx.playBeep();
      if (_keypadDrawerOpen) {
        setState(() => _keypadDrawerOpen = false);
      }
      return;
    }

    final parsed = int.tryParse(_digitBuffer);
    if (parsed != null && parsed >= 1 && parsed <= 151) {
      sfx.playLock();
      ref.read(selectedPokemonIdProvider.notifier).select(parsed);
      ref
          .read(activePokedexTabProvider.notifier)
          .selectTab(PokedexShellTab.dex);
      setState(() {
        _digitBuffer = '';
        _keypadError = null;
        _keypadDrawerOpen = false;
      });
    } else {
      sfx.playError();
      setState(() {
        _digitBuffer = '';
        _keypadError = 'ERR 001-151';
      });
    }
  }

  void _handleCycleMode() {
    _feedback();
    final current = ref.read(activePokedexTabProvider);
    const tabs = PokedexShellTab.values;
    final next = tabs[(current.index + 1) % tabs.length];
    ref.read(activePokedexTabProvider.notifier).selectTab(next);
  }

  void _handlePrimaryAButton() {
    HapticFeedback.lightImpact();
    final sfx = ref.read(pokedexSfxServiceProvider);
    final activeTab = ref.read(activePokedexTabProvider);
    final selectedId = ref.read(selectedPokemonIdProvider);

    switch (activeTab) {
      case PokedexShellTab.scanner:
        sfx.playScan();
        widget.onTriggerScan?.call();
      case PokedexShellTab.dex:
        if (selectedId == null) {
          sfx.playBeep();
          ref.read(selectedPokemonIdProvider.notifier).select(1);
        } else {
          sfx.playPokemonCry(selectedId);
        }
      case PokedexShellTab.voice:
        sfx.playBeep();
        widget.onToggleVoice?.call();
      case PokedexShellTab.settings:
        sfx.playBeep();
        ref.read(pokedexSettingsProvider.notifier).toggleFieldMode();
    }
  }

  void _handleReplayVoiceOrCry() {
    HapticFeedback.lightImpact();
    final sfx = ref.read(pokedexSfxServiceProvider);
    final selectedId = ref.read(selectedPokemonIdProvider);
    if (selectedId != null) {
      sfx.playPokemonCry(selectedId);
    } else {
      sfx.playBeep();
    }
  }

  void _handleVoicePillToggle() {
    _feedback();
    if (widget.onToggleVoice != null) {
      widget.onToggleVoice!();
    } else {
      ref
          .read(activePokedexTabProvider.notifier)
          .selectTab(PokedexShellTab.voice);
    }
  }

  void _handleCamPillToggle() {
    final activeTab = ref.read(activePokedexTabProvider);
    if (activeTab == PokedexShellTab.scanner) {
      _selectTab(PokedexShellTab.dex);
    } else {
      _selectTab(PokedexShellTab.scanner);
    }
  }

  @override
  Widget build(BuildContext context) {
    final activeTab = ref.watch(activePokedexTabProvider);
    final selectedId = ref.watch(selectedPokemonIdProvider);
    final selectedEntry = selectedId == null
        ? null
        : ref.watch(pokemonEntryProvider(selectedId)).value;
    final settings =
        ref.watch(pokedexSettingsProvider).value ?? const PokedexSettings();
    final seenCount = ref.watch(seenCountProvider).value ?? 0;
    final caughtCount = ref.watch(caughtCountProvider).value ?? 0;
    final ledStatus = ref.watch(pokedexLedStatusProvider);
    final scannerState = ref.watch(scannerStatusProvider);
    final voiceState = ref.watch(dexterVoiceStateProvider);
    final detailTab = _resolvedDetailTab;

    final miniLcd = _buildMiniLcdReadout(
      activeTab: activeTab,
      selectedEntry: selectedEntry,
      settings: settings,
      seenCount: seenCount,
      caughtCount: caughtCount,
      scannerState: scannerState,
      voiceState: voiceState,
      detailTab: detailTab,
    );

    final viewport = PokedexViewportModes(
      scannerViewportBuilder: widget.scannerViewportBuilder,
      onTriggerScan: widget.onTriggerScan,
      onToggleVoice: widget.onToggleVoice,
      onPushToTalkStart: widget.onPushToTalkStart,
      onPushToTalkEnd: widget.onPushToTalkEnd,
      onSendTextPrompt: widget.onSendTextPrompt,
      activeDetailTab: detailTab,
      onDetailTabChanged: _setDetailTab,
      scrollController: _viewportScrollController,
    );

    return ClamshellBootCover(
      showBootCover: widget.showBootCover,
      autoOpen: widget.autoOpenBootCover,
      controller: _bootController,
      child: Scaffold(
        backgroundColor: PokedexColors.pokedexRed,
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final isLandscape =
                  constraints.maxWidth > constraints.maxHeight &&
                      constraints.maxWidth >= 540;
              if (isLandscape) {
                return _buildLandscapeClamshell(
                  activeTab: activeTab,
                  ledStatus: ledStatus,
                  settings: settings,
                  seenCount: seenCount,
                  caughtCount: caughtCount,
                  selectedEntry: selectedEntry,
                  voiceState: voiceState,
                  miniLcd: miniLcd,
                  viewport: viewport,
                );
              }
              return _buildPortraitChassis(
                activeTab: activeTab,
                ledStatus: ledStatus,
                voiceState: voiceState,
                miniLcd: miniLcd,
                viewport: viewport,
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildPortraitChassis({
    required PokedexShellTab activeTab,
    required PokedexLedStatus ledStatus,
    required DexterVoiceState voiceState,
    required (String, String) miniLcd,
    required Widget viewport,
  }) {
    return Stack(
      key: const ValueKey('pokedex_portrait_layout'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Blue Dome Lens + R/Y/G LEDs + Clasp
              Row(
                children: [
                  PokedexBlueDomeLens(
                    ledStatus: ledStatus,
                    voiceAmplitude: widget.voiceAmplitude,
                    size: 44,
                  ),
                  const SizedBox(width: 10),
                  PokedexStatusLeds(ledStatus: ledStatus),
                  const Spacer(),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      StyledText(
                        'KANTO #001-151',
                        style: PokedexTypography.pixelTitleStyler(size: 8.5),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'DEXTER-01',
                        style: PokedexTypography.vt323(
                          size: 14,
                          color: PokedexColors.inkLight.withValues(alpha: 0.85),
                          height: 1.0,
                        ),
                      ),
                    ],
                  ),
                  if (widget.showBootCover) ...[
                    const SizedBox(width: 6),
                    _ChassisMicroActionButton(
                      key: const ValueKey('close_boot_cover_button'),
                      icon: Icons.menu_book,
                      tooltip: 'Close Pokédex Cover',
                      onTap: () => _bootController.close(),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 6),
              // Classic Gen-1 stepped crimson ridge line
              Container(
                height: 4,
                decoration: BoxDecoration(
                  color: PokedexColors.hingeShadow,
                  borderRadius: BorderRadius.circular(2),
                  boxShadow: const [
                    BoxShadow(
                      color: PokedexColors.pokedexRedHighlight,
                      offset: Offset(0, 1.5),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 7),
              // Quick hardware shell mode selector strip
              _ShellModeTabBar(
                activeTab: activeTab,
                onSelectTab: _selectTab,
              ),
              const SizedBox(height: 8),
              // Recessed #DEDEDE central viewport bezel
              Expanded(
                child: _ViewportBezelFrame(
                  onReplayTap: _handleReplayVoiceOrCry,
                  onSpeakerTap: _handleReplayVoiceOrCry,
                  child: viewport,
                ),
              ),
              const SizedBox(height: 10),
              // Lower hardware control deck
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            // Round A Scan/Confirm button
                            _RoundAButton(
                              key: const ValueKey('hardware_a_button'),
                              onTap: _handlePrimaryAButton,
                            ),
                            const SizedBox(width: 8),
                            // VOICE & CAM pill toggles + Keypad drawer toggle
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: _HardwarePillButton(
                                          key: const ValueKey(
                                            'hardware_voice_pill',
                                          ),
                                          label: 'VOICE',
                                          color: voiceState.isMicActive
                                              ? PokedexColors.ledGreen
                                              : PokedexColors.sensorBlueDark,
                                          foregroundColor:
                                              voiceState.isMicActive
                                                  ? PokedexColors.inkDark
                                                  : PokedexColors.inkLight,
                                          onTap: _handleVoicePillToggle,
                                        ),
                                      ),
                                      const SizedBox(width: 5),
                                      Expanded(
                                        child: _HardwarePillButton(
                                          key: const ValueKey(
                                            'hardware_cam_pill',
                                          ),
                                          label: 'CAM',
                                          color: activeTab ==
                                                  PokedexShellTab.scanner
                                              ? PokedexColors.ledYellow
                                              : PokedexColors.dpadCharcoal,
                                          foregroundColor: activeTab ==
                                                  PokedexShellTab.scanner
                                              ? PokedexColors.inkDark
                                              : PokedexColors.inkLight,
                                          onTap: _handleCamPillToggle,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 5),
                                  _HardwarePillButton(
                                    key: const ValueKey('keypad_drawer_toggle'),
                                    label: _keypadDrawerOpen
                                        ? 'HIDE 0-9'
                                        : 'KEYPAD 0-9',
                                    color: _keypadDrawerOpen
                                        ? PokedexColors.sensorBlue
                                        : PokedexColors.dpadCharcoal,
                                    foregroundColor: _keypadDrawerOpen
                                        ? PokedexColors.inkDark
                                        : PokedexColors.inkLight,
                                    onTap: () {
                                      _feedback();
                                      setState(
                                        () => _keypadDrawerOpen =
                                            !_keypadDrawerOpen,
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        // Green mini-LCD readout (#52AE5F)
                        PokedexGreenMiniLcd(
                          primaryText: miniLcd.$1,
                          secondaryText: miniLcd.$2,
                          onTap: () {
                            _feedback();
                            if (ref.read(selectedPokemonIdProvider) != null) {
                              ref
                                  .read(activePokedexTabProvider.notifier)
                                  .selectTab(PokedexShellTab.dex);
                            }
                          },
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  // Black interactive D-Pad
                  PokedexDPad(
                    size: 108,
                    onUp: () => _handleDPadVertical(-1),
                    onDown: () => _handleDPadVertical(1),
                    onLeft: () => _handleDPadHorizontal(-1),
                    onRight: () => _handleDPadHorizontal(1),
                  ),
                ],
              ),
            ],
          ),
        ),
        // Slide-out Portrait 0-9 Blue Keypad Drawer
        AnimatedPositioned(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
          left: 10,
          right: 10,
          bottom: _keypadDrawerOpen ? 8 : -240,
          child: IgnorePointer(
            ignoring: !_keypadDrawerOpen,
            child: Container(
              key: const ValueKey('portrait_keypad_drawer'),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: PokedexColors.pokedexRedDark,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: PokedexColors.inkDark, width: 2.5),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x88000000),
                    blurRadius: 12,
                    offset: Offset(0, -3),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        'KANTO JUMP #001-#151',
                        style: PokedexTypography.pressStart2P(
                          size: 8,
                          color: PokedexColors.inkLight,
                        ),
                      ),
                      const Spacer(),
                      InkWell(
                        key: const ValueKey('keypad_drawer_close'),
                        onTap: () {
                          _feedback();
                          setState(() => _keypadDrawerOpen = false);
                        },
                        child: const Icon(
                          Icons.keyboard_arrow_down,
                          color: PokedexColors.inkLight,
                          size: 20,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  PokedexNumericKeypad(
                    digitBuffer: _digitBuffer,
                    errorText: _keypadError,
                    onDigit: _handleKeypadDigit,
                    onClear: _handleKeypadClear,
                    onConfirm: _handleKeypadConfirm,
                    onCycleMode: _handleCycleMode,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLandscapeClamshell({
    required PokedexShellTab activeTab,
    required PokedexLedStatus ledStatus,
    required PokedexSettings settings,
    required int seenCount,
    required int caughtCount,
    required PokemonEntry? selectedEntry,
    required DexterVoiceState voiceState,
    required (String, String) miniLcd,
    required Widget viewport,
  }) {
    final revealed =
        selectedEntry?.isRevealed(fieldMode: settings.fieldMode) ?? false;

    return Padding(
      key: const ValueKey('pokedex_landscape_layout'),
      padding: const EdgeInsets.all(8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // LEFT FLAP: Blue Dome + LEDs + Recessed Main Viewport + D-Pad + Green Sub-Screen
          Expanded(
            flex: 11,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: PokedexColors.pokedexRed,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: PokedexColors.pokedexRedDark,
                  width: 2.5,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top dome + R/Y/G LEDs + compact mode pills
                  Row(
                    children: [
                      PokedexBlueDomeLens(
                        ledStatus: ledStatus,
                        voiceAmplitude: widget.voiceAmplitude,
                        size: 32,
                      ),
                      const SizedBox(width: 8),
                      PokedexStatusLeds(
                        ledStatus: ledStatus,
                        ledSize: 10,
                        spacing: 5,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _ShellModeTabBar(
                          activeTab: activeTab,
                          onSelectTab: _selectTab,
                          compact: true,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  // Recessed Main Viewport Bezel
                  Expanded(
                    child: _ViewportBezelFrame(
                      compact: true,
                      onReplayTap: _handleReplayVoiceOrCry,
                      onSpeakerTap: _handleReplayVoiceOrCry,
                      child: viewport,
                    ),
                  ),
                  const SizedBox(height: 6),
                  // Bottom Left Flap Row: Green Sub-Screen + Black D-Pad
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: PokedexGreenMiniLcd(
                          compact: true,
                          primaryText: miniLcd.$1,
                          secondaryText: miniLcd.$2,
                        ),
                      ),
                      const SizedBox(width: 8),
                      PokedexDPad(
                        size: 76,
                        onUp: () => _handleDPadVertical(-1),
                        onDown: () => _handleDPadVertical(1),
                        onLeft: () => _handleDPadHorizontal(-1),
                        onRight: () => _handleDPadHorizontal(1),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),

          // CENTER CYLINDRICAL RED HINGE
          const PokedexHingeSpine(width: 20),

          // RIGHT FLAP: Dual dark mini-screens + 2x5 Blue 0-9 Keypad + Yellow LED + INFO/BACK/CRY
          Expanded(
            flex: 10,
            child: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: PokedexColors.pokedexRed,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: PokedexColors.pokedexRedDark,
                  width: 2.5,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Top right flap header + cover clasp
                  Row(
                    children: [
                      Text(
                        'KANTO CLAMSHELL // RIGHT',
                        style: PokedexTypography.pressStart2P(
                          size: 7.5,
                          color: PokedexColors.inkLight,
                        ),
                      ),
                      const Spacer(),
                      if (widget.showBootCover)
                        _ChassisMicroActionButton(
                          key: const ValueKey('close_boot_cover_button'),
                          icon: Icons.menu_book,
                          tooltip: 'Close Pokédex Cover',
                          onTap: () => _bootController.close(),
                        ),
                    ],
                  ),
                  const SizedBox(height: 5),
                  // Dual Dark Mini-Screens (Type/Mode status + Dexter Live Transcript)
                  SizedBox(
                    height: 66,
                    child: Row(
                      children: [
                        Expanded(
                          child: Container(
                            key: const ValueKey('landscape_status_mini_screen'),
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: PokedexColors.crtScreenDeep,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: PokedexColors.dpadCharcoal,
                                width: 2,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'MODE: ${activeTab.name.toUpperCase()}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: PokedexTypography.pressStart2P(
                                    size: 7,
                                    color: PokedexColors.ledYellow,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                if (selectedEntry != null && revealed)
                                  Wrap(
                                    spacing: 4,
                                    children: [
                                      for (final type
                                          in selectedEntry.pokemon.types)
                                        PokedexTypePill(
                                          type: type,
                                          compact: true,
                                        ),
                                    ],
                                  )
                                else
                                  Text(
                                    'S:$seenCount  C:$caughtCount  '
                                    '${settings.fieldMode ? "FIELD" : "RES"}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: PokedexTypography.vt323(
                                      size: 16,
                                      color: PokedexColors.crtInkLight,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Container(
                            key: const ValueKey(
                              'landscape_transcript_mini_screen',
                            ),
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: PokedexColors.crtScreenDeep,
                              borderRadius: BorderRadius.circular(7),
                              border: Border.all(
                                color: PokedexColors.dpadCharcoal,
                                width: 2,
                              ),
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Text(
                                  'DEXTER: ${voiceState.connectionState.name.toUpperCase()}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: PokedexTypography.pressStart2P(
                                    size: 7,
                                    color: PokedexColors.crtGreen,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  voiceState.transcripts.isNotEmpty
                                      ? voiceState.transcripts.last.text
                                      : 'TAP VOICE OR HOLD PTT',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: PokedexTypography.vt323(
                                    size: 15,
                                    color: PokedexColors.crtInkLight,
                                    height: 1.0,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 6),
                  // 2x5 Blue 0-9 Numeric Keypad
                  PokedexNumericKeypad(
                    compact: true,
                    digitBuffer: _digitBuffer,
                    errorText: _keypadError,
                    onDigit: _handleKeypadDigit,
                    onClear: _handleKeypadClear,
                    onConfirm: _handleKeypadConfirm,
                    onCycleMode: _handleCycleMode,
                  ),
                  const Spacer(),
                  // Hardware VOICE / CAM / A row
                  Row(
                    children: [
                      Expanded(
                        child: _HardwarePillButton(
                          key: const ValueKey('hardware_voice_pill'),
                          label: 'VOICE',
                          color: voiceState.isMicActive
                              ? PokedexColors.ledGreen
                              : PokedexColors.sensorBlueDark,
                          foregroundColor: voiceState.isMicActive
                              ? PokedexColors.inkDark
                              : PokedexColors.inkLight,
                          onTap: _handleVoicePillToggle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: _HardwarePillButton(
                          key: const ValueKey('hardware_cam_pill'),
                          label: 'CAM',
                          color: activeTab == PokedexShellTab.scanner
                              ? PokedexColors.ledYellow
                              : PokedexColors.dpadCharcoal,
                          foregroundColor: activeTab == PokedexShellTab.scanner
                              ? PokedexColors.inkDark
                              : PokedexColors.inkLight,
                          onTap: _handleCamPillToggle,
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: _HardwarePillButton(
                          key: const ValueKey('hardware_a_button'),
                          label: 'A:SCAN',
                          color: PokedexColors.dpadCharcoal,
                          onTap: _handlePrimaryAButton,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  // Yellow indicator light + INFO / BACK / CRY tactile buttons
                  Row(
                    children: [
                      PokedexLedIndicator(
                        color: PokedexColors.ledYellow,
                        size: 16,
                        glowing: true,
                        pulsing: ledStatus == PokedexLedStatus.scanning ||
                            ledStatus == PokedexLedStatus.speaking,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: PokedexTactileButton(
                          key: const ValueKey('landscape_info_button'),
                          label: 'INFO',
                          compact: true,
                          color: PokedexColors.chassisBezel,
                          foregroundColor: PokedexColors.inkDark,
                          onPressed: () {
                            _feedback();
                            _setDetailTab(PokedexDetailTab.info);
                            if (ref.read(selectedPokemonIdProvider) == null) {
                              ref
                                  .read(selectedPokemonIdProvider.notifier)
                                  .select(1);
                            }
                            ref
                                .read(activePokedexTabProvider.notifier)
                                .selectTab(PokedexShellTab.dex);
                          },
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: PokedexTactileButton(
                          key: const ValueKey('landscape_back_button'),
                          label: 'BACK',
                          compact: true,
                          color: PokedexColors.chassisBezel,
                          foregroundColor: PokedexColors.inkDark,
                          onPressed: () {
                            _feedback();
                            final currentTab =
                                ref.read(activePokedexTabProvider);
                            if (currentTab == PokedexShellTab.dex &&
                                ref.read(selectedPokemonIdProvider) != null) {
                              ref
                                  .read(selectedPokemonIdProvider.notifier)
                                  .clear();
                            } else {
                              ref
                                  .read(activePokedexTabProvider.notifier)
                                  .selectTab(PokedexShellTab.dex);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 5),
                      Expanded(
                        child: PokedexTactileButton(
                          key: const ValueKey('landscape_cry_button'),
                          label: 'CRY',
                          compact: true,
                          color: PokedexColors.sensorBlueDark,
                          onPressed: _handleReplayVoiceOrCry,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  (String, String) _buildMiniLcdReadout({
    required PokedexShellTab activeTab,
    required PokemonEntry? selectedEntry,
    required PokedexSettings settings,
    required int seenCount,
    required int caughtCount,
    required ScannerStatusState scannerState,
    required DexterVoiceState voiceState,
    required PokedexDetailTab detailTab,
  }) {
    if (scannerState.isScanning) {
      return ('SCANNING OPTICS...', scannerState.statusMessage);
    }
    if (activeTab == PokedexShellTab.scanner &&
        scannerState.activeDetection != null) {
      final det = scannerState.activeDetection!;
      return (
        '#${det.pokemonId.toString().padLeft(3, '0')} ${det.name.toUpperCase()}',
        'LOCK ${(det.confidence * 100).round()}% // ${det.source.name.toUpperCase()}',
      );
    }
    if ((voiceState.isPlayingAudio || voiceState.isMicActive) &&
        voiceState.transcripts.isNotEmpty) {
      return (
        voiceState.isPlayingAudio ? 'DEXTER SPEAKING' : 'DEXTER LISTENING',
        voiceState.transcripts.last.text,
      );
    }
    if (selectedEntry != null) {
      final revealed = selectedEntry.isRevealed(fieldMode: settings.fieldMode);
      final name = revealed ? selectedEntry.pokemon.name.toUpperCase() : '???';
      final tag = selectedEntry.isCaught
          ? '[CAUGHT]'
          : selectedEntry.isSeen
              ? '[SEEN]'
              : '[UNSEEN]';
      return (
        '${selectedEntry.pokemon.paddedId} $name $tag',
        'TAB: ${detailTab.label} // ${settings.spriteMode.label}',
      );
    }
    return (
      'KANTO DEX  SEEN:$seenCount',
      voiceState.transcripts.isNotEmpty
          ? 'DEXTER: ${voiceState.transcripts.last.text}'
          : 'CAUGHT:$caughtCount  MODE:${activeTab.name.toUpperCase()}',
    );
  }
}

class _ViewportBezelFrame extends StatelessWidget {
  const _ViewportBezelFrame({
    required this.child,
    required this.onReplayTap,
    required this.onSpeakerTap,
    this.compact = false,
  });

  final Widget child;
  final VoidCallback onReplayTap;
  final VoidCallback onSpeakerTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('recessed_viewport_bezel'),
      padding: EdgeInsets.fromLTRB(
        compact ? 8 : 11,
        compact ? 6 : 8,
        compact ? 8 : 11,
        compact ? 6 : 10,
      ),
      decoration: BoxDecoration(
        color: PokedexColors.chassisBezel,
        borderRadius: BorderRadius.only(
          topLeft: Radius.circular(compact ? 10 : 12),
          topRight: Radius.circular(compact ? 10 : 12),
          bottomRight: Radius.circular(compact ? 10 : 12),
          bottomLeft: Radius.circular(compact ? 20 : 28),
        ),
        border: Border.all(
          color: PokedexColors.chassisBezelShadow,
          width: 2,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x44000000),
            offset: Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top two red dots
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: const [
              _BezelRedDot(),
              SizedBox(width: 14),
              _BezelRedDot(),
            ],
          ),
          SizedBox(height: compact ? 4 : 6),
          // Recessed dark CRT screen
          Expanded(
            child: Box(
              style: PokedexMixStyles.crtScreen(
                padding: EdgeInsets.all(compact ? 6 : 9),
              ),
              child: child,
            ),
          ),
          SizedBox(height: compact ? 4 : 6),
          // Bottom-left red replay button & bottom-right 3 horizontal speaker grille slots
          Row(
            children: [
              Semantics(
                button: true,
                label: 'Replay Pokémon cry or voice',
                child: InkWell(
                  key: const ValueKey('bezel_replay_button'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: onReplayTap,
                  child: Container(
                    width: compact ? 16 : 20,
                    height: compact ? 16 : 20,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: PokedexColors.pokedexRed,
                      border: Border.all(
                        color: PokedexColors.inkDark,
                        width: 1.8,
                      ),
                      boxShadow: const [
                        BoxShadow(
                          color: Color(0x55000000),
                          offset: Offset(0, 1.5),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const Spacer(),
              Text(
                'KANTO CRT',
                style: PokedexTypography.vt323(
                  size: compact ? 14 : 16,
                  color: PokedexColors.inkMuted,
                  height: 1.0,
                ),
              ),
              const Spacer(),
              PokedexSpeakerGrille(
                onTap: onSpeakerTap,
                width: compact ? 32 : 40,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _BezelRedDot extends StatelessWidget {
  const _BezelRedDot();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 7,
      height: 7,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: PokedexColors.pokedexRed,
        border: Border.all(color: PokedexColors.inkDark, width: 1),
      ),
    );
  }
}

class _ShellModeTabBar extends StatelessWidget {
  const _ShellModeTabBar({
    required this.activeTab,
    required this.onSelectTab,
    this.compact = false,
  });

  final PokedexShellTab activeTab;
  final ValueChanged<PokedexShellTab> onSelectTab;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        for (final tab in PokedexShellTab.values) ...[
          Expanded(
            child: InkWell(
              key: ValueKey('shell_tab_${tab.name}'),
              borderRadius: BorderRadius.circular(6),
              onTap: () => onSelectTab(tab),
              child: Container(
                padding: EdgeInsets.symmetric(vertical: compact ? 4 : 6),
                decoration: BoxDecoration(
                  color: activeTab == tab
                      ? PokedexColors.ledGreen
                      : PokedexColors.pokedexRedDark,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(
                    color: PokedexColors.inkDark,
                    width: 1.5,
                  ),
                ),
                alignment: Alignment.center,
                child: Text(
                  switch (tab) {
                    PokedexShellTab.dex => 'DEX',
                    PokedexShellTab.scanner => 'SCAN',
                    PokedexShellTab.voice => 'VOICE',
                    PokedexShellTab.settings => 'CFG',
                  },
                  style: PokedexTypography.pressStart2P(
                    size: compact ? 7 : 8,
                    color: activeTab == tab
                        ? PokedexColors.inkDark
                        : PokedexColors.inkLight,
                    height: 1.1,
                  ),
                ),
              ),
            ),
          ),
          if (tab != PokedexShellTab.settings) const SizedBox(width: 4),
        ],
      ],
    );
  }
}

class _RoundAButton extends StatelessWidget {
  const _RoundAButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'A Scan or Confirm',
      child: PressableBox(
        onPress: onTap,
        style: PokedexMixStyles.tactileButton(
          color: PokedexColors.dpadCharcoal,
          pressedColor: PokedexColors.dpadPressed,
          radius: 26,
          padding: const EdgeInsets.all(0),
        ),
        child: SizedBox(
          width: 46,
          height: 46,
          child: Center(
            child: StyledText(
              'A',
              style: TextStyler()
                  .fontFamily(PokedexFonts.pressStart2P)
                  .fontSize(13)
                  .color(PokedexColors.inkLight),
            ),
          ),
        ),
      ),
    );
  }
}

class _HardwarePillButton extends StatelessWidget {
  const _HardwarePillButton({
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
    return PressableBox(
      onPress: onTap,
      semanticsLabel: label,
      style: PokedexMixStyles.tactileButton(
        color: color,
        radius: 14,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      ),
      child: Center(
        child: StyledText(
          label,
          style: TextStyler()
              .fontFamily(PokedexFonts.pressStart2P)
              .fontSize(7.5)
              .color(foregroundColor)
              .height(1.1),
        ),
      ),
    );
  }
}

class _ChassisMicroActionButton extends StatelessWidget {
  const _ChassisMicroActionButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        borderRadius: BorderRadius.circular(6),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: PokedexColors.pokedexRedDark,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: PokedexColors.inkDark, width: 1.5),
          ),
          child: Icon(icon, size: 14, color: PokedexColors.inkLight),
        ),
      ),
    );
  }
}

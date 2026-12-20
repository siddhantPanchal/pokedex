import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mix/mix.dart';

import 'core/audio/pokedex_sfx_service.dart';
import 'core/providers/app_providers.dart';
import 'core/theme/pokedex_theme.dart';
import 'data/models/pokemon_model.dart';
import 'data/repositories/pokedex_repository.dart';
import 'features/scanner/scanner_feature.dart';
import 'features/voice/voice_feature.dart';
import 'ui/chassis/pokedex_chassis.dart';

/// Shared Riverpod overrides binding the Cactus Mirage + Gemini Vision scanner
/// and Gemini Live ("Dexter") voice services into the app shell.
List<Override> get pokedexAppOverrides => [
      visionPipelineServiceProvider.overrideWith(createVisionPipelineService),
      dexterLiveServiceProvider.overrideWith(createDexterLiveService),
    ];

/// Resolves the WebSocket `/ws/live` URI (`http://` -> `ws://`, `https://` -> `wss://`)
/// from the configured backend URL.
Uri resolveDexterLiveWebSocketUri(String backendUrl) {
  return PokedexSettings(backendUrl: backendUrl).liveWebSocketUri;
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(
    ProviderScope(
      overrides: pokedexAppOverrides,
      child: const PokedexApp.wired(),
    ),
  );
}

/// Root Gen-1 Pokédex application shell.
///
/// The default `const PokedexApp()` constructor preserves [PokedexStarterShell]
/// compatibility for starter smoke tests (`test/widget_test.dart`), while
/// [PokedexApp.wired] launches the full hardware-clamshell Pokédex shell.
class PokedexApp extends StatelessWidget {
  const PokedexApp({super.key, this.home})
      : _wired = false,
        showBootCover = true,
        autoOpenBootCover = true,
        enableCamera = true;

  const PokedexApp.wired({
    super.key,
    this.showBootCover = true,
    this.autoOpenBootCover = true,
    this.enableCamera = true,
  })  : _wired = true,
        home = null;

  final Widget? home;
  final bool _wired;
  final bool showBootCover;
  final bool autoOpenBootCover;
  final bool enableCamera;

  @override
  Widget build(BuildContext context) {
    return pokedexMixScope(
      child: MaterialApp(
        title: 'Kanto Pokédex',
        debugShowCheckedModeBanner: false,
        theme: PokedexTheme.materialTheme(),
        home: home ??
            (_wired
                ? PokedexLiveShell(
                    showBootCover: showBootCover,
                    autoOpenBootCover: autoOpenBootCover,
                    enableCamera: enableCamera,
                  )
                : const PokedexStarterShell()),
      ),
    );
  }
}

/// Full Gen-1 Kanto Pokédex shell wiring [PokedexChassis] to [PokedexScannerViewport]
/// and [GeminiDexterLiveService].
class PokedexLiveShell extends ConsumerStatefulWidget {
  const PokedexLiveShell({
    super.key,
    this.showBootCover = true,
    this.autoOpenBootCover = true,
    this.enableCamera = true,
  });

  final bool showBootCover;
  final bool autoOpenBootCover;
  final bool enableCamera;

  @override
  ConsumerState<PokedexLiveShell> createState() => _PokedexLiveShellState();
}

class _PokedexLiveShellState extends ConsumerState<PokedexLiveShell> {
  bool _initialTabApplied = false;

  @override
  void initState() {
    super.initState();
    Future<void>.microtask(_applyInitialLaunchTab);
  }

  Future<void> _applyInitialLaunchTab() async {
    if (!mounted || _initialTabApplied) return;
    if (ref.read(fieldModeProvider)) {
      ref
          .read(activePokedexTabProvider.notifier)
          .selectTab(PokedexShellTab.scanner);
    }

    final settings = await ref.read(pokedexSettingsProvider.future);
    if (!mounted || _initialTabApplied) return;
    _initialTabApplied = true;
    ref.read(activePokedexTabProvider.notifier).selectTab(
          settings.fieldMode ? PokedexShellTab.scanner : PokedexShellTab.dex,
        );
  }

  Future<void> _ensureDexterConnected() async {
    final live = ref.read(dexterLiveServiceProvider);
    final settings = ref.read(pokedexSettingsProvider).value;
    final wsUri = settings?.liveWebSocketUri ??
        resolveDexterLiveWebSocketUri(ref.read(backendUrlProvider));

    if (live is GeminiDexterLiveService) {
      if (!live.isSocketConnected) {
        await live.connect(wsUri);
      }
      return;
    }

    final voiceState = ref.read(dexterVoiceStateProvider);
    if (!voiceState.isConnected) {
      await live.connect(wsUri);
    }
  }

  Future<void> _handleToggleVoice() async {
    await _ensureDexterConnected();
    if (!mounted) return;
    final live = ref.read(dexterLiveServiceProvider);
    if (live is GeminiDexterLiveService) {
      await live.toggleDuplexMic();
      return;
    }

    final isMicActive = ref.read(dexterVoiceStateProvider).isMicActive;
    if (isMicActive) {
      await live.stopMicStream();
    } else {
      await live.startMicStream();
    }
  }

  Future<void> _handlePushToTalkStart() async {
    await _ensureDexterConnected();
    if (!mounted) return;
    final live = ref.read(dexterLiveServiceProvider);
    if (live is GeminiDexterLiveService) {
      await live.startPushToTalk();
    } else {
      await live.startMicStream();
    }
  }

  Future<void> _handlePushToTalkEnd() async {
    final live = ref.read(dexterLiveServiceProvider);
    if (live is GeminiDexterLiveService) {
      await live.stopPushToTalk();
    } else {
      await live.stopMicStream();
      await live.endTurn();
    }
  }

  Future<void> _handleSendTextPrompt(String prompt) async {
    await _ensureDexterConnected();
    if (!mounted) return;
    await ref.read(dexterLiveServiceProvider).sendTextPrompt(prompt);
  }

  void _handleTriggerScan() {
    ref.read(scanTriggerProvider.notifier).trigger();
    unawaited(_ensureDexterConnected());
  }

  void _handlePokemonLocked(VisionDetection detection) {
    if (!mounted) return;
    if (detection.isValidGen1) {
      ref.read(selectedPokemonIdProvider.notifier).select(detection.pokemonId);
    }
  }

  @override
  Widget build(BuildContext context) {
    final voiceAmplitude = ref.watch(dexterVoiceAmplitudeProvider);
    final detailTab = ref.watch(dexterDetailTabProvider);

    return PokedexChassis(
      showBootCover: widget.showBootCover,
      autoOpenBootCover: widget.autoOpenBootCover,
      voiceAmplitude: voiceAmplitude,
      activeDetailTab: detailTab,
      onDetailTabChanged: (tab) =>
          ref.read(dexterDetailTabProvider.notifier).selectTab(tab),
      onToggleVoice: () => unawaited(_handleToggleVoice()),
      onPushToTalkStart: () => unawaited(_handlePushToTalkStart()),
      onPushToTalkEnd: () => unawaited(_handlePushToTalkEnd()),
      onTriggerScan: _handleTriggerScan,
      onSendTextPrompt: (prompt) => unawaited(_handleSendTextPrompt(prompt)),
      scannerViewportBuilder: (_) => PokedexScannerViewport(
        enableCamera: widget.enableCamera,
        onPokemonLocked: _handlePokemonLocked,
      ),
    );
  }
}

/// Minimal Gen-1 hardware shell verifying core theme, Mix tokens, Drift counts,
/// Riverpod contracts, and 8-bit SFX wiring (used by `test/widget_test.dart`).
class PokedexStarterShell extends ConsumerWidget {
  const PokedexStarterShell({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeTab = ref.watch(activePokedexTabProvider);
    final settingsAsync = ref.watch(pokedexSettingsProvider);
    final seenAsync = ref.watch(seenCountProvider);
    final caughtAsync = ref.watch(caughtCountProvider);
    final ledStatus = ref.watch(pokedexLedStatusProvider);

    final settings = settingsAsync.value ?? const PokedexSettings();
    final seenCount = seenAsync.value ?? 0;
    final caughtCount = caughtAsync.value ?? 0;
    final sfx = ref.read(pokedexSfxServiceProvider);

    final mainLensColor = switch (ledStatus) {
      PokedexLedStatus.alert => PokedexColors.ledRed,
      PokedexLedStatus.scanning => PokedexColors.ledYellow,
      PokedexLedStatus.speaking => PokedexColors.ledGreen,
      _ => PokedexColors.sensorBlue,
    };

    return Scaffold(
      backgroundColor: PokedexColors.pokedexRed,
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Top Gen-1 hardware sensor array
              Row(
                children: [
                  PokedexLedIndicator(
                    color: mainLensColor,
                    size: 46,
                    rimColor: PokedexColors.inkLight,
                    rimWidth: 3.5,
                    pulsing: ledStatus == PokedexLedStatus.scanning ||
                        ledStatus == PokedexLedStatus.listening ||
                        ledStatus == PokedexLedStatus.speaking,
                  ),
                  const SizedBox(width: 14),
                  const PokedexLedIndicator(
                    color: PokedexColors.ledRed,
                    size: 14,
                  ),
                  const SizedBox(width: 8),
                  const PokedexLedIndicator(
                    color: PokedexColors.ledYellow,
                    size: 14,
                  ),
                  const SizedBox(width: 8),
                  const PokedexLedIndicator(
                    color: PokedexColors.ledGreen,
                    size: 14,
                  ),
                  const Spacer(),
                  StyledText(
                    'KANTO #001-151',
                    style: PokedexTypography.pixelTitleStyler(size: 10),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Classic #DEDEDE bezel + recessed CRT display
              Expanded(
                child: Box(
                  style: PokedexMixStyles.bezelFrame(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Box(
                          style: PokedexMixStyles.crtScreen(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                mainAxisAlignment:
                                    MainAxisAlignment.spaceBetween,
                                children: [
                                  StyledText(
                                    'DEXTER OS v1.0',
                                    style: PokedexTypography.pixelTitleStyler(
                                      size: 10,
                                      color: PokedexColors.ledGreen,
                                    ),
                                  ),
                                  StyledText(
                                    activeTab.name.toUpperCase(),
                                    style: PokedexTypography.pixelTitleStyler(
                                      size: 10,
                                      color: PokedexColors.ledYellow,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 14),
                              Text(
                                'SEEN: $seenCount / 151   CAUGHT: $caughtCount / 151',
                                style: PokedexTypography.lcdBody,
                              ),
                              const SizedBox(height: 6),
                              Text(
                                'MODE: ${settings.fieldMode ? "FIELD (MASKED)" : "RESEARCHER (OPEN)"}',
                                style: PokedexTypography.lcdStat,
                              ),
                              Text(
                                'ARTWORK: ${settings.spriteMode.label}',
                                style: PokedexTypography.lcdStat,
                              ),
                              Text(
                                'RELAY: ${settings.normalizedBackendUrl}',
                                style: PokedexTypography.lcdStat,
                              ),
                              const SizedBox(height: 14),
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: const [
                                  PokedexTypePill(type: 'Grass'),
                                  PokedexTypePill(type: 'Fire'),
                                  PokedexTypePill(type: 'Water'),
                                  PokedexTypePill(type: 'Electric'),
                                ],
                              ),
                              const Spacer(),
                              Row(
                                children: [
                                  Expanded(
                                    child: PokedexTactileButton(
                                      compact: true,
                                      label: settings.fieldMode
                                          ? 'RESEARCHER'
                                          : 'FIELD MODE',
                                      color: PokedexColors.sensorBlueDark,
                                      onPressed: () {
                                        sfx.playBeep();
                                        ref
                                            .read(pokedexSettingsProvider
                                                .notifier)
                                            .toggleFieldMode();
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: PokedexTactileButton(
                                      compact: true,
                                      label: settings.spriteMode ==
                                              SpriteMode.official
                                          ? '1996 PIXEL'
                                          : 'OFFICIAL',
                                      color: PokedexColors.dpadCharcoal,
                                      onPressed: () {
                                        sfx.playBeep();
                                        ref
                                            .read(pokedexSettingsProvider
                                                .notifier)
                                            .toggleSpriteMode();
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          const PokedexLedIndicator(
                            color: PokedexColors.ledRed,
                            size: 12,
                          ),
                          const Spacer(),
                          Text(
                            'MODEL: DEXTER-01',
                            style: PokedexTypography.bezelLabel,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 14),
              // Bottom tactile navigation buttons
              Row(
                children: [
                  for (final tab in PokedexShellTab.values) ...[
                    Expanded(
                      child: PokedexTactileButton(
                        compact: true,
                        label: switch (tab) {
                          PokedexShellTab.dex => 'DEX',
                          PokedexShellTab.scanner => 'SCAN',
                          PokedexShellTab.voice => 'VOICE',
                          PokedexShellTab.settings => 'CFG',
                        },
                        color: activeTab == tab
                            ? PokedexColors.ledGreen
                            : PokedexColors.dpadCharcoal,
                        foregroundColor: activeTab == tab
                            ? PokedexColors.inkDark
                            : PokedexColors.inkLight,
                        onPressed: () {
                          sfx.playSfx(
                            tab == PokedexShellTab.scanner
                                ? PokedexSfx.scan
                                : PokedexSfx.beep,
                          );
                          ref
                              .read(activePokedexTabProvider.notifier)
                              .selectTab(tab);
                        },
                      ),
                    ),
                    if (tab != PokedexShellTab.settings)
                      const SizedBox(width: 8),
                  ],
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

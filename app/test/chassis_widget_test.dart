import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/audio/pokedex_sfx_service.dart';
import 'package:app/core/providers/app_providers.dart';
import 'package:app/core/theme/pokedex_theme.dart';
import 'package:app/data/db/pokedex_database.dart';
import 'package:app/data/models/pokemon_model.dart';
import 'package:app/data/repositories/pokedex_repository.dart';
import 'package:app/features/scanner/scanner_feature.dart';
import 'package:app/features/voice/voice_feature.dart';
import 'package:app/main.dart';
import 'package:app/ui/chassis/clamshell_boot_cover.dart';
import 'package:app/ui/chassis/pokedex_chassis.dart';

class _SpyAudioAdapter implements PokedexAudioAdapter {
  final List<String> playedAssets = [];

  @override
  Future<void> playAsset(
    String assetPath, {
    required bool lowLatency,
    required double volume,
  }) async {
    playedAssets.add(assetPath);
  }

  @override
  Future<void> stop() async {}

  @override
  Future<void> dispose() async {}
}

Future<PokedexRepository> _createPreloadedRepo(
  WidgetTester tester,
  PokedexDatabase db,
) async {
  final repo = PokedexRepository(database: db);
  await tester.runAsync(() => repo.loadCatalog());
  return repo;
}

Widget _buildTestHarness({
  required PokedexDatabase db,
  required PokedexRepository repo,
  required PokedexSfxService sfx,
  WidgetBuilder? scannerViewportBuilder,
  double voiceAmplitude = 0.0,
  VoidCallback? onToggleVoice,
  VoidCallback? onPushToTalkStart,
  VoidCallback? onPushToTalkEnd,
  VoidCallback? onTriggerScan,
  ValueChanged<String>? onSendTextPrompt,
  bool showBootCover = false,
  bool autoOpenBootCover = true,
  ClamshellBootCoverController? bootCoverController,
}) {
  return ProviderScope(
    overrides: [
      pokedexDatabaseProvider.overrideWithValue(db),
      pokedexRepositoryProvider.overrideWithValue(repo),
      pokedexSfxServiceProvider.overrideWithValue(sfx),
    ],
    child: pokedexMixScope(
      child: MaterialApp(
        theme: PokedexTheme.materialTheme(),
        home: PokedexChassis(
          scannerViewportBuilder: scannerViewportBuilder,
          voiceAmplitude: voiceAmplitude,
          onToggleVoice: onToggleVoice,
          onPushToTalkStart: onPushToTalkStart,
          onPushToTalkEnd: onPushToTalkEnd,
          onTriggerScan: onTriggerScan,
          onSendTextPrompt: onSendTextPrompt,
          showBootCover: showBootCover,
          autoOpenBootCover: autoOpenBootCover,
          bootCoverController: bootCoverController,
        ),
      ),
    ),
  );
}

Future<void> _disposeTestTree(WidgetTester tester, PokedexDatabase db) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(Duration.zero);
  await db.close();
}

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  group('PokedexChassis Adaptive Layouts & Hardware Controls', () {
    testWidgets('Portrait 390x844 renders all modes with zero overflow',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = await _createPreloadedRepo(tester, db);
      final sfxAdapter = _SpyAudioAdapter();
      final cryAdapter = _SpyAudioAdapter();
      final sfx = PokedexSfxService(
        sfxAdapter: sfxAdapter,
        cryAdapter: cryAdapter,
      );

      var scanTriggered = 0;
      var voiceToggled = 0;
      var pttStarted = 0;
      var pttEnded = 0;
      String? lastPrompt;

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _buildTestHarness(
          db: db,
          repo: repo,
          sfx: sfx,
          voiceAmplitude: 0.75,
          onTriggerScan: () => scanTriggered++,
          onToggleVoice: () => voiceToggled++,
          onPushToTalkStart: () => pttStarted++,
          onPushToTalkEnd: () => pttEnded++,
          onSendTextPrompt: (p) => lastPrompt = p,
          scannerViewportBuilder: (_) => Container(
            key: const ValueKey('injected_scanner_widget'),
            color: const Color(0xFF0A2010),
            child: const Center(child: Text('LIVE CAM')),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('pokedex_portrait_layout')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('pokedex_blue_dome_lens')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('recessed_viewport_bezel')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('green_mini_lcd')), findsOneWidget);
      expect(find.byKey(const ValueKey('bezel_replay_button')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('speaker_grille_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('dpad_up')), findsOneWidget);
      expect(find.byKey(const ValueKey('hardware_a_button')), findsOneWidget);
      expect(find.byKey(const ValueKey('hardware_voice_pill')), findsOneWidget);
      expect(find.byKey(const ValueKey('hardware_cam_pill')), findsOneWidget);

      // Tap CAM pill -> switches to Scanner Mode showing injected builder
      await tester.tap(find.byKey(const ValueKey('hardware_cam_pill')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('injected_scanner_widget')),
          findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap A button in Scanner Mode -> triggers onTriggerScan + sfx_scan
      await tester.tap(find.byKey(const ValueKey('hardware_a_button')));
      await tester.pump();
      expect(scanTriggered, 1);
      expect(sfxAdapter.playedAssets, contains(PokedexSfx.scan.assetPath));

      // Tap VOICE pill -> triggers onToggleVoice
      await tester.tap(find.byKey(const ValueKey('hardware_voice_pill')));
      await tester.pump();
      expect(voiceToggled, 1);

      // Open Voice Console tab -> test PTT & quick prompt chip
      await tester.tap(find.byKey(const ValueKey('shell_tab_voice')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('voice_console_view')), findsOneWidget);
      expect(tester.takeException(), isNull);

      final pttFinder = find.byKey(const ValueKey('voice_ptt_pad'));
      final gesture = await tester.startGesture(tester.getCenter(pttFinder));
      await tester.pump();
      expect(pttStarted, 1);
      await gesture.up();
      await tester.pump();
      expect(pttEnded, 1);

      await tester.tap(find.byKey(const ValueKey('voice_quick_prompt_0')));
      await tester.pump();
      expect(lastPrompt, 'Weaknesses?');

      // Switch to Settings tab -> check zero overflow
      await tester.tap(find.byKey(const ValueKey('shell_tab_settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings_mode_view')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _disposeTestTree(tester, db);
    });

    testWidgets(
        'Landscape 844x390 renders Two-Flap Open Kanto Clamshell with zero overflow',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = await _createPreloadedRepo(tester, db);
      final sfxAdapter = _SpyAudioAdapter();
      final cryAdapter = _SpyAudioAdapter();
      final sfx = PokedexSfxService(
        sfxAdapter: sfxAdapter,
        cryAdapter: cryAdapter,
      );

      await tester.binding.setSurfaceSize(const Size(844, 390));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_buildTestHarness(db: db, repo: repo, sfx: sfx));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('pokedex_landscape_layout')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('landscape_clamshell_hinge')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('landscape_status_mini_screen')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('landscape_transcript_mini_screen')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('landscape_info_button')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('landscape_back_button')),
          findsOneWidget);
      expect(
          find.byKey(const ValueKey('landscape_cry_button')), findsOneWidget);
      for (var d = 0; d <= 9; d++) {
        expect(find.byKey(ValueKey('keypad_$d')), findsOneWidget);
      }

      // Cycle through all 4 viewport modes in Landscape to verify zero overflow
      for (final tab in PokedexShellTab.values) {
        await tester.tap(find.byKey(ValueKey('shell_tab_${tab.name}')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull,
            reason: 'Overflow in Landscape ${tab.name}');
      }

      // Tap INFO -> opens #001 in Dex Detail, then CRY plays cry, BACK returns to directory
      await tester.tap(find.byKey(const ValueKey('landscape_info_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_detail_view_1')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('landscape_cry_button')));
      await tester.pump();
      expect(cryAdapter.playedAssets, contains('audio/cries/1.ogg'));

      await tester.tap(find.byKey(const ValueKey('landscape_back_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_directory_view')), findsOneWidget);

      await _disposeTestTree(tester, db);
    });

    testWidgets(
        'ClamshellBootCover shows closed shell, plays sfx_open on tap, and opens cleanly',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = await _createPreloadedRepo(tester, db);
      final sfxAdapter = _SpyAudioAdapter();
      final sfx = PokedexSfxService(
        sfxAdapter: sfxAdapter,
        cryAdapter: _SpyAudioAdapter(),
      );
      final coverController = ClamshellBootCoverController();

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _buildTestHarness(
          db: db,
          repo: repo,
          sfx: sfx,
          showBootCover: true,
          autoOpenBootCover: false,
          bootCoverController: coverController,
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('clamshell_boot_cover')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('boot_cover_cyan_emblem')), findsOneWidget);
      expect(
          find.byKey(const ValueKey('boot_cover_hinge_seam')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap boot cover -> plays sfx_open.wav and swings open with 3D perspective
      await tester.tap(find.byKey(const ValueKey('clamshell_boot_cover')));
      await tester.pump(const Duration(milliseconds: 250));
      expect(sfxAdapter.playedAssets, contains(PokedexSfx.open.assetPath));

      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('clamshell_boot_cover')), findsNothing);
      expect(coverController.isOpen, isTrue);

      // Re-close cover via chassis clasp button, then skip-open
      await tester.tap(find.byKey(const ValueKey('close_boot_cover_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('clamshell_boot_cover')), findsOneWidget);
      expect(coverController.isOpen, isFalse);

      await tester.tap(find.byKey(const ValueKey('boot_cover_skip_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('clamshell_boot_cover')), findsNothing);

      coverController.dispose();
      await _disposeTestTree(tester, db);
    });

    testWidgets('D-Pad navigates #001..#151 and cycles INFO|STATS|MOVES|EVO tabs',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = await _createPreloadedRepo(tester, db);
      final sfxAdapter = _SpyAudioAdapter();
      final sfx = PokedexSfxService(
        sfxAdapter: sfxAdapter,
        cryAdapter: _SpyAudioAdapter(),
      );

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_buildTestHarness(db: db, repo: repo, sfx: sfx));
      await tester.pumpAndSettle();

      // Switch to Researcher Mode first so full entry names & tabs are visible
      await tester.tap(find.byKey(const ValueKey('shell_tab_settings')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey('settings_field_researcher_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('shell_tab_dex')));
      await tester.pumpAndSettle();

      // D-Pad Down from directory -> #001 Bulbasaur, Down again -> #002 Ivysaur, Up -> #001
      await tester.tap(find.byKey(const ValueKey('dpad_down')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_detail_view_1')), findsOneWidget);
      expect(find.textContaining('#001 BULBASAUR'), findsWidgets);

      await tester.tap(find.byKey(const ValueKey('dpad_down')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_detail_view_2')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('dpad_up')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_detail_view_1')), findsOneWidget);

      // D-Pad Right switches INFO -> STATS -> MOVES -> EVO; Left reverses
      expect(find.byKey(const ValueKey('detail_panel_info')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('dpad_right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail_panel_stats')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('dpad_right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail_panel_moves')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('dpad_right')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail_panel_evo')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('dpad_left')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail_panel_moves')), findsOneWidget);
      expect(sfxAdapter.playedAssets, contains(PokedexSfx.beep.assetPath));

      await _disposeTestTree(tester, db);
    });

    testWidgets('0-9 Blue Keypad jumps 0, 2, 5 -> #025 Pikachu', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = await _createPreloadedRepo(tester, db);
      final sfxAdapter = _SpyAudioAdapter();
      final sfx = PokedexSfxService(
        sfxAdapter: sfxAdapter,
        cryAdapter: _SpyAudioAdapter(),
      );

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_buildTestHarness(db: db, repo: repo, sfx: sfx));
      await tester.pumpAndSettle();

      // Open Portrait slide-out 0-9 keypad drawer
      await tester.tap(find.byKey(const ValueKey('keypad_drawer_toggle')));
      await tester.pumpAndSettle();

      // Enter 0, 2, 5 -> jumps to #025
      await tester.tap(find.byKey(const ValueKey('keypad_0')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('keypad_2')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('keypad_5')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('dex_detail_view_25')), findsOneWidget);
      expect(sfxAdapter.playedAssets, contains(PokedexSfx.lock.assetPath));

      // Confirm OK closes drawer cleanly
      await tester.tap(find.byKey(const ValueKey('keypad_ok')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_detail_view_25')), findsOneWidget);

      // Re-open drawer, test invalid code 9, 9, 9 -> ERR 001-151 + CLR
      await tester.tap(find.byKey(const ValueKey('keypad_drawer_toggle')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('keypad_9')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('keypad_9')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('keypad_9')));
      await tester.pump();
      expect(find.text('ERR 001-151'), findsOneWidget);
      expect(sfxAdapter.playedAssets, contains(PokedexSfx.error.assetPath));

      await tester.tap(find.byKey(const ValueKey('keypad_clr')));
      await tester.pump();
      expect(find.text('#---'), findsOneWidget);

      await _disposeTestTree(tester, db);
    });

    testWidgets(
        'Field Mode masks unseen entries as ??? vs Researcher Toggle & Settings Backend URL save',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = await _createPreloadedRepo(tester, db);
      final sfx = PokedexSfxService.noop();

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(_buildTestHarness(db: db, repo: repo, sfx: sfx));
      await tester.pumpAndSettle();

      // In Field Mode (default true), unseen #001 shows ??? mask
      await tester.tap(find.byKey(const ValueKey('dex_entry_row_1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_detail_view_1')), findsOneWidget);
      expect(find.byKey(const ValueKey('detail_silhouette_mask')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('detail_masked_notice')), findsOneWidget);
      expect(find.text('???'), findsWidgets);

      // Go to Settings -> verify default URL & adb reverse hint, save custom Backend URL, toggle Researcher Mode
      await tester.tap(find.byKey(const ValueKey('shell_tab_settings')));
      await tester.pumpAndSettle();

      expect(find.textContaining('adb reverse tcp:8000 tcp:8000'),
          findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('settings_backend_url_input')),
        'https://kanto-relay.example.com:9000/',
      );
      await tester.tap(find.byKey(const ValueKey('settings_save_url_button')));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('https://kanto-relay.example.com:9000'),
        findsWidgets,
      );

      // Verify persisted to SharedPreferences via fresh repository check
      final verifyRepo = PokedexRepository(database: db);
      final savedSettings = await verifyRepo.loadSettings();
      expect(savedSettings.backendUrl, 'https://kanto-relay.example.com:9000');

      // Toggle Field Mode -> Researcher Mode
      await tester
          .tap(find.byKey(const ValueKey('settings_field_researcher_toggle')));
      await tester.pumpAndSettle();
      expect(find.text('RESEARCHER'), findsOneWidget);

      // Return to Dex Detail #001 -> Bulbasaur is now unmasked!
      await tester.tap(find.byKey(const ValueKey('shell_tab_dex')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('detail_silhouette_mask')), findsNothing);
      expect(find.byKey(const ValueKey('detail_artwork_frame')), findsOneWidget);
      expect(find.text('BULBASAUR'), findsOneWidget);

      // Toggle Sprite Mode OFFICIAL -> 1996 PIXEL
      expect(find.text(SpriteMode.official.label), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('detail_sprite_mode_toggle')));
      await tester.pumpAndSettle();
      expect(find.text(SpriteMode.pixel.label), findsOneWidget);

      // Mark #001 SEEN & CAUGHT via Pokéball buttons, verify counts in green LCD
      await tester.tap(find.byKey(const ValueKey('detail_mark_caught_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('[CAUGHT]'), findsWidgets);

      await _disposeTestTree(tester, db);
    });
  });

  group('Wired PokedexApp Integration', () {
    testWidgets(
        'PokedexApp.wired boots on Scanner in Field Mode, opens clamshell, and switches all tabs',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final db = PokedexDatabase.memory();
      final repo = await _createPreloadedRepo(tester, db);
      final sfxAdapter = _SpyAudioAdapter();
      final sfx = PokedexSfxService(
        sfxAdapter: sfxAdapter,
        cryAdapter: _SpyAudioAdapter(),
      );

      expect(
        resolveDexterLiveWebSocketUri('http://127.0.0.1:8000').toString(),
        'ws://127.0.0.1:8000/ws/live',
      );
      expect(
        resolveDexterLiveWebSocketUri('https://kanto.example.com/').toString(),
        'wss://kanto.example.com/ws/live',
      );

      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            ...pokedexAppOverrides,
            pokedexDatabaseProvider.overrideWithValue(db),
            pokedexRepositoryProvider.overrideWithValue(repo),
            pokedexSfxServiceProvider.overrideWithValue(sfx),
          ],
          child: PokedexApp.wired(
            showBootCover: true,
            autoOpenBootCover: true,
            enableCamera: false,
          ),
        ),
      );

      // Frame 0 shows closed clamshell cover; advancing past 900ms opens it and reveals Scanner
      await tester.pump();
      expect(find.byKey(const ValueKey('clamshell_boot_cover')), findsOneWidget);

      await tester.pump(const Duration(milliseconds: 950));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('clamshell_boot_cover')), findsNothing);
      expect(sfxAdapter.playedAssets, contains(PokedexSfx.open.assetPath));
      expect(find.byType(PokedexScannerViewport), findsOneWidget);

      // Switch to Dex tab -> Directory view; D-Pad Right syncs dexterDetailTabProvider
      await tester.tap(find.byKey(const ValueKey('shell_tab_dex')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_directory_view')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('dpad_down')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('dex_detail_view_1')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('dpad_right')));
      await tester.pumpAndSettle();
      final element = tester.element(find.byType(PokedexLiveShell));
      final container = ProviderScope.containerOf(element);
      expect(container.read(dexterDetailTabProvider), 'stats');

      // Switch to Voice Console and Settings tabs cleanly
      await tester.tap(find.byKey(const ValueKey('shell_tab_voice')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('voice_console_view')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('shell_tab_settings')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('settings_mode_view')), findsOneWidget);
      expect(tester.takeException(), isNull);

      await _disposeTestTree(tester, db);
    });
  });
}

import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/core/audio/pokedex_sfx_service.dart';
import 'package:app/core/providers/app_providers.dart';
import 'package:app/data/db/pokedex_database.dart';
import 'package:app/main.dart';

void main() {
  setUpAll(() {
    driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  });

  testWidgets('PokedexApp starter shell renders Gen-1 hardware controls',
      (WidgetTester tester) async {
    SharedPreferences.setMockInitialValues({});
    final db = PokedexDatabase.memory();

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          pokedexDatabaseProvider.overrideWithValue(db),
          pokedexSfxServiceProvider.overrideWithValue(PokedexSfxService.noop()),
        ],
        child: const PokedexApp(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('DEXTER OS v1.0'), findsOneWidget);
    expect(find.text('KANTO #001-151'), findsOneWidget);
    expect(find.text('SEEN: 0 / 151   CAUGHT: 0 / 151'), findsOneWidget);

    await tester.tap(find.text('SCAN'));
    await tester.pump();
    expect(find.text('SCANNER'), findsOneWidget);

    // Unmount widget tree and flush Drift's StreamQueryStore close timer.
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(Duration.zero);
    await db.close();
  });
}

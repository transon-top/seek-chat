import 'dart:ui' show Tristate;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:seek_chat/app/localization.dart';
import 'package:seek_chat/shared/theme.dart';
import 'package:seek_chat/features/settings/settings_personalization_page.dart';
import 'package:seek_chat/l10n/generated/app_localizations.dart';
import 'package:seek_chat/shared/prefs/preferences_provider.dart';
import 'package:seek_chat/shared/prefs/thinking_display_store.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    binding.platformDispatcher.localesTestValue = const [Locale('zh')];
  });

  tearDown(() => binding.platformDispatcher.clearLocalesTestValue());

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: ShadTheme(
          data: buildShadTheme(brightness: Brightness.light, chinese: true),
          child: MaterialApp(
            locale: const Locale('zh'),
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: const PersonalizationSettingsPage(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  const rowKey = Key('settings-thinking-auto-collapse');
  const switchKey = Key('settings-thinking-auto-collapse-switch');

  testWidgets('shows the auto-collapse switch off by default', (tester) async {
    await pumpPage(tester);

    expect(find.text('思考内容自动折叠'), findsOneWidget);
    expect(find.byKey(const Key('settings-skills')), findsOneWidget);
    expect(tester.widget<ShadSwitch>(find.byKey(switchKey)).value, isFalse);
  });

  testWidgets('tapping the switch persists the choice immediately', (
    tester,
  ) async {
    await pumpPage(tester);

    await tester.tap(find.byKey(switchKey));
    await tester.pumpAndSettle();

    expect(prefs.getBool(ThinkingDisplayStore.autoCollapseKey), isTrue);
    expect(tester.widget<ShadSwitch>(find.byKey(switchKey)).value, isTrue);

    await tester.tap(find.byKey(switchKey));
    await tester.pumpAndSettle();

    expect(prefs.getBool(ThinkingDisplayStore.autoCollapseKey), isFalse);
    expect(tester.widget<ShadSwitch>(find.byKey(switchKey)).value, isFalse);
  });

  testWidgets('tapping the row label also toggles the switch once', (
    tester,
  ) async {
    await pumpPage(tester);

    await tester.tap(find.text('思考内容自动折叠'));
    await tester.pumpAndSettle();

    expect(prefs.getBool(ThinkingDisplayStore.autoCollapseKey), isTrue);
    expect(tester.widget<ShadSwitch>(find.byKey(switchKey)).value, isTrue);
  });

  testWidgets('restores a stored choice after remounting', (tester) async {
    prefs = await () async {
      SharedPreferences.setMockInitialValues({
        ThinkingDisplayStore.autoCollapseKey: true,
      });
      return SharedPreferences.getInstance();
    }();
    await pumpPage(tester);

    expect(tester.widget<ShadSwitch>(find.byKey(switchKey)).value, isTrue);
    expect(find.byKey(rowKey), findsOneWidget);
  });

  testWidgets('announces the row as a toggle and keeps skills reachable', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await pumpPage(tester);

    final flags = tester
        .getSemantics(find.byKey(rowKey))
        .getSemanticsData()
        .flagsCollection;
    expect(flags.isToggled, Tristate.isFalse);
    expect(tester.getSemantics(find.byKey(rowKey)).label, contains('思考内容自动折叠'));
    expect(find.byKey(const Key('settings-skills')), findsOneWidget);

    await tester.tap(find.byKey(rowKey));
    await tester.pumpAndSettle();
    expect(
      tester
          .getSemantics(find.byKey(rowKey))
          .getSemanticsData()
          .flagsCollection
          .isToggled,
      Tristate.isTrue,
    );
    semantics.dispose();
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:seek_chat/app/localization.dart';
import 'package:seek_chat/shared/theme.dart';
import 'package:seek_chat/features/settings/settings_page.dart';
import 'package:seek_chat/features/settings/settings_personalization_page.dart';
import 'package:seek_chat/features/settings/settings_skill_edit_page.dart';
import 'package:seek_chat/features/settings/settings_skills_page.dart';
import 'package:seek_chat/l10n/generated/app_localizations.dart';
import 'package:seek_chat/shared/models/skill.dart';
import 'package:seek_chat/shared/prefs/preferences_provider.dart';
import 'package:seek_chat/shared/prefs/skills_store.dart';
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

  GoRouter testRouter({String initialLocation = SettingsRoutes.root}) =>
      GoRouter(
        initialLocation: initialLocation,
        routes: [
          GoRoute(path: '/', builder: (_, _) => const SizedBox.shrink()),
          GoRoute(
            path: SettingsRoutes.root,
            builder: (_, _) => const SettingsPage(),
            routes: [
              GoRoute(
                path: 'personalization',
                builder: (_, _) => const PersonalizationSettingsPage(),
                routes: [
                  GoRoute(
                    path: 'skills',
                    builder: (_, _) => const SkillsSettingsPage(),
                    routes: [
                      GoRoute(
                        path: 'new',
                        builder: (_, _) => const SkillEditSettingsPage(),
                      ),
                      GoRoute(
                        path: 'edit/:id',
                        builder: (_, state) => SkillEditSettingsPage(
                          skillId: state.pathParameters['id'],
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ],
      );

  Future<void> pumpSettings(
    WidgetTester tester, {
    String initialLocation = SettingsRoutes.root,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
        child: ShadTheme(
          data: buildShadTheme(brightness: Brightness.light, chinese: true),
          child: MaterialApp.router(
            routerConfig: testRouter(initialLocation: initialLocation),
            locale: const Locale('zh'),
            localizationsDelegates: appLocalizationDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> seedSkills(List<Skill> skills) =>
      SkillsStore(prefs).save(skills);

  Skill seeded({
    String id = 's1',
    String name = 'translate',
    String description = '翻译文本',
    String instruction = '翻译成英文',
  }) => Skill(
    id: id,
    name: name,
    description: description,
    instruction: instruction,
    createdAt: 1,
    updatedAt: 1,
  );

  testWidgets(
    'settings root opens Personalization then Skills with empty state',
    (tester) async {
      await pumpSettings(tester);

      await tester.tap(find.byKey(const Key('settings-personalization')));
      await tester.pumpAndSettle();
      expect(find.text('个性化'), findsWidgets);
      expect(find.byKey(const Key('settings-skills')), findsOneWidget);

      await tester.tap(find.byKey(const Key('settings-skills')));
      await tester.pumpAndSettle();
      expect(find.text('技能'), findsWidgets);
      expect(find.text('还没有技能'), findsOneWidget);
      expect(find.byKey(const Key('skill-create-empty')), findsOneWidget);
    },
  );

  testWidgets('creates a skill, lists it and persists it', (tester) async {
    await pumpSettings(tester, initialLocation: SettingsRoutes.skills);

    await tester.tap(find.byKey(const Key('skill-create-empty')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('skill-name-input')),
      'translate',
    );
    await tester.enterText(
      find.byKey(const Key('skill-description-input')),
      '翻译文本',
    );
    await tester.enterText(
      find.byKey(const Key('skill-instruction-input')),
      '把内容翻译成英文。\n保持原文格式。',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('skill-save')));
    await tester.pumpAndSettle();

    expect(find.text('translate'), findsOneWidget);
    expect(find.text('翻译文本'), findsOneWidget);
    final saved = SkillsStore(prefs).load();
    expect(saved.single.name, 'translate');
    expect(saved.single.instruction, contains('\n'));
  });

  testWidgets('validates name format, uniqueness and limits before saving', (
    tester,
  ) async {
    await seedSkills([seeded()]);
    await pumpSettings(tester, initialLocation: SettingsRoutes.skillNew);
    expect(find.text('请输入技能名称'), findsOneWidget);
    expect(find.text('请输入描述'), findsOneWidget);
    expect(find.text('请输入指令'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('skill-name-input')),
      'Bad Name',
    );
    await tester.pump();
    expect(find.textContaining('只能使用小写字母'), findsOneWidget);
    await tester.tap(find.byKey(const Key('skill-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('skill-save')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('skill-name-input')),
      'translate',
    );
    await tester.pump();
    expect(find.text('已有同名技能'), findsOneWidget);

    await tester.enterText(find.byKey(const Key('skill-name-input')), 'a' * 33);
    await tester.pump();
    expect(find.textContaining('名称最多'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('skill-name-input')),
      'settings',
    );
    await tester.pump();
    expect(find.text('该名称为保留名称'), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('skill-name-input')),
      'summary',
    );
    await tester.enterText(
      find.byKey(const Key('skill-description-input')),
      '总结文本',
    );
    await tester.enterText(
      find.byKey(const Key('skill-instruction-input')),
      '',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('skill-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('skill-save')), findsOneWidget);

    await tester.enterText(
      find.byKey(const Key('skill-instruction-input')),
      '用三句话总结。',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('skill-save')));
    await tester.pumpAndSettle();
    expect(find.text('summary'), findsOneWidget);
    expect(SkillsStore(prefs).load().map((s) => s.name), [
      'translate',
      'summary',
    ]);
  });

  testWidgets('edits a skill and deletes it only after confirmation', (
    tester,
  ) async {
    await seedSkills([seeded()]);
    await pumpSettings(tester, initialLocation: SettingsRoutes.skills);

    await tester.tap(find.byKey(const Key('skill-row-translate')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ShadInput>(find.byKey(const Key('skill-name-input')))
          .controller!
          .text,
      'translate',
    );
    await tester.enterText(
      find.byKey(const Key('skill-description-input')),
      '新的描述',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('skill-save')));
    await tester.pumpAndSettle();
    expect(find.text('新的描述'), findsOneWidget);
    expect(SkillsStore(prefs).load().single.description, '新的描述');

    await tester.tap(find.byKey(const Key('skill-row-translate')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('skill-delete')));
    await tester.pumpAndSettle();
    expect(find.text('删除技能？'), findsOneWidget);
    await tester.tap(find.widgetWithText(ShadButton, '取消'));
    await tester.pumpAndSettle();
    expect(SkillsStore(prefs).load(), hasLength(1));

    await tester.tap(find.byKey(const Key('skill-delete')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ShadButton, '删除'));
    await tester.pumpAndSettle();
    expect(find.text('还没有技能'), findsOneWidget);
    expect(SkillsStore(prefs).load(), isEmpty);
  });
}

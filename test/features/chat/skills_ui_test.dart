import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:seek_chat/app/app.dart';
import 'package:seek_chat/shared/api/client.dart';
import 'package:seek_chat/shared/data/attachment_store.dart';
import 'package:seek_chat/shared/data/chat_repository.dart';
import 'package:seek_chat/shared/data/database.dart';
import 'package:seek_chat/shared/models/skill.dart';
import 'package:seek_chat/shared/prefs/preferences_provider.dart';
import 'package:seek_chat/shared/prefs/skills_store.dart';
import 'package:seek_chat/shared/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../support/fake_api_key_store.dart';
import '../../support/sse_fixtures.dart';

const origin = 'https://api.test';

String simpleReply(String text) =>
    messageStart +
    textStart(0) +
    textDelta(0, text) +
    textStop(0) +
    frame('message_delta', {
      'type': 'message_delta',
      'delta': {'stop_reason': 'end_turn'},
    }) +
    messageStop;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late AppDatabase db;
  late ChatRepository repository;
  late SharedPreferences prefs;
  late List<Map<String, dynamic>> requests;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repository = ChatRepository(db);
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    binding.platformDispatcher.localesTestValue = const [Locale('zh')];
    requests = [];
  });

  tearDown(() async {
    await db.close();
    binding.platformDispatcher.clearLocalesTestValue();
  });

  Skill skill(String name, String description, [String instruction = '指令']) =>
      Skill(
        id: 'id-$name',
        name: name,
        description: description,
        instruction: instruction,
        createdAt: 1,
        updatedAt: 1,
      );

  Future<void> seed(List<Skill> skills) => SkillsStore(prefs).save(skills);

  Widget appWith() => ProviderScope(
    overrides: [
      appDatabaseProvider.overrideWithValue(db),
      chatRepositoryProvider.overrideWithValue(repository),
      apiClientProvider.overrideWithValue(
        DeepSeekApiClient(
          origin: Uri.parse(origin),
          httpClient: MockClient.streaming((request, body) async {
            requests.add(
              jsonDecode((request as http.Request).body)
                  as Map<String, dynamic>,
            );
            return sseResponse(
              Stream.value(utf8.encode(simpleReply('Answer'))),
            );
          }),
        ),
      ),
      apiKeyStoreProvider.overrideWithValue(FakeApiKeyStore('sk-good')),
      attachmentStoreProvider.overrideWithValue(AttachmentStore()),
      sharedPreferencesProvider.overrideWithValue(prefs),
    ],
    child: const SeekChatApp(),
  );

  Future<void> pumpApp(WidgetTester tester) async {
    await tester.pumpWidget(appWith());
    await tester.pumpAndSettle();
  }

  Future<void> unmountApp(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 1));
  }

  TextEditingController composerController(WidgetTester tester) => tester
      .widget<ShadInput>(find.byKey(const Key('composer-input')))
      .controller!;

  testWidgets('typing slash opens menu, filters, and inserts token at caret', (
    tester,
  ) async {
    await seed([
      skill('translate', '翻译文本'),
      skill('summary', '总结文本'),
      skill('alpha', '阿尔法'),
    ]);
    await pumpApp(tester);
    addTearDown(() => unmountApp(tester));

    await tester.enterText(find.byKey(const Key('composer-input')), '/');
    await tester.pump();
    expect(find.byKey(const Key('skill-menu')), findsOneWidget);
    expect(find.byKey(const Key('skill-menu-item-alpha')), findsOneWidget);
    expect(find.byKey(const Key('skill-menu-item-summary')), findsOneWidget);
    expect(find.byKey(const Key('skill-menu-item-translate')), findsOneWidget);

    await tester.enterText(find.byKey(const Key('composer-input')), '/tr');
    await tester.pump();
    expect(find.byKey(const Key('skill-menu-item-translate')), findsOneWidget);
    expect(find.byKey(const Key('skill-menu-item-summary')), findsNothing);

    await tester.tap(find.byKey(const Key('skill-menu-item-translate')));
    await tester.pumpAndSettle();
    expect(composerController(tester).text, '/translate ');
    expect(find.byKey(const Key('skill-menu')), findsNothing);
    expect(requests, isEmpty);
    final input = tester.widget<ShadInput>(
      find.byKey(const Key('composer-input')),
    );
    expect(input.focusNode!.hasFocus, isTrue);

    // ZH 插入到光标处，不覆盖 token 后面的文本。
    // EN Insert at the caret without overwriting trailing text.
    composerController(tester).value = const TextEditingValue(
      text: 'ab /tr cd',
      selection: TextSelection.collapsed(offset: 6),
    );
    await tester.pump();
    expect(find.byKey(const Key('skill-menu-item-translate')), findsOneWidget);
    await tester.tap(find.byKey(const Key('skill-menu-item-translate')));
    await tester.pumpAndSettle();
    expect(composerController(tester).text, 'ab /translate  cd');
    expect(
      composerController(tester).selection.baseOffset,
      'ab /translate '.length,
    );
  });

  testWidgets('menu shows empty states and settings round-trip keeps draft', (
    tester,
  ) async {
    await pumpApp(tester);
    addTearDown(() => unmountApp(tester));

    await tester.enterText(find.byKey(const Key('composer-input')), '/x');
    await tester.pump();
    expect(find.text('还没有技能'), findsOneWidget);
    expect(find.byKey(const Key('skill-menu-create')), findsOneWidget);

    await tester.tap(find.byKey(const Key('skill-menu-settings')));
    await tester.pumpAndSettle();
    expect(find.text('技能'), findsWidgets);
    expect(find.byKey(const Key('skill-create-empty')), findsOneWidget);

    await tester.tap(find.byKey(const Key('settings-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('composer-input')), findsOneWidget);
    expect(composerController(tester).text, '/x');
    final input = tester.widget<ShadInput>(
      find.byKey(const Key('composer-input')),
    );
    expect(input.focusNode!.hasFocus, isTrue);
    expect(find.byKey(const Key('skill-menu')), findsOneWidget);
  });

  testWidgets(
    'menu closes on no match, outside tap, back, and supports keyboard',
    (tester) async {
      await seed([skill('translate', '翻译文本'), skill('summary', '总结文本')]);
      await pumpApp(tester);
      addTearDown(() => unmountApp(tester));

      await tester.enterText(find.byKey(const Key('composer-input')), '/zzz');
      await tester.pump();
      expect(find.text('没有匹配的技能'), findsOneWidget);

      // 点外部关闭菜单并失焦。
      await tester.tapAt(const Offset(400, 300));
      await tester.pump();
      expect(find.byKey(const Key('skill-menu')), findsNothing);

      // 返回键只关菜单，不离开聊天页。
      composerController(tester).value = const TextEditingValue(
        text: '/',
        selection: TextSelection.collapsed(offset: 1),
      );
      await tester.tap(find.byKey(const Key('composer-input')));
      await tester.pump();
      expect(find.byKey(const Key('skill-menu')), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('skill-menu')), findsNothing);
      expect(find.byKey(const Key('composer-input')), findsOneWidget);

      // Esc 关闭后，继续输入同一查询不重开；清空后重新输入才会再次弹出。
      composerController(tester).clear();
      await tester.pump();
      await tester.enterText(find.byKey(const Key('composer-input')), '/');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(find.byKey(const Key('skill-menu')), findsNothing);
      await tester.enterText(find.byKey(const Key('composer-input')), '/tr');
      await tester.pump();
      expect(find.byKey(const Key('skill-menu')), findsNothing);

      // 硬件键盘：清空后重新输入触发菜单，下键选第二项，回车插入。
      composerController(tester).clear();
      await tester.pump();
      await tester.enterText(find.byKey(const Key('composer-input')), '/');
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(composerController(tester).text, '/translate ');
    },
  );

  testWidgets(
    'send closes menu and bubble keeps raw token while request expands it',
    (tester) async {
      await seed([skill('translate', '翻译文本', '翻译成英文。')]);
      await pumpApp(tester);
      addTearDown(() => unmountApp(tester));

      await tester.enterText(
        find.byKey(const Key('composer-input')),
        '/translate hello',
      );
      // 让光标回到 /translate 末尾以打开菜单。
      composerController(tester).value = const TextEditingValue(
        text: '/translate hello',
        selection: TextSelection.collapsed(offset: 10),
      );
      await tester.pump();
      expect(
        find.byKey(const Key('skill-menu-item-translate')),
        findsOneWidget,
      );

      await tester.tap(find.byKey(const Key('send-button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('skill-menu')), findsNothing);
      expect(composerController(tester).text, isEmpty);
      expect(requests, hasLength(1));
      final messages = requests.single['messages'] as List;
      final userContent =
          messages
                  .where((item) => (item as Map)['role'] == 'user')
                  .last['content']
              as String;
      expect(userContent, contains('翻译成英文。'));
      expect(userContent, endsWith('/translate hello'));
      expect(
        find.textContaining('/translate hello', findRichText: true),
        findsOneWidget,
      );
    },
  );

  testWidgets('hardware backspace deletes a whole known token in composer', (
    tester,
  ) async {
    await seed([skill('translate', '翻译文本')]);
    await pumpApp(tester);
    addTearDown(() => unmountApp(tester));

    await tester.enterText(
      find.byKey(const Key('composer-input')),
      '/translate',
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(composerController(tester).text, isEmpty);
    expect(find.byKey(const Key('skill-menu')), findsNothing);
  });
}

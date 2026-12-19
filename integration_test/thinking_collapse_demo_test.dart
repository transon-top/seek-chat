// 演示：慢速长思考下「思考内容自动折叠」的端到端效果（截图 / 录屏用）。
//
// 运行：
//   flutter test integration_test/thinking_collapse_demo_test.dart -d <device>
//
// 用 MockStreamClient 推慢速长思考：限高视口滚动 → 思考收尾自动折叠 →
// 手动点标题仍可展开。

import 'package:drift/native.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:seek_chat/app/app.dart';
import 'package:seek_chat/dev/mock_stream_client.dart';
import 'package:seek_chat/shared/api/client.dart';
import 'package:seek_chat/shared/data/attachment_store.dart';
import 'package:seek_chat/shared/data/chat_repository.dart';
import 'package:seek_chat/shared/data/database.dart';
import 'package:seek_chat/shared/prefs/preferences_provider.dart';
import 'package:seek_chat/shared/providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/fake_api_key_store.dart';
import '../test/support/pump.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late AppDatabase db;
  late ChatRepository repository;
  late SharedPreferences prefs;

  setUp(() async {
    db = AppDatabase(NativeDatabase.memory());
    repository = ChatRepository(db);
    SharedPreferences.setMockInitialValues({
      'user.locale': 'zh',
      'ui.thinkingAutoCollapse': true,
      'chat.thinking': true,
    });
    prefs = await SharedPreferences.getInstance();
  });

  tearDown(() async {
    await db.close();
  });

  testWidgets('慢速长思考：限高滚动后自动折叠', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          appDatabaseProvider.overrideWithValue(db),
          chatRepositoryProvider.overrideWithValue(repository),
          attachmentStoreProvider.overrideWithValue(AttachmentStore()),
          sharedPreferencesProvider.overrideWithValue(prefs),
          apiKeyStoreProvider.overrideWithValue(FakeApiKeyStore('sk-demo')),
          apiClientProvider.overrideWithValue(
            DeepSeekApiClient(
              httpClient: MockStreamClient(
                ttfb: const Duration(milliseconds: 300),
                chunkDelay: const Duration(milliseconds: 120),
                thinkingSteps: 6,
              ),
            ),
          ),
        ],
        child: const SeekChatApp(),
      ),
    );
    await pumpUntil(
      tester,
      () => find.byKey(const Key('composer-input')).evaluate().isNotEmpty,
    );

    await tester.enterText(
      find.byKey(const Key('composer-input')),
      '演示：慢速长思考自动折叠',
    );
    await tester.pump();
    await tester.tap(find.byKey(const Key('send-button')));
    await tester.pump();

    // 真实等待让 SSE 定时器推进，再泵帧渲染。
    Future<void> pumpWhile(bool Function() keepGoing, Duration timeout) async {
      final deadline = DateTime.now().add(timeout);
      while (DateTime.now().isBefore(deadline) && keepGoing()) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
    }

    // 思考流式：限高视口与其中的思考正文都出现（视口可能先于首个 delta）。
    await pumpWhile(
      () =>
          find
              .byKey(const Key('thinking-stream-viewport'))
              .evaluate()
              .isEmpty ||
          find.byKey(const Key('thinking-body')).evaluate().isEmpty,
      const Duration(seconds: 20),
    );
    expect(find.byKey(const Key('thinking-stream-viewport')), findsOneWidget);
    expect(find.byKey(const Key('thinking-body')), findsOneWidget);

    // 思考收尾 → 自动折叠。
    await pumpWhile(
      () => find
          .byKey(const Key('thinking-stream-viewport'))
          .evaluate()
          .isNotEmpty,
      const Duration(seconds: 90),
    );
    expect(find.byKey(const Key('thinking-stream-viewport')), findsNothing);
    expect(find.byKey(const Key('thinking-header')), findsOneWidget);
    expect(find.byKey(const Key('thinking-body')), findsNothing);

    // 手动点标题仍可展开。
    await tester.tap(find.byKey(const Key('thinking-header')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const Key('thinking-body')), findsOneWidget);
  });
}

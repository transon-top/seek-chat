import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:seek_chat/app/localization.dart';
import 'package:seek_chat/shared/theme.dart';
import 'package:seek_chat/features/chat/messages_view.dart';
import 'package:seek_chat/features/chat/skill_input.dart';
import 'package:seek_chat/features/chat/speech/speech_controller.dart';
import 'package:seek_chat/l10n/generated/app_localizations.dart';
import 'package:seek_chat/shared/models/types.dart';

Iterable<TextSpan> _allSpans(TextSpan span) sync* {
  yield span;
  for (final child in span.children ?? const <InlineSpan>[]) {
    if (child is TextSpan) yield* _allSpans(child);
  }
}

void main() {
  Future<void> pumpMessages(
    WidgetTester tester,
    List<Message> messages, {
    Set<String> skillNames = const {},
  }) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      ShadApp(
        theme: buildShadTheme(brightness: Brightness.light, chinese: true),
        locale: const Locale('zh'),
        localizationsDelegates: appLocalizationDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ChatMessageList(
            messages: messages,
            versions: const {},
            busy: false,
            speech: (
              phase: SpeechPhase.idle,
              voiceBusy: false,
              readingMessageId: null,
            ),
            skillNames: skillNames,
            onReadAloud: (_, _) {},
            onEdit: (message, text) async => true,
            onSelectVersion: (_) {},
            onRegenerate: (_) {},
            onContinue: (_) {},
            onRetryUpload: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  UserMessage user(String text) =>
      UserMessage(id: 'u1', createdAt: DateTime(2026), text: text);

  testWidgets('bubble highlights known tokens while keeping plain text', (
    tester,
  ) async {
    await pumpMessages(
      tester,
      [user('请用 /translate 翻译 /unknown')],
      skillNames: const {'translate'},
    );

    final richTexts = tester.widgetList<RichText>(
      find.descendant(
        of: find.byKey(const Key('user-bubble-u1')),
        matching: find.byType(RichText),
      ),
    );
    final bubble = richTexts.firstWhere(
      (widget) => widget.text.toPlainText() == '请用 /translate 翻译 /unknown',
    );
    final primary = ShadTheme.of(
      tester.element(find.byKey(const Key('user-bubble-u1'))),
    ).colorScheme.primary;
    final spans = _allSpans(bubble.text as TextSpan).toList();
    final highlighted = spans
        .where((span) => span.style?.color == primary)
        .map((span) => span.text)
        .toList();
    expect(highlighted, ['/translate']);
  });

  testWidgets('unknown tokens render as plain text and copy keeps original', (
    tester,
  ) async {
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          calls.add(call);
          return null;
        });
    addTearDown(
      () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null),
    );

    await pumpMessages(
      tester,
      [user('/unknown hello')],
      skillNames: const {'translate'},
    );

    final richTexts = tester.widgetList<RichText>(
      find.descendant(
        of: find.byKey(const Key('user-bubble-u1')),
        matching: find.byType(RichText),
      ),
    );
    final bubble = richTexts.firstWhere(
      (widget) => widget.text.toPlainText() == '/unknown hello',
    );
    final primary = ShadTheme.of(
      tester.element(find.byKey(const Key('user-bubble-u1'))),
    ).colorScheme.primary;
    expect(
      _allSpans(
        bubble.text as TextSpan,
      ).where((span) => span.style?.color == primary),
      isEmpty,
    );

    await tester.tap(find.byTooltip('复制'));
    await tester.pump();
    final setData = calls.firstWhere(
      (call) => call.method == 'Clipboard.setData',
    );
    expect((setData.arguments as Map)['text'], '/unknown hello');
  });

  testWidgets('edit box highlights known tokens and deletes them atomically', (
    tester,
  ) async {
    await pumpMessages(
      tester,
      [user('/translate hello')],
      skillNames: const {'translate'},
    );

    await tester.tap(find.byKey(const ValueKey('edit-message-u1')));
    await tester.pumpAndSettle();

    final editInput = tester.widget<ShadInput>(
      find.byKey(const Key('edit-input')),
    );
    final controller = editInput.controller!;
    expect(controller, isA<SkillTokenController>());
    final span = controller.buildTextSpan(
      context: tester.element(find.byKey(const Key('edit-input'))),
      style: const TextStyle(fontSize: 16),
      withComposing: false,
    );
    expect(span.toPlainText(), '/translate hello');
    expect(
      _allSpans(span)
          .where((child) => child.style?.color != null)
          .map((child) => child.text),
      ['/translate'],
    );

    await tester.enterText(
      find.byKey(const Key('edit-input')),
      'hi /translate',
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pump();
    expect(controller.text, 'hi ');
  });
}

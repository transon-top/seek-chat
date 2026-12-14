import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:seek_chat/app/localization.dart';
import 'package:seek_chat/app/theme.dart';
import 'package:seek_chat/features/chat/skill_input.dart';
import 'package:seek_chat/l10n/generated/app_localizations.dart';
import 'package:seek_chat/shared/models/skill.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

Skill skill(String name, {String description = ''}) => Skill(
  id: 'id-$name',
  name: name,
  description: description,
  instruction: 'instruction $name',
  createdAt: 1,
  updatedAt: 1,
);

TextEditingValue value(String text, int caret, {TextRange? composing}) =>
    TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: caret),
      composing: composing ?? TextRange.empty,
    );

String apply(
  SkillTokenDeleteFormatter formatter,
  String oldText,
  int oldCaret,
  String newText,
  int newCaret, {
  TextSelection? oldSelection,
  TextSelection? newSelection,
  TextRange? oldComposing,
  TextRange? newComposing,
}) {
  final result = formatter.formatEditUpdate(
    TextEditingValue(
      text: oldText,
      selection: oldSelection ?? TextSelection.collapsed(offset: oldCaret),
      composing: oldComposing ?? TextRange.empty,
    ),
    TextEditingValue(
      text: newText,
      selection: newSelection ?? TextSelection.collapsed(offset: newCaret),
      composing: newComposing ?? TextRange.empty,
    ),
  );
  return '${result.text}@${result.selection.baseOffset}';
}

void main() {
  group('skillQueryAt', () {
    test('triggers after a slash at a token boundary', () {
      expect(skillQueryAt(value('/', 1))?.prefix, '');
      expect(skillQueryAt(value('please /tr', 10))?.prefix, 'tr');
      expect(skillQueryAt(value('请用/tr', 5))?.prefix, 'tr');
      final query = skillQueryAt(value('a\n/x', 4))!;
      expect(query.prefix, 'x');
      expect(query.slashOffset, 2);
      expect(query.endOffset, 4);
    });

    test('does not trigger inside words, urls, selections or composing', () {
      expect(skillQueryAt(value('http://x', 8)), isNull);
      expect(skillQueryAt(value('src/foo', 7)), isNull);
      expect(skillQueryAt(value('a/b', 3)), isNull);
      expect(skillQueryAt(value('/abc x', 5)), isNull);
      expect(skillQueryAt(value('/abc', 2)), isNull);
      expect(
        skillQueryAt(
          const TextEditingValue(
            text: '/ab',
            selection: TextSelection(baseOffset: 0, extentOffset: 3),
          ),
        ),
        isNull,
      );
      expect(
        skillQueryAt(
          value('/ab', 3, composing: const TextRange(start: 1, end: 3)),
        ),
        isNull,
      );
    });
  });

  group('filterSkillsForQuery', () {
    final skills = [
      skill('translate', description: 'translate text'),
      skill('summary', description: 'summarize long text'),
      skill('trans', description: 'shortcut'),
      skill('other', description: 'translate in description'),
    ];

    test('orders name prefix before name contains before description', () {
      expect(filterSkillsForQuery(skills, 'trans').map((s) => s.name), [
        'trans',
        'translate',
        'other',
      ]);
      expect(filterSkillsForQuery(skills, 'translate').map((s) => s.name), [
        'translate',
        'other',
      ]);
      expect(filterSkillsForQuery(skills, 'zzz'), isEmpty);
    });

    test('sorts alphabetically when query is empty', () {
      expect(filterSkillsForQuery(skills, '').map((s) => s.name), [
        'other',
        'summary',
        'trans',
        'translate',
      ]);
    });
  });

  group('SkillTokenDeleteFormatter', () {
    late SkillTokenDeleteFormatter formatter;

    setUp(() {
      formatter = SkillTokenDeleteFormatter(
        knownNames: () => const {'alpha', 'beta'},
      );
    });

    test('deletes a whole known token on backspace at its end', () {
      expect(
        apply(formatter, 'hello /alpha', 12, 'hello /alph', 11),
        'hello @6',
      );
      expect(apply(formatter, '/alpha', 6, '/alph', 5), '@0');
      expect(apply(formatter, '/alpha ', 7, '/alpha', 6), '/alpha@6');
    });

    test('leaves partial deletions inside a token alone', () {
      expect(apply(formatter, '/alpha', 4, '/alp', 3), '/alp@3');
    });

    test('leaves unknown tokens, forward delete, selections, paste and composing alone', () {
      expect(apply(formatter, '/unknown', 8, '/unknow', 7), '/unknow@7');
      // forward delete: caret stays on old caret
      expect(apply(formatter, '/alpha', 1, 'alpha', 1), 'alpha@1');
      // selection delete
      expect(
        apply(
          formatter,
          'x /alpha y',
          0,
          'x  y',
          2,
          oldSelection: const TextSelection(baseOffset: 1, extentOffset: 8),
        ),
        'x  y@2',
      );
      // paste (text grows)
      expect(apply(formatter, '/alpha', 6, '/alpha!', 7), '/alpha!@7');
      // word delete (multiple graphemes)
      expect(apply(formatter, 'hi /alpha', 9, 'hi ', 3), 'hi @3');
      // IME composing
      expect(
        apply(
          formatter,
          '/alpha',
          6,
          '/alph',
          5,
          oldComposing: const TextRange(start: 5, end: 6),
          newComposing: const TextRange(start: 4, end: 5),
        ),
        '/alph@5',
      );
      // deleting a char right after the token does not eat the token
      expect(apply(formatter, '/alpha x', 8, '/alpha ', 7), '/alpha @7');
    });

    test('deleting a token ending at caret only when it is the exact one', () {
      expect(
        apply(formatter, 'x /alpha /beta', 14, 'x /alpha /bet', 13),
        'x /alpha @9',
      );
    });
  });

  group('SkillTokenController', () {
    testWidgets('highlights known tokens while preserving plain text', (
      tester,
    ) async {
      late BuildContext context;
      await tester.pumpWidget(
        ShadApp(
          theme: buildShadTheme(brightness: Brightness.light, chinese: true),
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final controller = SkillTokenController(
        knownNames: const {'alpha'},
        text: 'use /alpha and /unknown',
      );
      addTearDown(controller.dispose);

      final span = controller.buildTextSpan(
        context: context,
        style: const TextStyle(fontSize: 16),
        withComposing: false,
      );
      expect(span.toPlainText(), controller.text);
      final styled = span.children!
          .whereType<TextSpan>()
          .where((child) => child.style?.backgroundColor != null)
          .map((child) => child.text)
          .toList();
      expect(styled, ['/alpha']);
    });

    testWidgets('falls back to default span while composing', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        ShadApp(
          theme: buildShadTheme(brightness: Brightness.light, chinese: true),
          locale: const Locale('zh'),
          localizationsDelegates: appLocalizationDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (ctx) {
              context = ctx;
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final controller = SkillTokenController(knownNames: const {'alpha'});
      addTearDown(controller.dispose);
      controller.value = const TextEditingValue(
        text: '/al',
        selection: TextSelection.collapsed(offset: 3),
        composing: TextRange(start: 1, end: 3),
      );

      final span = controller.buildTextSpan(
        context: context,
        style: const TextStyle(fontSize: 16),
        withComposing: true,
      );
      expect(span.toPlainText(), '/al');
      final underlined = span.children?.whereType<TextSpan>().where(
        (child) => child.style?.decoration == TextDecoration.underline,
      );
      expect(underlined, isNotEmpty);
    });
  });
}

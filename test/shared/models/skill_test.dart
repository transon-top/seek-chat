import 'package:flutter_test/flutter_test.dart';
import 'package:seek_chat/shared/models/skill.dart';

Skill skill({
  String id = 's1',
  String name = 'translate',
  String description = '翻译文本',
  String instruction = '把内容翻译成目标语言。',
}) => Skill(
  id: id,
  name: name,
  description: description,
  instruction: instruction,
  createdAt: 1,
  updatedAt: 1,
);

void main() {
  group('skill name validation', () {
    test('accepts lowercase letters, digits and inner hyphens', () {
      expect(skillNameIssue('translate', existing: const []), isNull);
      expect(skillNameIssue('a', existing: const []), isNull);
      expect(skillNameIssue('summarize-2', existing: const []), isNull);
      expect(skillNameIssue('a' * 32, existing: const []), isNull);
    });

    test('rejects empty, long, malformed, reserved and duplicate names', () {
      expect(skillNameIssue('  ', existing: const []), SkillNameIssue.empty);
      expect(
        skillNameIssue('a' * 33, existing: const []),
        SkillNameIssue.tooLong,
      );
      expect(
        skillNameIssue('Translate', existing: const []),
        SkillNameIssue.invalid,
      );
      expect(
        skillNameIssue('-abc', existing: const []),
        SkillNameIssue.invalid,
      );
      expect(
        skillNameIssue('abc-', existing: const []),
        SkillNameIssue.invalid,
      );
      expect(skillNameIssue('a_b', existing: const []), SkillNameIssue.invalid);
      expect(skillNameIssue('中文', existing: const []), SkillNameIssue.invalid);
      expect(
        skillNameIssue('settings', existing: const []),
        SkillNameIssue.reserved,
      );
      expect(
        skillNameIssue('translate', existing: [skill()]),
        SkillNameIssue.duplicate,
      );
    });

    test('editing the same skill does not conflict with itself', () {
      expect(
        skillNameIssue('translate', existing: [skill()], editingId: 's1'),
        isNull,
      );
      expect(
        skillNameIssue(
          'translate',
          existing: [
            skill(),
            skill(id: 's2'),
          ],
          editingId: 's1',
        ),
        SkillNameIssue.duplicate,
      );
    });

    test('description and instruction limits', () {
      expect(skillDescriptionMaxLength, 200);
      expect(skillInstructionMaxLength, 8000);
      expect(skillDescriptionValid(''), isFalse);
      expect(skillDescriptionValid('desc'), isTrue);
      expect(skillDescriptionValid('a' * 201), isFalse);
      expect(skillInstructionValid(' \n '), isFalse);
      expect(skillInstructionValid('do it'), isTrue);
      expect(skillInstructionValid('a' * 8001), isFalse);
    });
  });

  group('parseSkillTokens', () {
    test('finds mixed-in tokens in order with offsets', () {
      final text = '请用 /translate 翻译，再用 /summarize-2 总结';
      final tokens = parseSkillTokens(text);
      expect(tokens.map((t) => t.name), ['translate', 'summarize-2']);
      expect(tokens.first.raw, '/translate');
      expect(
        text.substring(tokens.first.start, tokens.first.end),
        '/translate',
      );
      expect(
        text.substring(tokens.last.start, tokens.last.end),
        '/summarize-2',
      );
    });

    test('recognizes tokens at line start and next to punctuation', () {
      expect(parseSkillTokens('/a').single.name, 'a');
      expect(parseSkillTokens('行首\n/b。').single.name, 'b');
      expect(parseSkillTokens('( /c )').single.name, 'c');
    });

    test('ignores urls, paths, malformed and non-lowercase names', () {
      expect(parseSkillTokens('http://x /usr/bin'), isEmpty);
      expect(parseSkillTokens('src/foo'), isEmpty);
      expect(parseSkillTokens('/Translate'), isEmpty);
      expect(parseSkillTokens('/foo_'), isEmpty);
      expect(parseSkillTokens('/foo-'), isEmpty);
      expect(parseSkillTokens('/a/b'), isEmpty);
      expect(parseSkillTokens('/${'a' * 33}'), isEmpty);
    });

    test('filters to known names when requested', () {
      final text = '/known and /unknown';
      expect(
        parseSkillTokens(
          text,
          knownNames: const {'known'},
        ).map((t) => t.name).toList(),
        ['known'],
      );
      expect(parseSkillTokens(text, knownNames: const {}), isEmpty);
    });
  });
}

import 'package:flutter_test/flutter_test.dart';
import 'package:seek_chat/shared/models/skill.dart';
import 'package:seek_chat/shared/models/skill_snapshot.dart';

Skill skill(String name, String instruction) => Skill(
  id: 'id-$name',
  name: name,
  description: 'desc $name',
  instruction: instruction,
  createdAt: 1,
  updatedAt: 1,
);

void main() {
  group('resolveSkillSnapshot', () {
    test('collects known tokens in first-appearance order without repeats', () {
      final snapshot = resolveSkillSnapshot(
        text: '用 /b 和 /a 再 /b',
        skills: [skill('a', 'A 指令'), skill('b', 'B 指令'), skill('c', 'C 指令')],
      )!;
      expect(snapshot.skills.map((s) => s.name), ['b', 'a']);
      expect(snapshot.skills.map((s) => s.instruction), ['B 指令', 'A 指令']);
    });

    test('returns null when no token matches a known skill', () {
      expect(
        resolveSkillSnapshot(text: 'hello', skills: [skill('a', 'A')]),
        isNull,
      );
      expect(
        resolveSkillSnapshot(text: '/missing', skills: [skill('a', 'A')]),
        isNull,
      );
      expect(
        resolveSkillSnapshot(text: '/a', skills: [skill('a', '   ')]),
        isNull,
      );
    });

    test('mergeEdited reuses previous entries and resolves new tokens', () {
      final previous = resolveSkillSnapshot(
        text: '/a /b',
        skills: [skill('a', 'A 旧'), skill('b', 'B 旧')],
      )!.encode();
      final merged = mergeEditedSkillSnapshot(
        text: '/a /c',
        previousSource: previous,
        skills: [skill('a', 'A 新'), skill('b', 'B 新'), skill('c', 'C 新')],
      )!;
      expect(merged.skills.map((s) => s.name), ['a', 'c']);
      expect(merged.skills.first.instruction, 'A 旧');
      expect(merged.skills.last.instruction, 'C 新');
    });
  });

  group('SkillSnapshot encode/decode', () {
    test('round-trips versioned JSON', () {
      final snapshot = SkillSnapshot(
        skills: [SkillSnapshotEntry(name: 'a', instruction: 'A')],
      );
      final decoded = SkillSnapshot.decode(snapshot.encode())!;
      expect(decoded.skills.single.name, 'a');
      expect(decoded.skills.single.instruction, 'A');
    });

    test('treats missing, corrupt and unknown-version data as no snapshot', () {
      expect(SkillSnapshot.decode(null), isNull);
      expect(SkillSnapshot.decode(''), isNull);
      expect(SkillSnapshot.decode('{bad'), isNull);
      expect(SkillSnapshot.decode('{"v":2,"skills":[]}'), isNull);
      expect(SkillSnapshot.decode('{"v":1,"skills":"x"}'), isNull);
      expect(SkillSnapshot.decode('{"v":1,"skills":[]}'), isNull);
      expect(
        SkillSnapshot.decode(
          '{"v":1,"skills":[{"name":"a","instruction":"A"},{"name":"b"}]}',
        )!.skills.map((s) => s.name),
        ['a'],
      );
      expect(
        SkillSnapshot.decode(
          '{"v":1,"skills":[{"name":"a","instruction":"  "}]}',
        ),
        isNull,
      );
    });
  });

  group('expandSkillText', () {
    test('wraps matched instructions before the original text', () {
      final snapshot = resolveSkillSnapshot(
        text: '/a 和 /b 和 /unknown',
        skills: [skill('a', 'A 指令'), skill('b', 'B 指令')],
      );
      final expanded = expandSkillText('/a 和 /b 和 /unknown', snapshot);
      expect(
        expanded,
        contains(
          '<skill name="a">\nA 指令\n</skill>\n'
          '<skill name="b">\nB 指令\n</skill>',
        ),
      );
      expect(expanded, startsWith('<skills>\n'));
      expect(expanded, endsWith('\n</skills>\n\n/a 和 /b 和 /unknown'));
      expect('A 指令'.allMatches(expanded).length, 1);
    });

    test('leaves text untouched without snapshot or matching tokens', () {
      expect(expandSkillText('/a hello', null), '/a hello');
      final snapshot = resolveSkillSnapshot(
        text: '/a',
        skills: [skill('a', 'A')],
      );
      expect(expandSkillText('plain text', snapshot), 'plain text');
      expect(expandSkillText('/b', snapshot), '/b');
    });

    test('does not recursively expand tokens inside instructions', () {
      final snapshot = resolveSkillSnapshot(
        text: '/a',
        skills: [skill('a', '使用 /b'), skill('b', 'B')],
      );
      final expanded = expandSkillText('/a', snapshot);
      expect(expanded, contains('使用 /b'));
      expect(expanded, isNot(contains('<skill name="b"')));
    });
  });
}

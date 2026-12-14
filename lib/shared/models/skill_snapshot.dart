import 'dart:convert';

import 'json.dart';
import 'skill.dart';

/// ZH
/// 快照里的一条技能正文；只存展开所需字段，不存 description。
///
/// EN
/// One skill instruction in a snapshot; only fields needed for expansion, no description.
final class SkillSnapshotEntry {
  const SkillSnapshotEntry({required this.name, required this.instruction});

  final String name;
  final String instruction;

  Map<String, dynamic> toJson() => {'name': name, 'instruction': instruction};
}

/// ZH
/// Skill Snapshot：随 assistant 回复落库的技能正文快照。
///
/// EN
/// Skill Snapshot: skill instructions persisted with an assistant reply.
final class SkillSnapshot {
  const SkillSnapshot({this.skills = const []});

  static const int version = 1;

  final List<SkillSnapshotEntry> skills;

  String encode() => jsonEncode({
    'v': version,
    'skills': [for (final skill in skills) skill.toJson()],
  });

  /// ZH
  /// 解码快照；缺失、损坏、未知版本或无有效条目时视为无快照。
  ///
  /// EN
  /// Decode a snapshot; missing, corrupt, unknown version or no valid entries mean none.
  static SkillSnapshot? decode(String? source) {
    final json = asJsonMap(decodeJsonSource(source));
    if (json == null || json['v'] != version) return null;
    final raw = json['skills'];
    if (raw is! List) return null;
    final seen = <String>{};
    final entries = <SkillSnapshotEntry>[];
    for (final item in raw) {
      final map = asJsonMap(item);
      if (map == null) continue;
      final name = asString(map['name']);
      final instruction = asString(map['instruction']);
      if (name == null || instruction == null) continue;
      if (skillNameIssue(name, existing: const []) != null) continue;
      if (instruction.trim().isEmpty) continue;
      if (!seen.add(name)) continue;
      entries.add(SkillSnapshotEntry(name: name, instruction: instruction));
    }
    if (entries.isEmpty) return null;
    return SkillSnapshot(skills: entries);
  }
}

/// ZH
/// 从当前技能库解析文本中的 token，按首次出现顺序去重；没有可展开技能返回 null。
///
/// EN
/// Resolve tokens in text against the current library, deduplicated in first-appearance order;
/// returns null when nothing can be expanded.
SkillSnapshot? resolveSkillSnapshot({
  required String text,
  required Iterable<Skill> skills,
}) {
  final byName = {for (final skill in skills) skill.name: skill};
  final entries = <SkillSnapshotEntry>[];
  final seen = <String>{};
  for (final token in parseSkillTokens(text)) {
    if (!seen.add(token.name)) continue;
    final skill = byName[token.name];
    if (skill == null || skill.instruction.trim().isEmpty) continue;
    entries.add(
      SkillSnapshotEntry(name: skill.name, instruction: skill.instruction),
    );
  }
  if (entries.isEmpty) return null;
  return SkillSnapshot(skills: entries);
}

/// ZH
/// 编辑提问后的快照：保留旧快照里仍出现的 token 条目，新 token 从当前技能库解析。
///
/// EN
/// Snapshot after editing a question: reuse entries for tokens still present, resolve new
/// tokens from the current library.
SkillSnapshot? mergeEditedSkillSnapshot({
  required String text,
  required String? previousSource,
  required Iterable<Skill> skills,
}) {
  final previous = SkillSnapshot.decode(previousSource);
  final previousByName = {
    for (final entry in previous?.skills ?? const <SkillSnapshotEntry>[])
      entry.name: entry,
  };
  final library = {for (final skill in skills) skill.name: skill};
  final entries = <SkillSnapshotEntry>[];
  final seen = <String>{};
  for (final token in parseSkillTokens(text)) {
    if (!seen.add(token.name)) continue;
    final old = previousByName[token.name];
    if (old != null) {
      entries.add(old);
      continue;
    }
    final skill = library[token.name];
    if (skill == null || skill.instruction.trim().isEmpty) continue;
    entries.add(
      SkillSnapshotEntry(name: skill.name, instruction: skill.instruction),
    );
  }
  if (entries.isEmpty) return null;
  return SkillSnapshot(skills: entries);
}

/// ZH
/// 把快照里与文本 token 匹配的技能正文包在 `<skills>` 块中放到原文之前；
/// 无匹配时原样返回。
///
/// EN
/// Prefix text with a `<skills>` block of matched snapshot instructions; returns the
/// original text when nothing matches.
String expandSkillText(String text, SkillSnapshot? snapshot) {
  if (snapshot == null) return text;
  final byName = {for (final entry in snapshot.skills) entry.name: entry};
  final matched = <SkillSnapshotEntry>[];
  final seen = <String>{};
  for (final token in parseSkillTokens(text)) {
    if (!seen.add(token.name)) continue;
    final entry = byName[token.name];
    if (entry == null || entry.instruction.trim().isEmpty) continue;
    matched.add(entry);
  }
  if (matched.isEmpty) return text;
  final buffer = StringBuffer('<skills>\n');
  buffer.write(
    'These are the skill instructions the user selected for this message; '
    'if they conflict with an explicit request in the user message, follow the user message.\n',
  );
  for (final entry in matched) {
    buffer
      ..write('<skill name="')
      ..write(entry.name)
      ..write('">\n')
      ..write(entry.instruction)
      ..write('\n</skill>\n');
  }
  buffer
    ..write('</skills>\n\n')
    ..write(text);
  return buffer.toString();
}

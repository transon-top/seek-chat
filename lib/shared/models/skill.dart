/// ZH
/// Skill（技能）与 Skill Token（输入框与消息中的 `/name` 文本）的领域模型与纯函数。
///
/// EN
/// Domain model and pure helpers for Skill and Skill Token (`/name` text in composer and messages).
library;

const int skillNameMaxLength = 32;
const int skillDescriptionMaxLength = 200;
const int skillInstructionMaxLength = 8000;

/// ZH
/// 内置路由 / 命令名不可用作技能名。
///
/// EN
/// Built-in route / command names cannot be used as skill names.
const Set<String> reservedSkillNames = {
  'settings',
  'new',
  'clear',
  'help',
  'exit',
};

final RegExp _skillNamePattern = RegExp(
  r'^[a-z0-9](?:[a-z0-9-]{0,30}[a-z0-9])?$',
);

/// ZH
/// 输入中可能构成 token 的 `/name`；前后边界与 [parseSkillTokens] 一致。
///
/// EN
/// A potential `/name` token in text; boundaries match [parseSkillTokens].
final RegExp skillTokenPattern = RegExp(
  r'(?<![A-Za-z0-9_/])/([a-z0-9][a-z0-9-]*)(?![A-Za-z0-9_/-])',
);

/// ZH
/// `/` 前允许的字符：不是 `[A-Za-z0-9_/]`。
///
/// EN
/// Characters allowed before `/`: anything but `[A-Za-z0-9_/]`.
bool canPrecedeSkillSlash(int codeUnit) {
  final c = codeUnit;
  final digit = c >= 0x30 && c <= 0x39;
  final upper = c >= 0x41 && c <= 0x5A;
  final lower = c >= 0x61 && c <= 0x7A;
  return !(digit || upper || lower || c == 0x5F || c == 0x2F);
}

/// ZH
/// 查询 / 名称主体允许的字符：`[a-z0-9-]`。
///
/// EN
/// Characters allowed in a query / name body: `[a-z0-9-]`.
bool isSkillQueryChar(int codeUnit) =>
    (codeUnit >= 0x30 && codeUnit <= 0x39) ||
    (codeUnit >= 0x61 && codeUnit <= 0x7A) ||
    codeUnit == 0x2D;

/// ZH
/// token 紧邻字符：`[A-Za-z0-9_-]`（出现即说明名称未在此结束）。
///
/// EN
/// Characters adjacent to a token boundary: `[A-Za-z0-9_-]`.
bool isSkillBoundaryChar(int codeUnit) {
  final c = codeUnit;
  final digit = c >= 0x30 && c <= 0x39;
  final upper = c >= 0x41 && c <= 0x5A;
  final lower = c >= 0x61 && c <= 0x7A;
  return digit || upper || lower || c == 0x5F || c == 0x2D;
}

enum SkillNameIssue { empty, tooLong, invalid, reserved, duplicate }

final class Skill {
  const Skill({
    required this.id,
    required this.name,
    required this.description,
    required this.instruction,
    required this.createdAt,
    required this.updatedAt,
  });

  final String id;
  final String name;
  final String description;
  final String instruction;
  final int createdAt;
  final int updatedAt;

  Skill copyWith({
    String? name,
    String? description,
    String? instruction,
    int? updatedAt,
  }) => Skill(
    id: id,
    name: name ?? this.name,
    description: description ?? this.description,
    instruction: instruction ?? this.instruction,
    createdAt: createdAt,
    updatedAt: updatedAt ?? this.updatedAt,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'description': description,
    'instruction': instruction,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
  };

  /// ZH
  /// 解析单个技能；字段缺失或类型错误返回 null（损坏数据降级）。
  ///
  /// EN
  /// Parse one skill; missing or mistyped fields return null (corrupt-data fallback).
  static Skill? fromJson(Object? value) {
    if (value is! Map) return null;
    final id = value['id'];
    final name = value['name'];
    final description = value['description'];
    final instruction = value['instruction'];
    final createdAt = value['createdAt'];
    final updatedAt = value['updatedAt'];
    if (id is! String ||
        id.isEmpty ||
        name is! String ||
        description is! String ||
        instruction is! String ||
        createdAt is! int ||
        updatedAt is! int) {
      return null;
    }
    if (name != name.trim()) return null;
    if (skillNameIssue(name, existing: const []) != null) return null;
    if (!skillDescriptionValid(description)) return null;
    if (!skillInstructionValid(instruction)) return null;
    return Skill(
      id: id,
      name: name,
      description: description,
      instruction: instruction,
      createdAt: createdAt,
      updatedAt: updatedAt,
    );
  }
}

/// ZH
/// 校验技能名；顺序：空 → 长度 → 字符集 → 保留字 → 重名（大小写不敏感）。
///
/// EN
/// Validate a skill name: empty → length → charset → reserved → duplicate (case-insensitive).
SkillNameIssue? skillNameIssue(
  String raw, {
  required Iterable<Skill> existing,
  String? editingId,
}) {
  final name = raw.trim();
  if (name.isEmpty) return SkillNameIssue.empty;
  if (name.length > skillNameMaxLength) return SkillNameIssue.tooLong;
  if (!_skillNamePattern.hasMatch(name)) return SkillNameIssue.invalid;
  if (reservedSkillNames.contains(name)) return SkillNameIssue.reserved;
  final lower = name.toLowerCase();
  for (final skill in existing) {
    if (skill.id == editingId) continue;
    if (skill.name.toLowerCase() == lower) return SkillNameIssue.duplicate;
  }
  return null;
}

bool skillDescriptionValid(String raw) {
  final value = raw.trim();
  return value.isNotEmpty && value.length <= skillDescriptionMaxLength;
}

bool skillInstructionValid(String raw) {
  final value = raw.trim();
  return value.isNotEmpty && value.length <= skillInstructionMaxLength;
}

final class SkillToken {
  const SkillToken({
    required this.name,
    required this.start,
    required this.end,
  });

  final String name;
  final int start;
  final int end;

  String get raw => '/$name';
}

/// ZH
/// 解析文本中的 `/name` token；[knownNames] 非空时只返回已知技能。
///
/// EN
/// Parse `/name` tokens in text; when [knownNames] is given, keep only known skills.
List<SkillToken> parseSkillTokens(String text, {Set<String>? knownNames}) {
  final tokens = <SkillToken>[];
  for (final match in skillTokenPattern.allMatches(text)) {
    final name = match.group(1)!;
    if (name.length > skillNameMaxLength) continue;
    if (name.endsWith('-')) continue;
    if (knownNames != null && !knownNames.contains(name)) continue;
    tokens.add(SkillToken(name: name, start: match.start, end: match.end));
  }
  return tokens;
}

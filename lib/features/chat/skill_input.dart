import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../shared/models/skill.dart';

final RegExp _queryChar = RegExp(r'[a-z0-9-]');
final RegExp _nameChar = RegExp(r'[A-Za-z0-9_-]');
final RegExp _blockedBeforeSlash = RegExp(r'[A-Za-z0-9_/]');

/// ZH
/// 输入框光标处正在编辑的 `/query`；`slashOffset` 指向 `/`。
///
/// EN
/// The `/query` being edited at the composer caret; `slashOffset` points at `/`.
final class SkillQuery {
  const SkillQuery({
    required this.prefix,
    required this.slashOffset,
    required this.endOffset,
  });

  final String prefix;
  final int slashOffset;
  final int endOffset;
}

/// ZH
/// 从当前输入与选区推导技能菜单查询；不满足触发边界或 IME 组合中返回 null。
///
/// EN
/// Derive a skill-menu query from the current value; returns null outside trigger
/// boundaries or while IME composing.
SkillQuery? skillQueryAt(TextEditingValue value) {
  if (!value.selection.isValid || !value.selection.isCollapsed) return null;
  if (value.composing.isValid && !value.composing.isCollapsed) return null;
  final text = value.text;
  final caret = value.selection.baseOffset;
  if (caret < 0 || caret > text.length) return null;
  var start = caret;
  while (start > 0 && _queryChar.hasMatch(text[start - 1])) {
    start--;
  }
  if (start == 0 || text[start - 1] != '/') return null;
  final slash = start - 1;
  if (slash > 0 && _blockedBeforeSlash.hasMatch(text[slash - 1])) {
    return null;
  }
  if (caret < text.length && _nameChar.hasMatch(text[caret])) return null;
  final prefix = text.substring(start, caret);
  if (prefix.length > skillNameMaxLength - 1) return null;
  return SkillQuery(prefix: prefix, slashOffset: slash, endOffset: caret);
}

/// ZH
/// 按输入过滤技能：名称前缀优先，其次名称包含，再次描述包含；同分按名称排序。
///
/// EN
/// Filter skills by query: name prefix first, then name contains, then description
/// contains; ties sort by name.
List<Skill> filterSkillsForQuery(List<Skill> skills, String query) {
  final q = query.toLowerCase();
  final sorted = List<Skill>.of(skills)
    ..sort((a, b) => a.name.compareTo(b.name));
  if (q.isEmpty) return sorted;
  final scored = <(int, Skill)>[];
  for (final skill in sorted) {
    final name = skill.name.toLowerCase();
    final int score;
    if (name.startsWith(q)) {
      score = 0;
    } else if (name.contains(q)) {
      score = 1;
    } else if (skill.description.toLowerCase().contains(q)) {
      score = 2;
    } else {
      continue;
    }
    scored.add((score, skill));
  }
  scored.sort((a, b) {
    final byScore = a.$1.compareTo(b.$1);
    return byScore != 0 ? byScore : a.$2.name.compareTo(b.$2.name);
  });
  return [for (final item in scored) item.$2];
}

/// ZH
/// 把文本里已知的 `/name` token 高亮为 span；纯文本与原文逐字符一致。
///
/// EN
/// Highlight known `/name` tokens as spans; plain text stays identical to the input.
TextSpan buildSkillHighlightedSpan({
  required String text,
  required TextStyle? style,
  required Set<String> knownNames,
  required TextStyle tokenStyle,
}) {
  if (knownNames.isEmpty) return TextSpan(style: style, text: text);
  final tokens = parseSkillTokens(text, knownNames: knownNames);
  if (tokens.isEmpty) return TextSpan(style: style, text: text);
  final base = style ?? const TextStyle();
  final children = <TextSpan>[];
  var cursor = 0;
  for (final token in tokens) {
    if (token.start > cursor) {
      children.add(TextSpan(text: text.substring(cursor, token.start)));
    }
    children.add(
      TextSpan(
        text: text.substring(token.start, token.end),
        style: base.merge(tokenStyle),
      ),
    );
    cursor = token.end;
  }
  if (cursor < text.length) {
    children.add(TextSpan(text: text.substring(cursor)));
  }
  return TextSpan(style: style, children: children);
}

/// ZH
/// 输入框 controller：只重写 [buildTextSpan] 高亮已知 token，IME 组合输入期间回退默认实现。
///
/// EN
/// Composer controller: overrides only [buildTextSpan] to highlight known tokens and
/// falls back to the default while IME composing.
class SkillTokenController extends TextEditingController {
  SkillTokenController({this.knownNames = const {}, super.text});

  Set<String> knownNames;

  void updateKnownNames(Set<String> names) {
    if (names.length == knownNames.length && names.containsAll(knownNames)) {
      return;
    }
    knownNames = names;
    notifyListeners();
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final composing =
        withComposing &&
        value.composing.isValid &&
        !value.composing.isCollapsed;
    if (composing) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }
    final colors = ShadTheme.maybeOf(context)?.colorScheme;
    final tokenStyle = TextStyle(
      color: colors?.primary ?? const Color(0xFF2563EB),
      backgroundColor: (colors?.primary ?? const Color(0xFF2563EB)).withValues(
        alpha: 0.12,
      ),
    );
    return buildSkillHighlightedSpan(
      text: value.text,
      style: style,
      knownNames: knownNames,
      tokenStyle: tokenStyle,
    );
  }
}

/// ZH
/// 退格落在已知 token 末尾时整段删除该 token；其余编辑原样放行。
///
/// EN
/// Backspace at the end of a known token deletes the whole token; all other edits pass through.
class SkillTokenDeleteFormatter extends TextInputFormatter {
  SkillTokenDeleteFormatter({required this.knownNames});

  final Set<String> Function() knownNames;

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    if (!oldValue.selection.isValid || !oldValue.selection.isCollapsed) {
      return newValue;
    }
    if (!newValue.selection.isValid || !newValue.selection.isCollapsed) {
      return newValue;
    }
    if (!oldValue.composing.isCollapsed || !newValue.composing.isCollapsed) {
      return newValue;
    }
    final oldCaret = oldValue.selection.baseOffset;
    final newCaret = newValue.selection.baseOffset;
    if (newCaret != oldCaret - 1 || newCaret < 0) return newValue;
    final removed = oldValue.text.substring(newCaret, oldCaret);
    if (removed.characters.length != 1) return newValue;
    if (oldValue.text.replaceRange(newCaret, oldCaret, '') != newValue.text) {
      return newValue;
    }
    final token = _tokenEndingAt(oldValue.text, oldCaret);
    if (token == null || newCaret < token.start || newCaret >= token.end) {
      return newValue;
    }
    final text = oldValue.text.replaceRange(token.start, token.end, '');
    return TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: token.start),
      composing: TextRange.empty,
    );
  }

  SkillToken? _tokenEndingAt(String text, int end) {
    final tokens = parseSkillTokens(text, knownNames: knownNames());
    for (final token in tokens) {
      if (token.end == end) return token;
    }
    return null;
  }
}

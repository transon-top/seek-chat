import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../shared/models/skill.dart';

/// ZH
/// 技能 token 高亮底色的圆角、左右内边距与高度系数。
///
/// EN
/// Skill-token highlight radius, horizontal padding and height factor.
const double skillTokenChipRadius = 6;
const double skillTokenChipHorizontalPadding = 4;
const double skillTokenChipHeightFactor = 1.4;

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
  while (start > 0 && isSkillQueryChar(text.codeUnitAt(start - 1))) {
    start--;
  }
  if (start == 0 || text[start - 1] != '/') return null;
  final slash = start - 1;
  if (slash > 0 && !canPrecedeSkillSlash(text.codeUnitAt(slash - 1))) {
    return null;
  }
  if (caret < text.length && isSkillBoundaryChar(text.codeUnitAt(caret))) {
    return null;
  }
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

void _paintChip(Canvas canvas, Rect box, double fontSize, Color color) {
  final height = math.min(
    box.height,
    math.max(1, fontSize * skillTokenChipHeightFactor),
  );
  final rect = Rect.fromLTRB(
    box.left - skillTokenChipHorizontalPadding,
    box.center.dy - height / 2,
    box.right + skillTokenChipHorizontalPadding,
    box.center.dy + height / 2,
  );
  canvas.drawRRect(
    RRect.fromRectAndRadius(rect, const Radius.circular(skillTokenChipRadius)),
    Paint()..color = color,
  );
}

/// ZH
/// 在输入框文字下方绘制技能 token 的圆角高亮底色。
///
/// ShadInput 内部是 RenderEditable；附着背景 painter 可复用其精确文本布局与滚动偏移。
///
/// EN
/// Paints rounded skill-token highlight chips behind the text of an input.
///
/// ShadInput wraps a RenderEditable; attaching a background painter reuses its exact text layout and scroll offset.
class SkillTokenHighlight extends StatefulWidget {
  const SkillTokenHighlight({
    super.key,
    required this.controller,
    required this.child,
  });

  final TextEditingController controller;
  final Widget child;

  @override
  State<SkillTokenHighlight> createState() => _SkillTokenHighlightState();
}

class _SkillTokenHighlightState extends State<SkillTokenHighlight> {
  final GlobalKey _boxKey = GlobalKey();
  RenderEditable? _editable;
  late final _SkillInputChipPainter _painter = _SkillInputChipPainter(
    widget.controller,
  );

  @override
  void initState() {
    super.initState();
    _scheduleAttach();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final primary =
        ShadTheme.maybeOf(context)?.colorScheme.primary ??
        const Color(0xFF2563EB);
    _painter.color = primary.withValues(alpha: 0.12);
  }

  @override
  void didUpdateWidget(SkillTokenHighlight oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _painter.controller = widget.controller;
    }
    if (_editable == null || _editable?.painter != _painter) _scheduleAttach();
  }

  void _scheduleAttach() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _attach();
    });
  }

  void _attach() {
    final root = _boxKey.currentContext?.findRenderObject();
    if (root == null) return;
    RenderEditable? found;
    void visit(RenderObject node) {
      if (found != null) return;
      if (node is RenderEditable) {
        found = node;
        return;
      }
      node.visitChildren(visit);
    }

    visit(root);
    final editable = found;
    if (editable == null) return;
    _editable = editable;
    if (editable.painter != _painter) editable.painter = _painter;
  }

  @override
  void dispose() {
    final editable = _editable;
    if (editable != null && editable.attached && editable.painter == _painter) {
      editable.painter = null;
    }
    _painter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(key: _boxKey, child: widget.child);
  }
}

class _SkillInputChipPainter extends RenderEditablePainter {
  _SkillInputChipPainter(this._controller);

  TextEditingController _controller;
  Color color = const Color(0x1F2563EB);

  TextEditingController get controller => _controller;
  set controller(TextEditingController value) {
    if (value == _controller) return;
    _controller = value;
    notifyListeners();
  }

  @override
  bool shouldRepaint(covariant _SkillInputChipPainter oldDelegate) =>
      oldDelegate.controller != controller || oldDelegate.color != color;

  @override
  void paint(Canvas canvas, Size size, RenderEditable renderEditable) {
    final ctrl = _controller;
    final value = ctrl.value;
    if (value.composing.isValid && !value.composing.isCollapsed) return;
    final names = ctrl is SkillTokenController
        ? ctrl.knownNames
        : const <String>{};
    if (names.isEmpty) return;
    final tokens = parseSkillTokens(value.text, knownNames: names);
    if (tokens.isEmpty) return;
    final fontSize = renderEditable.text?.style?.fontSize ?? 16;
    for (final token in tokens) {
      final boxes = renderEditable.getBoxesForSelection(
        TextSelection(baseOffset: token.start, extentOffset: token.end),
      );
      for (final box in boxes) {
        _paintChip(canvas, box.toRect(), fontSize, color);
      }
    }
  }
}

/// ZH
/// 非编辑文本（用户气泡）中的技能 token 圆角高亮。
///
/// EN
/// Rounded skill-token highlight for non-editable text (user bubbles).
class SkillHighlightedText extends StatelessWidget {
  const SkillHighlightedText({
    super.key,
    required this.text,
    required this.knownNames,
    required this.style,
    required this.tokenStyle,
  });

  final String text;
  final Set<String> knownNames;
  final TextStyle style;
  final TextStyle tokenStyle;

  @override
  Widget build(BuildContext context) {
    final tokens = knownNames.isEmpty
        ? const <SkillToken>[]
        : parseSkillTokens(text, knownNames: knownNames);
    if (tokens.isEmpty) return Text(text, style: style);
    final defaultStyle = DefaultTextStyle.of(context);
    final baseStyle = defaultStyle.style.merge(style);
    final span = buildSkillHighlightedSpan(
      text: text,
      style: baseStyle,
      knownNames: knownNames,
      tokenStyle: tokenStyle,
    );
    final color = (tokenStyle.color ?? const Color(0xFF2563EB)).withValues(
      alpha: 0.12,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxWidth = constraints.hasBoundedWidth
            ? constraints.maxWidth
            : double.infinity;
        return CustomPaint(
          painter: _SkillTextChipPainter(
            text: text,
            knownNames: knownNames,
            style: baseStyle,
            color: color,
            fontSize: style.fontSize ?? baseStyle.fontSize ?? 16,
            maxWidth: maxWidth,
            textScaler: MediaQuery.textScalerOf(context),
            textDirection: Directionality.of(context),
            locale: Localizations.maybeLocaleOf(context),
            textHeightBehavior: defaultStyle.textHeightBehavior,
          ),
          child: Text.rich(span, style: baseStyle),
        );
      },
    );
  }
}

class _SkillTextChipPainter extends CustomPainter {
  _SkillTextChipPainter({
    required this.text,
    required this.knownNames,
    required this.style,
    required this.color,
    required this.fontSize,
    required this.maxWidth,
    required this.textScaler,
    required this.textDirection,
    required this.locale,
    required this.textHeightBehavior,
  });

  final String text;
  final Set<String> knownNames;
  final TextStyle style;
  final Color color;
  final double fontSize;
  final double maxWidth;
  final TextScaler textScaler;
  final TextDirection textDirection;
  final Locale? locale;
  final ui.TextHeightBehavior? textHeightBehavior;

  @override
  void paint(Canvas canvas, Size size) {
    final tokens = parseSkillTokens(text, knownNames: knownNames);
    if (tokens.isEmpty) return;
    final painter = TextPainter(
      text: TextSpan(style: style, text: text),
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
      textHeightBehavior: textHeightBehavior,
    )..layout(maxWidth: maxWidth);
    try {
      for (final token in tokens) {
        final boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: token.start, extentOffset: token.end),
          boxHeightStyle: ui.BoxHeightStyle.includeLineSpacingMiddle,
          boxWidthStyle: ui.BoxWidthStyle.tight,
        );
        for (final box in boxes) {
          _paintChip(canvas, box.toRect(), fontSize, color);
        }
      }
    } finally {
      painter.dispose();
    }
  }

  @override
  bool shouldRepaint(covariant _SkillTextChipPainter oldDelegate) =>
      oldDelegate.text != text ||
      oldDelegate.style != style ||
      oldDelegate.color != color ||
      oldDelegate.fontSize != fontSize ||
      oldDelegate.maxWidth != maxWidth ||
      oldDelegate.textScaler != textScaler ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.locale != locale ||
      oldDelegate.knownNames.length != knownNames.length ||
      !oldDelegate.knownNames.containsAll(knownNames);
}

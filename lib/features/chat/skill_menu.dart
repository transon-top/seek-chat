import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../shared/models/skill.dart';

/// ZH
/// `/` 技能菜单：标题与设置按钮、过滤后的技能列表、空态；限高内部滚动。
///
/// EN
/// `/` skill menu: title and settings button, filtered skill list and empty states;
/// scrolls internally within its height limit.
class SkillMenu extends StatefulWidget {
  const SkillMenu({
    super.key,
    required this.items,
    required this.hasSkills,
    required this.selectedIndex,
    required this.onSelect,
    required this.onOpenSettings,
    required this.onCreate,
  });

  final List<Skill> items;

  /// ZH
  /// 技能库是否非空，用来区分「无技能」与「无匹配」。
  ///
  /// EN
  /// Whether the library is non-empty, distinguishing "no skills" from "no matches".
  final bool hasSkills;
  final int selectedIndex;
  final ValueChanged<Skill> onSelect;
  final VoidCallback onOpenSettings;
  final VoidCallback onCreate;

  @override
  State<SkillMenu> createState() => _SkillMenuState();
}

class _SkillMenuState extends State<SkillMenu> {
  static const double _rowHeight = 56;
  final ScrollController _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(SkillMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex ||
        oldWidget.items.length != widget.items.length) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _revealSelected());
    }
  }

  void _revealSelected() {
    if (!mounted || !_scroll.hasClients) return;
    final index = widget.selectedIndex;
    if (index < 0 || index >= widget.items.length) return;
    final position = _scroll.position;
    final top = index * _rowHeight;
    final bottom = top + _rowHeight;
    if (top < position.pixels) {
      _scroll.jumpTo(
        top.clamp(position.minScrollExtent, position.maxScrollExtent),
      );
    } else if (bottom > position.pixels + position.viewportDimension) {
      _scroll.jumpTo(
        (bottom - position.viewportDimension).clamp(
          position.minScrollExtent,
          position.maxScrollExtent,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final items = widget.items;
    return Container(
      key: const Key('skill-menu'),
      decoration: BoxDecoration(
        color: colors.card,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: colors.border),
        boxShadow: const [
          BoxShadow(
            color: Color(0x14000000),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.only(left: 14, right: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      l10n.skillMenuTitle,
                      style: TextStyle(
                        fontSize: 13,
                        height: 18 / 13,
                        fontWeight: FontWeight.w500,
                        color: colors.mutedForeground,
                      ),
                    ),
                  ),
                  Semantics(
                    button: true,
                    label: l10n.skillMenuSettings,
                    child: ShadIconButton.ghost(
                      key: const Key('skill-menu-settings'),
                      onPressed: widget.onOpenSettings,
                      icon: Icon(
                        LucideIcons.settings,
                        size: 16,
                        color: colors.mutedForeground,
                      ),
                      width: 36,
                      height: 36,
                      padding: EdgeInsets.zero,
                      foregroundColor: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 4, 14, 16),
                child: Column(
                  children: [
                    Text(
                      widget.hasSkills
                          ? l10n.skillMenuNoMatch
                          : l10n.skillMenuEmpty,
                      style: TextStyle(
                        fontSize: 14,
                        height: 20 / 14,
                        color: colors.mutedForeground,
                      ),
                    ),
                    if (!widget.hasSkills) ...[
                      const SizedBox(height: 10),
                      ShadButton.outline(
                        key: const Key('skill-menu-create'),
                        onPressed: widget.onCreate,
                        child: Text(l10n.skillMenuCreate),
                      ),
                    ],
                  ],
                ),
              )
            else
              Flexible(
                child: ListView.builder(
                  controller: _scroll,
                  shrinkWrap: true,
                  padding: const EdgeInsets.only(bottom: 6),
                  itemExtent: _rowHeight,
                  itemCount: items.length,
                  itemBuilder: (context, index) {
                    final skill = items[index];
                    final selected = index == widget.selectedIndex;
                    return _SkillMenuItem(
                      skill: skill,
                      selected: selected,
                      onTap: () => widget.onSelect(skill),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SkillMenuItem extends StatelessWidget {
  const _SkillMenuItem({
    required this.skill,
    required this.selected,
    required this.onTap,
  });

  final Skill skill;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: '/${skill.name} ${skill.description}',
      onTap: onTap,
      excludeSemantics: true,
      child: GestureDetector(
        key: Key('skill-menu-item-${skill.name}'),
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          color: selected ? colors.accent : Colors.transparent,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              Text(
                '/${skill.name}',
                style: TextStyle(
                  fontSize: 15,
                  height: 20 / 15,
                  fontWeight: FontWeight.w500,
                  color: colors.foreground,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  skill.description,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    height: 18 / 13,
                    color: colors.mutedForeground,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

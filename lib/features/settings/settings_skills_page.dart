import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../shared/models/skill.dart';
import '../../shared/prefs/skills_store.dart';
import 'settings_page.dart';
import 'settings_widgets.dart';

/// ZH
/// 技能列表页：名称与描述、空态创建引导、新建入口与编辑跳转。
///
/// EN
/// Skill library page: name and description, empty-state guide, create entry and edit links.
class SkillsSettingsPage extends ConsumerWidget {
  const SkillsSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final palette = SettingsPalette.of(context);
    final skills = List<Skill>.of(ref.watch(skillsProvider))
      ..sort((a, b) => a.name.compareTo(b.name));
    return SettingsScaffold(
      title: l10n.settingsSkills,
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          48 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: settingsMaxWidth),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (skills.isEmpty)
                  Container(
                    padding: const EdgeInsets.fromLTRB(20, 32, 20, 28),
                    decoration: BoxDecoration(
                      color: palette.card,
                      borderRadius: BorderRadius.circular(settingsCardRadius),
                    ),
                    child: Column(
                      children: [
                        Icon(
                          LucideIcons.sparkles,
                          size: 26,
                          color: colors.mutedForeground,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          l10n.skillsEmptyTitle,
                          style: TextStyle(
                            fontSize: 16,
                            height: 22 / 16,
                            fontWeight: FontWeight.w500,
                            color: colors.foreground,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          l10n.skillsEmptyBody,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 13,
                            height: 18 / 13,
                            color: colors.mutedForeground,
                          ),
                        ),
                        const SizedBox(height: 16),
                        ShadButton(
                          key: const Key('skill-create-empty'),
                          onPressed: () =>
                              context.push(SettingsRoutes.skillNew),
                          child: Text(l10n.skillsCreate),
                        ),
                      ],
                    ),
                  )
                else ...[
                  Align(
                    alignment: Alignment.centerRight,
                    child: ShadButton(
                      key: const Key('skill-create'),
                      onPressed: () => context.push(SettingsRoutes.skillNew),
                      child: Text(l10n.skillsCreate),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: palette.card,
                      borderRadius: BorderRadius.circular(settingsCardRadius),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final skill in skills)
                          _SkillRow(
                            skill: skill,
                            onTap: () => context.push(
                              SettingsRoutes.skillEdit(skill.id),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SkillRow extends StatelessWidget {
  const _SkillRow({required this.skill, required this.onTap});

  final Skill skill;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    return InkWell(
      key: Key('skill-row-${skill.name}'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(settingsCardRadius),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    skill.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 20 / 15,
                      fontWeight: FontWeight.w500,
                      color: colors.foreground,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    skill.description,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 18 / 13,
                      color: colors.mutedForeground,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              LucideIcons.chevronRight,
              size: 16,
              color: colors.mutedForeground,
            ),
          ],
        ),
      ),
    );
  }
}

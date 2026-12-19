import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../shared/prefs/thinking_display_store.dart';
import 'settings_page.dart';
import 'settings_widgets.dart';

/// ZH
/// 个性化页：思考内容自动折叠开关与「技能」入口。
///
/// EN
/// Personalization page: thinking auto-collapse switch and the Skills entry.
class PersonalizationSettingsPage extends ConsumerWidget {
  const PersonalizationSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final autoCollapse = ref.watch(thinkingAutoCollapseProvider);
    return SettingsScaffold(
      title: l10n.settingsPersonalization,
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          16,
          16,
          16,
          48 + MediaQuery.paddingOf(context).bottom,
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: settingsMaxWidth),
            child: SettingsSection(
              title: l10n.settingsPersonalization,
              children: [
                _ThinkingAutoCollapseRow(
                  value: autoCollapse,
                  onChanged: ref
                      .read(thinkingAutoCollapseProvider.notifier)
                      .setAutoCollapse,
                ),
                SettingsRow(
                  key: const Key('settings-skills'),
                  icon: LucideIcons.sparkles,
                  label: l10n.settingsSkills,
                  onTap: () => context.push(SettingsRoutes.skills),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// ZH
/// 开关行：整行可点，右侧开关与字体大小页同款。
///
/// EN
/// Switch row: the whole row is tappable; the trailing switch matches the font size page.
class _ThinkingAutoCollapseRow extends StatelessWidget {
  const _ThinkingAutoCollapseRow({
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    return MergeSemantics(
      child: InkWell(
        key: const Key('settings-thinking-auto-collapse'),
        onTap: () => onChanged(!value),
        borderRadius: BorderRadius.circular(settingsCardRadius),
        child: SizedBox(
          height: 56,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    l10n.settingsThinkingAutoCollapse,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 20 / 15,
                      color: colors.foreground,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                ShadSwitch(
                  key: const Key('settings-thinking-auto-collapse-switch'),
                  value: value,
                  onChanged: onChanged,
                  width: 51,
                  height: 31,
                  margin: 3,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

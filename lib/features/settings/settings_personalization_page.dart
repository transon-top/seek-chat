import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import 'settings_page.dart';
import 'settings_widgets.dart';

/// ZH
/// 个性化页：当前只有「技能」入口。
///
/// EN
/// Personalization page: currently only the Skills entry.
class PersonalizationSettingsPage extends ConsumerWidget {
  const PersonalizationSettingsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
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

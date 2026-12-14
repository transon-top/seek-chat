import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shadcn_ui/shadcn_ui.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../shared/models/skill.dart';
import '../../shared/prefs/skills_store.dart';
import '../../shared/widgets/app_dialogs.dart';
import 'settings_widgets.dart';

/// ZH
/// 新建 / 编辑技能页：名称、描述、指令，实时校验；编辑时可删除（需确认）。
///
/// EN
/// New / edit skill page: name, description, instruction with live validation;
/// editing can delete after confirmation.
class SkillEditSettingsPage extends ConsumerStatefulWidget {
  const SkillEditSettingsPage({super.key, this.skillId});

  final String? skillId;

  @override
  ConsumerState<SkillEditSettingsPage> createState() =>
      _SkillEditSettingsPageState();
}

class _SkillEditSettingsPageState extends ConsumerState<SkillEditSettingsPage> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  late final TextEditingController _instruction;
  Skill? _existing;

  @override
  void initState() {
    super.initState();
    final id = widget.skillId;
    if (id != null) {
      for (final skill in ref.read(skillsProvider)) {
        if (skill.id == id) {
          _existing = skill;
          break;
        }
      }
    }
    final existing = _existing;
    _name = TextEditingController(text: existing?.name ?? '');
    _description = TextEditingController(text: existing?.description ?? '');
    _instruction = TextEditingController(text: existing?.instruction ?? '');
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _instruction.dispose();
    super.dispose();
  }

  String? _nameError(AppLocalizations l10n, List<Skill> skills) {
    if (_name.text.trim().isEmpty) return null;
    return switch (skillNameIssue(
      _name.text,
      existing: skills,
      editingId: widget.skillId,
    )) {
      null => null,
      SkillNameIssue.empty => null,
      SkillNameIssue.tooLong => l10n.skillNameTooLong(skillNameMaxLength),
      SkillNameIssue.invalid => l10n.skillNameInvalid,
      SkillNameIssue.reserved => l10n.skillNameReserved,
      SkillNameIssue.duplicate => l10n.skillNameDuplicate,
    };
  }

  Future<void> _save() async {
    final skills = ref.read(skillsProvider);
    final valid =
        skillNameIssue(
              _name.text,
              existing: skills,
              editingId: widget.skillId,
            ) ==
            null &&
        skillDescriptionValid(_description.text) &&
        skillInstructionValid(_instruction.text);
    if (!valid) return;
    final notifier = ref.read(skillsProvider.notifier);
    final existing = _existing;
    if (existing == null) {
      await notifier.create(
        name: _name.text,
        description: _description.text,
        instruction: _instruction.text,
      );
    } else {
      await notifier.update(
        existing.copyWith(
          name: _name.text,
          description: _description.text,
          instruction: _instruction.text,
        ),
      );
    }
    if (mounted) Navigator.of(context).maybePop();
  }

  Future<void> _delete() async {
    final existing = _existing;
    if (existing == null) return;
    final l10n = AppLocalizations.of(context)!;
    final confirmed = await showAppConfirmDialog(
      context,
      title: l10n.skillDeleteTitle,
      description: l10n.skillDeleteBody,
      cancelLabel: l10n.cancel,
      confirmLabel: l10n.delete,
      destructive: true,
    );
    if (confirmed != true || !mounted) return;
    await ref.read(skillsProvider.notifier).delete(existing.id);
    if (mounted) Navigator.of(context).maybePop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final colors = ShadTheme.of(context).colorScheme;
    final palette = SettingsPalette.of(context);
    final skills = ref.watch(skillsProvider);
    final editing = widget.skillId != null;
    String? fieldError(
      TextEditingController controller,
      int maxLength,
      String Function(int) tooLong,
    ) {
      final value = controller.text.trim();
      if (value.isEmpty || value.length <= maxLength) return null;
      return tooLong(maxLength);
    }

    return SettingsScaffold(
      title: editing ? l10n.skillsEditTitle : l10n.skillsNewTitle,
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
            child: AnimatedBuilder(
              animation: Listenable.merge([_name, _description, _instruction]),
              builder: (context, _) {
                final nameError = _nameError(l10n, skills);
                final descriptionError = fieldError(
                  _description,
                  skillDescriptionMaxLength,
                  l10n.skillDescriptionTooLong,
                );
                final instructionError = fieldError(
                  _instruction,
                  skillInstructionMaxLength,
                  l10n.skillInstructionTooLong,
                );
                final canSave =
                    skillNameIssue(
                          _name.text,
                          existing: skills,
                          editingId: widget.skillId,
                        ) ==
                        null &&
                    skillDescriptionValid(_description.text) &&
                    skillInstructionValid(_instruction.text);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: palette.card,
                        borderRadius: BorderRadius.circular(settingsCardRadius),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Field(
                            label: l10n.skillName,
                            hint: l10n.skillNameHint,
                            error: nameError,
                            child: _InputBox(
                              child: ShadInput(
                                key: const Key('skill-name-input'),
                                controller: _name,
                                autocorrect: false,
                                enableSuggestions: false,
                                decoration: ShadDecoration.none,
                                padding: EdgeInsets.zero,
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 22 / 15,
                                  color: colors.foreground,
                                ),
                                cursorColor: colors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          _Field(
                            label: l10n.skillDescriptionLabel,
                            error: descriptionError,
                            child: _InputBox(
                              child: ShadInput(
                                key: const Key('skill-description-input'),
                                controller: _description,
                                maxLines: 2,
                                minLines: 1,
                                decoration: ShadDecoration.none,
                                padding: EdgeInsets.zero,
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 22 / 15,
                                  color: colors.foreground,
                                ),
                                cursorColor: colors.primary,
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          _Field(
                            label: l10n.skillInstructionLabel,
                            hint: l10n.skillInstructionHint,
                            error: instructionError,
                            child: _InputBox(
                              child: ShadInput(
                                key: const Key('skill-instruction-input'),
                                controller: _instruction,
                                minLines: 5,
                                maxLines: 10,
                                decoration: ShadDecoration.none,
                                padding: EdgeInsets.zero,
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 22 / 15,
                                  color: colors.foreground,
                                ),
                                cursorColor: colors.primary,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        if (editing)
                          ShadButton.outline(
                            key: const Key('skill-delete'),
                            onPressed: _delete,
                            foregroundColor: colors.destructive,
                            child: Text(l10n.skillDelete),
                          ),
                        const Spacer(),
                        ShadButton(
                          key: const Key('skill-save'),
                          onPressed: canSave ? _save : null,
                          child: Text(l10n.save),
                        ),
                      ],
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _Field extends StatelessWidget {
  const _Field({
    required this.label,
    required this.child,
    this.hint,
    this.error,
  });

  final String label;
  final String? hint;
  final String? error;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 14,
            height: 20 / 14,
            fontWeight: FontWeight.w500,
            color: colors.foreground,
          ),
        ),
        if (hint != null)
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Text(
              hint!,
              style: TextStyle(
                fontSize: 12,
                height: 16 / 12,
                color: colors.mutedForeground,
              ),
            ),
          ),
        const SizedBox(height: 8),
        child,
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              error!,
              style: TextStyle(
                fontSize: 12,
                height: 16 / 12,
                color: colors.destructive,
              ),
            ),
          ),
      ],
    );
  }
}

class _InputBox extends StatelessWidget {
  const _InputBox({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = ShadTheme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: colors.border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}

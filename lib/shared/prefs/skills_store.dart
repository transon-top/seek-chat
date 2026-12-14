import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../models/json.dart';
import '../models/skill.dart';
import 'preferences_provider.dart';

/// ZH
/// 技能库的本地持久化：`SharedPreferences` 中的一段版本化 JSON 列表。
/// 技能属于设置，历史导入与清除本地会话均保留。
///
/// EN
/// Local persistence for the skill library: versioned JSON in `SharedPreferences`.
/// Skills belong to settings and survive history import and clearing local chats.
class SkillsStore {
  SkillsStore(this._preferences);

  static const storageKey = 'skills.library';
  static const version = 1;

  final SharedPreferences _preferences;

  /// ZH
  /// 损坏数据、未知版本或错误结构均降级为空列表。
  ///
  /// EN
  /// Corrupt data, unknown versions or wrong shapes degrade to an empty list.
  List<Skill> load() {
    final json = asJsonMap(
      decodeJsonSource(_preferences.getString(storageKey)),
    );
    if (json == null || json['v'] != version) return const [];
    final raw = json['skills'];
    if (raw is! List) return const [];
    final seen = <String>{};
    final skills = <Skill>[];
    for (final item in raw) {
      final skill = Skill.fromJson(item);
      if (skill == null || !seen.add(skill.name)) continue;
      skills.add(skill);
    }
    return skills;
  }

  Future<void> save(List<Skill> skills) => _preferences.setString(
    storageKey,
    jsonEncode({
      'v': version,
      'skills': [for (final skill in skills) skill.toJson()],
    }),
  );
}

final skillsStoreProvider = Provider<SkillsStore>(
  (ref) => SkillsStore(ref.watch(sharedPreferencesProvider)),
);

/// ZH
/// 技能库状态；设置页与聊天页共同监听。
///
/// EN
/// Skill library state; watched by settings pages and the chat page.
final skillsProvider = NotifierProvider<SkillsNotifier, List<Skill>>(
  SkillsNotifier.new,
);

class SkillsNotifier extends Notifier<List<Skill>> {
  @override
  List<Skill> build() => ref.read(skillsStoreProvider).load();

  Future<Skill> create({
    required String name,
    required String description,
    required String instruction,
  }) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final skill = Skill(
      id: const Uuid().v4(),
      name: name.trim(),
      description: description.trim(),
      instruction: instruction.trim(),
      createdAt: now,
      updatedAt: now,
    );
    await _commit([...state, skill]);
    return skill;
  }

  Future<Skill> update(Skill skill) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    final updated = Skill(
      id: skill.id,
      name: skill.name.trim(),
      description: skill.description.trim(),
      instruction: skill.instruction.trim(),
      createdAt: skill.createdAt,
      updatedAt: now,
    );
    await _commit([
      for (final item in state) item.id == updated.id ? updated : item,
    ]);
    return updated;
  }

  Future<void> delete(String id) async {
    await _commit([
      for (final item in state)
        if (item.id != id) item,
    ]);
  }

  Future<void> _commit(List<Skill> next) async {
    await ref.read(skillsStoreProvider).save(next);
    state = List.unmodifiable(next);
  }
}

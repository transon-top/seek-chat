import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seek_chat/shared/prefs/preferences_provider.dart';
import 'package:seek_chat/shared/prefs/skills_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<SharedPreferences> prefsWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  ProviderContainer containerFor(SharedPreferences prefs) =>
      ProviderContainer.test(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );

  test(
    'corrupt or wrong-version storage degrades to an empty library',
    () async {
      for (final raw in [
        '{bad',
        '[]',
        '{"v":2,"skills":[]}',
        '{"v":1,"skills":"x"}',
      ]) {
        final prefs = await prefsWith({SkillsStore.storageKey: raw});
        expect(SkillsStore(prefs).load(), isEmpty);
      }
    },
  );

  test('skips corrupt entries and duplicate names on load', () async {
    final prefs = await prefsWith({
      SkillsStore.storageKey:
          '{"v":1,"skills":['
          '{"id":"1","name":"ok","description":"d","instruction":"i","createdAt":1,"updatedAt":1},'
          '{"id":"2","name":"Bad","description":"d","instruction":"i","createdAt":1,"updatedAt":1},'
          '{"id":"3","name":"ok","description":"d2","instruction":"i2","createdAt":1,"updatedAt":1},'
          '{"id":"4","name":"no-desc","description":"","instruction":"i","createdAt":1,"updatedAt":1},'
          '{"id":"5","name":"no-inst","description":"d","instruction":"   ","createdAt":1,"updatedAt":1},'
          '{"id":"6","name":" padded ","description":"d","instruction":"i","createdAt":1,"updatedAt":1},'
          '42'
          ']}',
    });
    final skills = SkillsStore(prefs).load();
    expect(skills.map((s) => s.name), ['ok']);
  });

  test('create, update and delete persist across containers', () async {
    final prefs = await prefsWith({});
    final container = containerFor(prefs);
    addTearDown(container.dispose);

    final created = await container
        .read(skillsProvider.notifier)
        .create(name: 'translate', description: '翻译', instruction: '翻译成英文');
    expect(container.read(skillsProvider).single.name, 'translate');
    expect(created.createdAt, greaterThan(0));

    final updated = await container
        .read(skillsProvider.notifier)
        .update(created.copyWith(description: '新描述', instruction: '翻译成中文'));
    expect(updated.description, '新描述');

    final reloaded = containerFor(prefs);
    addTearDown(reloaded.dispose);
    final loaded = reloaded.read(skillsProvider);
    expect(loaded.single.id, created.id);
    expect(loaded.single.instruction, '翻译成中文');

    await reloaded.read(skillsProvider.notifier).delete(created.id);
    expect(reloaded.read(skillsProvider), isEmpty);
    final afterDelete = containerFor(prefs);
    addTearDown(afterDelete.dispose);
    expect(afterDelete.read(skillsProvider), isEmpty);
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seek_chat/shared/prefs/preferences_provider.dart';
import 'package:seek_chat/shared/prefs/thinking_display_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<SharedPreferences> prefsWith(Map<String, Object> values) async {
    SharedPreferences.setMockInitialValues(values);
    return SharedPreferences.getInstance();
  }

  ProviderContainer containerWith(SharedPreferences prefs) =>
      ProviderContainer.test(
        overrides: [sharedPreferencesProvider.overrideWithValue(prefs)],
      );

  test('auto-collapse is off by default', () async {
    final container = containerWith(await prefsWith({}));
    expect(container.read(thinkingAutoCollapseProvider), isFalse);
  });

  test('persists the switch and reloads it', () async {
    final prefs = await prefsWith({});
    final container = containerWith(prefs);
    final notifier = container.read(thinkingAutoCollapseProvider.notifier);

    await notifier.setAutoCollapse(true);
    expect(prefs.getBool(ThinkingDisplayStore.autoCollapseKey), isTrue);
    expect(containerWith(prefs).read(thinkingAutoCollapseProvider), isTrue);

    await notifier.setAutoCollapse(false);
    expect(prefs.getBool(ThinkingDisplayStore.autoCollapseKey), isFalse);
    expect(containerWith(prefs).read(thinkingAutoCollapseProvider), isFalse);
  });

  test('reads a stored preference without changing the key', () async {
    final prefs = await prefsWith({ThinkingDisplayStore.autoCollapseKey: true});
    expect(containerWith(prefs).read(thinkingAutoCollapseProvider), isTrue);
  });
}

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'preferences_provider.dart';

/// ZH
/// 聊天思考内容的展示偏好：是否自动折叠，默认关闭。
///
/// 只影响渲染，不写入回复快照或数据库。
///
/// EN
/// Display preference for thinking content in chat: whether it auto-collapses, off by default.
///
/// Rendering only; never written to reply snapshots or the database.
class ThinkingDisplayStore {
  ThinkingDisplayStore(this._preferences);

  static const autoCollapseKey = 'ui.thinkingAutoCollapse';

  final SharedPreferences _preferences;

  bool get autoCollapse => _preferences.getBool(autoCollapseKey) ?? false;

  Future<void> setAutoCollapse(bool value) =>
      _preferences.setBool(autoCollapseKey, value);
}

final thinkingDisplayStoreProvider = Provider<ThinkingDisplayStore>(
  (ref) => ThinkingDisplayStore(ref.watch(sharedPreferencesProvider)),
);

final thinkingAutoCollapseProvider =
    NotifierProvider<ThinkingAutoCollapseNotifier, bool>(
      ThinkingAutoCollapseNotifier.new,
    );

class ThinkingAutoCollapseNotifier extends Notifier<bool> {
  @override
  bool build() => ref.read(thinkingDisplayStoreProvider).autoCollapse;

  Future<void> setAutoCollapse(bool value) async {
    state = value;
    await ref.read(thinkingDisplayStoreProvider).setAutoCollapse(value);
  }
}

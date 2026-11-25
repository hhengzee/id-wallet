import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/card_colors.dart';

/// 卡片颜色主题设置（2026-11-25：设置里加“卡片颜色”选项，
/// 八套保留、可切换：糖果亮渐变（默认）、月光白、白底大色块、
/// 金属光泽、真实卡面、新版深色鲜明、旧版深色 muted、浅色 pastel；
/// 绚彩与浓彩亮色已于 2026-11-25 14:01 按用户要求删掉）。
///
/// 存储跟 SettingsService 同一套做法：SharedPreferences；
/// 另加一个 [ValueNotifier]，设置页一点即切换、首页卡堆
/// 立即换色，不用重启。启动时 main.dart 先调 [load] 读盘，
/// 读不到或值非法时默认糖果亮渐变。
class CardColorThemeService {
  CardColorThemeService._();

  static final CardColorThemeService instance = CardColorThemeService._();

  static const _key = 'card_color_theme';

  /// 当前主题（ValueListenableBuilder 监听它换色）。
  final ValueNotifier<CardColorTheme> notifier =
      ValueNotifier(CardColorTheme.candy);

  CardColorTheme get current => notifier.value;

  /// 启动时读盘（main.dart 里 runApp 之前调）。
  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    notifier.value =
        CardColorTheme.fromStorageValue(prefs.getString(_key));
  }

  /// 切换主题：写盘＋通知监听者立即换色。
  Future<void> setTheme(CardColorTheme theme) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, theme.storageValue);
    notifier.value = theme;
  }
}

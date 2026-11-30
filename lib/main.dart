import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'screens/home_screen.dart';
import 'screens/lock_screen.dart';
import 'services/card_color_theme_service.dart';
import 'services/document_repository.dart';
import 'services/lock_service.dart';
import 'services/notification_service.dart';
import 'widgets/apple_design.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await NotificationService.instance.initialize();
  // 读卡片颜色主题（默认实验室配色；设置页切换后下次启动仍是所选主题）。
  try {
    await CardColorThemeService.instance.load();
  } catch (_) {
    // 读盘失败时保持默认实验室配色，不阻塞启动。
  }
  // 启动时为全部证件重新排期到期提醒（应用被杀掉后通知仍需恢复）。
  try {
    await DocumentRepository.instance.rescheduleAllReminders();
  } catch (_) {
    // 数据库尚未初始化等情况忽略，首页加载后会再次排期。
  }
  // 启动时清理“最近删除”里超过 30 天的卡片（含照片文件，第 14 条）。
  try {
    await DocumentRepository.instance.purgeExpiredDeleted();
  } catch (_) {
    // 数据库尚未初始化等情况忽略。
  }
  runApp(const IdWalletApp());
}

class IdWalletApp extends StatefulWidget {
  const IdWalletApp({super.key, this.lockAuth});

  /// 认证能力（默认 LockService.instance；测试注入 FakeLockAuth）。
  final LockAuth? lockAuth;

  @override
  State<IdWalletApp> createState() => _IdWalletAppState();
}

class _IdWalletAppState extends State<IdWalletApp> {
  final _lock = LockService.instance;

  bool _locked = true;
  bool _needsSetup = false;
  bool _ready = false;
  late final AppLifecycleListener _lifecycleListener;

  @override
  void initState() {
    super.initState();
    _lifecycleListener = AppLifecycleListener(
      onStateChange: (state) {
        // 切到后台时上锁；面容 / 指纹弹窗只会触发 inactive，不会误锁。
        if (state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) {
          _lockApp();
        }
      },
    );
    _initLockState();
  }

  @override
  void dispose() {
    _lifecycleListener.dispose();
    super.dispose();
  }

  Future<void> _initLockState() async {
    // 面容 ID 开关关掉时：有 PIN 也不上锁，直接进首页。
    final hasPin = await _lock.hasPin;
    final faceIdEnabled = await SettingsService.instance.faceIdEnabled;
    if (!mounted) return;
    setState(() {
      _needsSetup = !hasPin;
      _locked = hasPin && faceIdEnabled;
      _ready = true;
    });
  }

  Future<void> _lockApp() async {
    // 切到后台时上锁；面容 ID 开关关掉时不上锁，直接留在首页。
    // 设置读盘是异步的，读完再决定；读失败时按原有行为上锁，
    // 不让证件内容暴露。
    var enabled = true;
    try {
      enabled = await SettingsService.instance.faceIdEnabled;
    } catch (_) {
      // 读失败：enabled 保持 true，照常上锁。
    }
    if (!mounted) return;
    if (enabled) setState(() => _locked = true);
  }

  void _unlock() {
    setState(() {
      _locked = false;
      _needsSetup = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '证件夹夹',
      debugShowCheckedModeBanner: false,
      locale: const Locale('zh', 'CN'),
      supportedLocales: const [Locale('zh', 'CN'), Locale('en', 'US')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF2563EB),
          brightness: Brightness.light,
        ),
        appBarTheme: const AppBarTheme(centerTitle: false),
        scaffoldBackgroundColor: const Color(0xFFF2F2F7),
      ),
      home: !_ready
          ? const Scaffold(
              body: Center(child: CircularProgressIndicator()),
            )
          : Stack(
              children: [
                // 首页常驻在锁屏之下：锁屏是半透明覆盖层，透出后面
                // 首页卡片堆叠的模糊轮廓（毛玻璃透视），而不是整页替换；
                // 解锁后锁屏移走，首页已在原地、无需重建。
                // 首页包一层 SwipeBackUnderlay（第 6 条）：有页面盖上来时
                // 首页向左滑 30px 并变暗，顶页右滑返回时随手指进度回位变亮。
                const SwipeBackUnderlay(child: HomeScreen()),
                if (_locked || _needsSetup)
                  LockScreen(
                    isSetup: _needsSetup,
                    onUnlocked: _unlock,
                    lockAuth: widget.lockAuth,
                  ),
              ],
            ),
    );
  }
}

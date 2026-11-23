import 'dart:math' show pi;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../services/lock_service.dart';
import '../widgets/apple_design.dart';
import '../widgets/glass.dart';
import '../widgets/pin_pad.dart';

/// 应用锁屏：面容 ID 优先且必需，PIN 码仅作兜底。
///
/// - 首次启动：设置 6 位 PIN（兜底凭证）；设备已录入面容 ID 时自动启用面容 ID。
/// - 每次解锁：有面容 ID 可用时，首帧渲染后自动弹出验证（不在 initState 里
///   直接调——iOS 上首帧前调 LAContext 弹窗可能不出或立即被取消，
///   上一轮用户仍需手动点就是这么来的）；从后台返回时再自动弹一次。
/// - 生物识别连续失败 3 次（或被系统锁定、或设备未录入）时自动切到 PIN，
///   不让用户卡在生物识别页；PIN 页可点“改用面容 ID 验证”回去重试。
class LockScreen extends StatefulWidget {
  const LockScreen({
    super.key,
    required this.isSetup,
    required this.onUnlocked,
    this.lockAuth,
  });

  /// true：首次设置 PIN；false：解锁。
  final bool isSetup;
  final VoidCallback onUnlocked;

  /// 认证能力（默认 LockService.instance；测试注入 FakeLockAuth）。
  final LockAuth? lockAuth;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

enum _UnlockMode { biometric, pin }

/// 生物识别连续失败几次后自动切到 PIN。
const int kBiometricFailuresBeforePin = 3;

class _LockScreenState extends State<LockScreen> with WidgetsBindingObserver {
  late final LockAuth _lock;

  String _entered = '';
  String? _firstPin;
  String? _error;
  bool _busy = false;

  /// 解锁方式：生物识别优先；不可用时用 PIN。
  _UnlockMode _mode = _UnlockMode.biometric;
  BiometricKind _bioKind = BiometricKind.none;
  bool _checkingBio = true;

  /// 生物识别连续失败次数（成功或切到 PIN 后清零）。
  int _bioFailures = 0;

  /// 当前前台会话里是否已自动弹过一次生物识别（防重复弹）。
  bool _autoAttempted = false;

  /// PIN 兜底的原因说明（未录入 / 被锁定 / 多次失败）。
  String? _pinFallbackNote;

  bool get _isFace => _bioKind == BiometricKind.face;

  String get _bioName => _isFace ? '面容 ID' : '指纹';

  @override
  void initState() {
    super.initState();
    _lock = widget.lockAuth ?? LockService.instance;
    WidgetsBinding.instance.addObserver(this);
    _init();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 从后台返回：必须重新过生物识别，自动再弹一次。
    if (state == AppLifecycleState.resumed &&
        !widget.isSetup &&
        _mode == _UnlockMode.biometric &&
        !_busy) {
      _autoAttempted = false;
      _tryBiometric(auto: true);
    }
  }

  Future<void> _init() async {
    if (widget.isSetup) {
      setState(() => _checkingBio = false);
      return;
    }
    final kind = await _lock.biometricKind;
    if (!mounted) return;
    setState(() {
      _bioKind = kind;
      _checkingBio = false;
      _mode =
          kind == BiometricKind.none ? _UnlockMode.pin : _UnlockMode.biometric;
      if (kind == BiometricKind.none) {
        _pinFallbackNote = '此设备未录入面容 ID，请使用密码解锁。';
      }
    });
    if (kind != BiometricKind.none) {
      // 首帧渲染完成后再弹：首帧前调 LAContext.evaluatePolicy，
      // 系统弹窗可能不出或立即被取消，用户就得手动点。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _tryBiometric(auto: true);
      });
    }
  }

  Future<void> _tryBiometric({bool auto = false}) async {
    if (_busy) return;
    if (auto && _autoAttempted) return;
    if (auto) _autoAttempted = true;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await _lock.authenticateWithBiometrics();
    if (!mounted) return;
    setState(() => _busy = false);
    switch (result) {
      case BiometricResult.success:
        _bioFailures = 0;
        widget.onUnlocked();
      case BiometricResult.failed:
        // 验证失败或用户取消：连续失败 3 次后自动切到 PIN，
        // 不让用户卡在生物识别页（上一轮失败分支只显示错误、
        // 没有任何进 PIN 的入口）。
        _bioFailures++;
        if (_bioFailures >= kBiometricFailuresBeforePin) {
          _bioFailures = 0;
          setState(() {
            _mode = _UnlockMode.pin;
            _pinFallbackNote = '$_bioName 多次验证未通过，请使用密码解锁。';
            _error = null;
          });
        } else {
          setState(() => _error = _bioFailures >= 2
              ? '验证未通过，请重试（再失败一次将切换到密码解锁）'
              : '验证未通过，请重试');
        }
      case BiometricResult.lockedOut:
        // 被系统锁定：改走 PIN 兜底。
        _bioFailures = 0;
        setState(() {
          _mode = _UnlockMode.pin;
          _pinFallbackNote = '$_bioName 多次验证失败已被系统锁定，请使用密码解锁。';
          _error = null;
        });
      case BiometricResult.unavailable:
        setState(() {
          _mode = _UnlockMode.pin;
          _pinFallbackNote = '此设备未录入$_bioName，请使用密码解锁。';
          _error = null;
        });
      case BiometricResult.error:
        setState(() => _error = '验证出现问题，请重试');
    }
  }

  void _onDigit(String d) {
    if (_entered.length >= 6 || _busy) return;
    setState(() {
      _entered += d;
      _error = null;
    });
    if (_entered.length == 6) {
      _submitPin();
    }
  }

  void _onDelete() {
    if (_entered.isEmpty || _busy) return;
    setState(() => _entered = _entered.substring(0, _entered.length - 1));
  }

  Future<void> _submitPin() async {
    setState(() => _busy = true);
    if (widget.isSetup) {
      if (_firstPin == null) {
        // 第一次输入，等待确认。
        setState(() {
          _firstPin = _entered;
          _entered = '';
          _busy = false;
        });
      } else if (_entered == _firstPin) {
        await _lock.setPin(_entered);
        if (!mounted) return;
        setState(() => _busy = false);
        await _showSetupDone();
        widget.onUnlocked();
      } else {
        setState(() {
          _error = '两次输入不一致，请重新设置';
          _firstPin = null;
          _entered = '';
          _busy = false;
        });
      }
    } else {
      final ok = await _lock.verifyPin(_entered);
      if (!mounted) return;
      if (ok) {
        widget.onUnlocked();
      } else {
        setState(() {
          _error = '密码错误，请重试';
          _entered = '';
          _busy = false;
        });
      }
    }
  }

  /// 设置完成后说明生物识别状态（面容 ID 跟随系统，无需单独开关）。
  Future<void> _showSetupDone() async {
    final kind = await _lock.biometricKind;
    if (!mounted) return;
    final text = kind == BiometricKind.none
        ? '密码已设置。当前设备未录入面容 ID，将使用密码解锁；在系统设置中录入面容 ID 后，下次打开将自动使用面容 ID 验证。'
        : '密码已设置。已开启面容 ID 验证，以后打开应用时请先验证面容 ID；面容 ID 不可用时可用密码解锁。';
    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (context) => AlertDialog(
        title: const Text('设置完成'),
        content: Text(text),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('知道了'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_checkingBio) {
      return const Scaffold(
        body: GlassBackground(
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }
    if (widget.isSetup) return _buildPinSetup(context, theme);
    if (_mode == _UnlockMode.biometric) return _buildBiometric(context, theme);
    return _buildPinUnlock(context, theme);
  }

  /// 锁屏内容统一包在居中的玻璃面板里：
  /// - 显式 Center + CrossAxisAlignment.center + 各文本 textAlign.center，
  ///   居中不依赖 Column 的默认对齐；
  /// - 面板宽度不超过 420，避免大屏上内容拉得过宽。
  Widget _lockPanel(BuildContext context, List<Widget> children) {
    return Scaffold(
      body: GlassBackground(
        child: SafeArea(
          child: Center(
            child: SingleChildScrollView(
              padding:
                  const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: GlassContainer(
                  padding: const EdgeInsets.fromLTRB(24, 32, 24, 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: children,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _lockTitle(BuildContext context, ThemeData theme, String text) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: AppText.display(context),
    );
  }

  Widget _lockSubtitle(BuildContext context, ThemeData theme, String text) {
    return Text(
      text,
      textAlign: TextAlign.center,
      style: AppText.subhead(context).copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  Widget _lockError(BuildContext context, ThemeData theme) {
    return SizedBox(
      height: 24,
      child: _error == null
          ? null
          : Text(
              _error!,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
    );
  }

  Widget _lockFootnote(BuildContext context, ThemeData theme) {
    return Text(
      '密码与证件数据只保存在本机，不会上传到任何服务器。',
      textAlign: TextAlign.center,
      style: AppText.footnote(context).copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
  }

  /// 面容识别页（参考随身卡夹锁屏，简洁）：模糊的卡片堆叠背景、
  /// 顶部黑色圆角方块里的绿色 Face ID 笑脸、锁 + 应用名 + 一句说明、
  /// 下方验证状态。常驻按钮一个不要；失败后才出现“再试一次”，
  /// 多次失败自动切 PIN（逻辑不变）。
  Widget _buildBiometric(BuildContext context, ThemeData theme) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          const _LockBlurredBackdrop(),
          SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                const SizedBox(height: 56),
                Container(
                  width: 120,
                  height: 120,
                  decoration: BoxDecoration(
                    color: Colors.black,
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 24,
                        offset: const Offset(0, 10),
                      ),
                    ],
                  ),
                  child: const Center(
                    child: FaceIdGlyph(size: 64),
                  ),
                ),
                const SizedBox(height: 44),
                const Icon(Icons.lock, size: 30, color: Colors.black87),
                const SizedBox(height: 14),
                Text(
                  '证件夹夹',
                  style: AppText.display(context).copyWith(
                    color: Colors.black87,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  '解锁后才能查看卡片内容',
                  style: AppText.subhead(context).copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const Spacer(),
                _biometricStatus(context, theme),
                const SizedBox(height: 96),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 验证状态行：验证中显示绿色 Face ID 图标 +“正在验证身份...”；
  /// 失败后显示错误文案 +“再试一次”（只在失败后出现，不常驻）；
  /// 其余时间留空，不堆按钮和文字。
  Widget _biometricStatus(BuildContext context, ThemeData theme) {
    const green = Color(0xFF34C759);
    if (_busy) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          FaceIdGlyph(
            size: 52,
            color: green.withValues(alpha: 0.75),
          ),
          const SizedBox(height: 16),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: green,
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                '正在验证身份...',
                style: TextStyle(
                  color: green,
                  fontSize: 15,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ],
      );
    }
    if (_error == null) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _error!,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.error,
          ),
        ),
        const SizedBox(height: 12),
        TextButton(
          onPressed: _tryBiometric,
          child: const Text('再试一次'),
        ),
      ],
    );
  }

  Widget _buildPinUnlock(BuildContext context, ThemeData theme) {
    return _lockPanel(context, [
      Icon(
        Icons.lock_outline,
        size: 56,
        color: theme.colorScheme.primary,
      ),
      const SizedBox(height: 20),
      _lockTitle(context, theme, '请输入解锁密码'),
      const SizedBox(height: 8),
      _lockSubtitle(context, theme, _pinFallbackNote ?? '证件夹夹已锁定'),
      const SizedBox(height: 12),
      _lockError(context, theme),
      const SizedBox(height: 24),
      PinPad(
        enteredLength: _entered.length,
        onDigit: _onDigit,
        onDelete: _onDelete,
        enabled: !_busy,
      ),
      const SizedBox(height: 8),
      if (_bioKind != BiometricKind.none)
        TextButton(
          onPressed: _busy
              ? null
              : () {
                  setState(() {
                    _mode = _UnlockMode.biometric;
                    _bioFailures = 0;
                    _autoAttempted = false;
                    _error = null;
                    _entered = '';
                  });
                  _tryBiometric(auto: true);
                },
          child: Text('改用$_bioName验证'),
        ),
      const SizedBox(height: 16),
      _lockFootnote(context, theme),
    ]);
  }

  Widget _buildPinSetup(BuildContext context, ThemeData theme) {
    final title = _firstPin == null ? '设置解锁密码' : '请再输入一次确认';
    return _lockPanel(context, [
      Icon(
        Icons.lock_outline,
        size: 56,
        color: theme.colorScheme.primary,
      ),
      const SizedBox(height: 20),
      _lockTitle(context, theme, title),
      const SizedBox(height: 8),
      _lockSubtitle(
          context, theme, '6 位数字密码，用于保护你的证件信息；面容 ID 不可用时用它解锁'),
      const SizedBox(height: 12),
      _lockError(context, theme),
      const SizedBox(height: 24),
      PinPad(
        enteredLength: _entered.length,
        onDigit: _onDigit,
        onDelete: _onDelete,
        enabled: !_busy,
      ),
      const SizedBox(height: 24),
      _lockFootnote(context, theme),
    ]);
  }
}

/// Face ID 笑脸线条图标（苹果 Face ID 标志的线条画法）：
/// 四角取景框 + 两只眼睛 + 鼻 + 微笑弧，绿色描边。
class FaceIdGlyph extends StatelessWidget {
  const FaceIdGlyph({
    super.key,
    this.size = 64,
    this.color = const Color(0xFF34C759),
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _FaceIdGlyphPainter(
          color: color,
          strokeWidth: size * 0.07,
        ),
      ),
    );
  }
}

class _FaceIdGlyphPainter extends CustomPainter {
  _FaceIdGlyphPainter({required this.color, required this.strokeWidth});

  final Color color;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final w = size.width;
    final h = size.height;
    final inset = w * 0.05;
    final arm = w * 0.20;
    Path corner(double x, double y, double dx, double dy) {
      return Path()
        ..moveTo(x + dx * arm, y)
        ..lineTo(x, y)
        ..lineTo(x, y + dy * arm);
    }

    // 四角取景框。
    canvas.drawPath(corner(inset, inset, 1, 1), paint);
    canvas.drawPath(corner(w - inset, inset, -1, 1), paint);
    canvas.drawPath(corner(inset, h - inset, 1, -1), paint);
    canvas.drawPath(corner(w - inset, h - inset, -1, -1), paint);
    // 双眼：两条短竖线。
    final eyeY = h * 0.40;
    final eyeLen = h * 0.08;
    canvas.drawLine(
        Offset(w * 0.36, eyeY), Offset(w * 0.36, eyeY + eyeLen), paint);
    canvas.drawLine(
        Offset(w * 0.64, eyeY), Offset(w * 0.64, eyeY + eyeLen), paint);
    // 鼻：短竖线带小弯钩。
    final nose = Path()
      ..moveTo(w * 0.5, h * 0.47)
      ..lineTo(w * 0.5, h * 0.57)
      ..quadraticBezierTo(w * 0.5, h * 0.61, w * 0.54, h * 0.61);
    canvas.drawPath(nose, paint);
    // 微笑弧：圆的下半部分（从 36° 到 144°，经过正下方）。
    canvas.drawArc(
      Rect.fromCircle(center: Offset(w * 0.5, h * 0.52), radius: w * 0.16),
      0.2 * pi,
      0.6 * pi,
      false,
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _FaceIdGlyphPainter old) =>
      old.color != color || old.strokeWidth != strokeWidth;
}

/// 锁屏背景：模拟首页卡片堆叠的高斯模糊——几张错开的彩色卡片色块
/// 叠在浅色底上，再整体强模糊 + 蒙白（参考随身卡夹锁屏的毛玻璃背景）。
class _LockBlurredBackdrop extends StatelessWidget {
  const _LockBlurredBackdrop();

  Widget _card({
    required Color top,
    required Color bottom,
    required double topOffset,
    required double left,
    required double right,
  }) {
    return Positioned(
      top: topOffset,
      left: left,
      right: right,
      height: 200,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [top, bottom],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Container(color: const Color(0xFFE9EDF2)),
        _card(
          top: const Color(0xFF2563EB),
          bottom: const Color(0xFF1E3A8A),
          topOffset: 96,
          left: 20,
          right: 20,
        ),
        _card(
          top: const Color(0xFF7C3AED),
          bottom: const Color(0xFF4C1D95),
          topOffset: 280,
          left: 44,
          right: 8,
        ),
        _card(
          top: const Color(0xFF0D9488),
          bottom: const Color(0xFF134E4A),
          topOffset: 464,
          left: 8,
          right: 44,
        ),
        _card(
          top: const Color(0xFF1F2937),
          bottom: const Color(0xFF111827),
          topOffset: 648,
          left: 20,
          right: 20,
        ),
        BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
          child: Container(
            color: Colors.white.withValues(alpha: 0.28),
          ),
        ),
      ],
    );
  }
}

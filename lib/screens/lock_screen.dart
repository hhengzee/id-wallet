import 'package:flutter/material.dart';

import '../services/lock_service.dart';
import '../widgets/pin_pad.dart';

/// 应用锁屏：面容 ID 优先且必需，PIN 码仅作兜底。
///
/// - 首次启动：设置 6 位 PIN（兜底凭证）；设备已录入面容 ID 时自动启用面容 ID。
/// - 每次解锁：有面容 ID 可用时自动弹出验证，失败或取消停留在锁定页，
///   不提供跳过入口；仅当设备未录入面容 ID、或面容 ID 被系统锁定时，
///   才显示 PIN 键盘。
class LockScreen extends StatefulWidget {
  const LockScreen({
    super.key,
    required this.isSetup,
    required this.onUnlocked,
  });

  /// true：首次设置 PIN；false：解锁。
  final bool isSetup;
  final VoidCallback onUnlocked;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

enum _UnlockMode { biometric, pin }

class _LockScreenState extends State<LockScreen> {
  final _lock = LockService.instance;

  String _entered = '';
  String? _firstPin;
  String? _error;
  bool _busy = false;

  /// 解锁方式：生物识别优先；不可用时用 PIN。
  _UnlockMode _mode = _UnlockMode.biometric;
  BiometricKind _bioKind = BiometricKind.none;
  bool _checkingBio = true;

  /// PIN 兜底的原因说明（未录入 / 被锁定）。
  String? _pinFallbackNote;

  bool get _isFace => _bioKind == BiometricKind.face;

  String get _bioName => _isFace ? '面容 ID' : '指纹';

  @override
  void initState() {
    super.initState();
    _init();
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
      _tryBiometric();
    }
  }

  Future<void> _tryBiometric() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    final result = await _lock.authenticateWithBiometrics();
    if (!mounted) return;
    setState(() => _busy = false);
    switch (result) {
      case BiometricResult.success:
        widget.onUnlocked();
      case BiometricResult.failed:
        // 验证失败或用户取消：停留在锁定页，可重试，不提供跳过入口。
        setState(() => _error = '验证未通过，请重试');
      case BiometricResult.lockedOut:
        // 被系统锁定：改走 PIN 兜底。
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
        body: Center(child: CircularProgressIndicator()),
      );
    }
    if (widget.isSetup) return _buildPinSetup(context, theme);
    if (_mode == _UnlockMode.biometric) return _buildBiometric(context, theme);
    return _buildPinUnlock(context, theme);
  }

  Widget _buildBiometric(BuildContext context, ThemeData theme) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            children: [
              const Spacer(),
              Icon(
                _isFace ? Icons.face : Icons.fingerprint,
                size: 72,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 24),
              Text(
                '请验证$_bioName',
                style: theme.textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                '验证身份后才能查看您的证件',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(
                height: 24,
                child: _error == null
                    ? null
                    : Text(
                        _error!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : _tryBiometric,
                icon: Icon(_isFace ? Icons.face : Icons.fingerprint),
                label: Text(_busy ? '验证中…' : '重新验证$_bioName'),
              ),
              const Spacer(),
              Text(
                '密码与证件数据只保存在本机，不会上传到任何服务器。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPinUnlock(BuildContext context, ThemeData theme) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            children: [
              const Spacer(),
              Icon(
                Icons.lock_outline,
                size: 56,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 20),
              Text(
                '请输入解锁密码',
                style: theme.textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                _pinFallbackNote ?? '证件收纳已锁定',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 24,
                child: _error == null
                    ? null
                    : Text(
                        _error!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
              ),
              const SizedBox(height: 24),
              PinPad(
                enteredLength: _entered.length,
                onDigit: _onDigit,
                onDelete: _onDelete,
                enabled: !_busy,
              ),
              const Spacer(),
              Text(
                '密码与证件数据只保存在本机，不会上传到任何服务器。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPinSetup(BuildContext context, ThemeData theme) {
    final title = _firstPin == null ? '设置解锁密码' : '请再输入一次确认';
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            children: [
              const Spacer(),
              Icon(
                Icons.lock_outline,
                size: 56,
                color: theme.colorScheme.primary,
              ),
              const SizedBox(height: 20),
              Text(
                title,
                style: theme.textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              Text(
                '6 位数字密码，用于保护你的证件信息；面容 ID 不可用时用它解锁',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 24,
                child: _error == null
                    ? null
                    : Text(
                        _error!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        ),
                      ),
              ),
              const SizedBox(height: 24),
              PinPad(
                enteredLength: _entered.length,
                onDigit: _onDigit,
                onDelete: _onDelete,
                enabled: !_busy,
              ),
              const Spacer(),
              Text(
                '密码与证件数据只保存在本机，不会上传到任何服务器。',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }
}

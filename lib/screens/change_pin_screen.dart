import 'package:flutter/material.dart';

import '../services/lock_service.dart';
import '../widgets/apple_design.dart';
import '../widgets/pin_pad.dart';

/// 修改解锁密码：先验证旧密码，再输入两次新密码。
class ChangePinScreen extends StatefulWidget {
  const ChangePinScreen({super.key});

  @override
  State<ChangePinScreen> createState() => _ChangePinScreenState();
}

enum _Step { verifyOld, enterNew, confirmNew }

class _ChangePinScreenState extends State<ChangePinScreen> {
  final _lock = LockService.instance;

  _Step _step = _Step.verifyOld;
  String _entered = '';
  String? _newPin;
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _initStep();
  }

  Future<void> _initStep() async {
    final hasPin = await _lock.hasPin;
    if (!mounted) return;
    // 尚未设置 PIN 时直接进入设置新密码。
    if (!hasPin) {
      setState(() => _step = _Step.enterNew);
    }
  }

  String get _title {
    switch (_step) {
      case _Step.verifyOld:
        return '请输入旧密码';
      case _Step.enterNew:
        return '设置新密码';
      case _Step.confirmNew:
        return '请再输入一次确认';
    }
  }

  void _onDigit(String d) {
    if (_entered.length >= 6 || _busy) return;
    setState(() {
      _entered += d;
      _error = null;
    });
    if (_entered.length == 6) {
      _submit();
    }
  }

  void _onDelete() {
    if (_entered.isEmpty || _busy) return;
    setState(() => _entered = _entered.substring(0, _entered.length - 1));
  }

  Future<void> _submit() async {
    setState(() => _busy = true);
    switch (_step) {
      case _Step.verifyOld:
        final ok = await _lock.verifyPin(_entered);
        if (!mounted) return;
        if (ok) {
          setState(() {
            _step = _Step.enterNew;
            _entered = '';
            _busy = false;
          });
        } else {
          setState(() {
            _error = '旧密码错误，请重试';
            _entered = '';
            _busy = false;
          });
        }
      case _Step.enterNew:
        setState(() {
          _newPin = _entered;
          _step = _Step.confirmNew;
          _entered = '';
          _busy = false;
        });
      case _Step.confirmNew:
        if (_entered == _newPin) {
          await _lock.setPin(_entered);
          if (!mounted) return;
          Navigator.of(context).pop(true);
        } else {
          setState(() {
            _error = '两次输入不一致，请重新设置';
            _newPin = null;
            _step = _Step.enterNew;
            _entered = '';
            _busy = false;
          });
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        flexibleSpace: frostedBarBackground(context),
        title: Text('修改解锁密码', style: AppText.title(context)),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            children: [
              const Spacer(),
              Text(
                _title,
                style: theme.textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 8),
              const Text('6 位数字密码'),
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
            ],
          ),
        ),
      ),
    );
  }
}

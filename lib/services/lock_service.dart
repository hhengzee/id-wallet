import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 应用锁：面容 ID / 指纹优先且必需，PIN 码仅作兜底。
///
/// 规则（用户要求）：
/// - 每次冷启动、从后台返回，都必须先过生物识别才能看到证件内容；
/// - 只有设备未录入生物识别、或生物识别被系统锁定时，才允许用 PIN 解锁；
/// - 有生物识别可用时不提供“跳过验证”入口；
/// - 应用锁不可关闭。
/// PIN 本身不保存明文，只保存加盐 SHA-256 摘要（系统钥匙串）。
enum BiometricKind { face, fingerprint, none }

enum BiometricResult { success, failed, lockedOut, unavailable, error }

/// 锁屏用到的认证能力抽象：LockService 实现它；widget 测试用 FakeLockAuth。
abstract class LockAuth {
  Future<BiometricKind> get biometricKind;
  Future<BiometricResult> authenticateWithBiometrics();
  Future<bool> verifyPin(String pin);
  Future<void> setPin(String pin);
}

class LockService implements LockAuth {
  LockService._();

  static final LockService instance = LockService._();

  static const _pinHashKey = 'pin_hash';
  static const _salt = 'id-wallet-pin-salt';

  final FlutterSecureStorage _secureStorage = const FlutterSecureStorage();
  final LocalAuthentication _auth = LocalAuthentication();

  String _hashPin(String pin) {
    final bytes = utf8.encode('$_salt:$pin');
    return sha256.convert(bytes).toString();
  }

  /// 是否已设置 PIN（首次启动设置，生物识别不可用时作兜底）。
  Future<bool> get hasPin async {
    final hash = await _secureStorage.read(key: _pinHashKey);
    return hash != null && hash.isNotEmpty;
  }

  /// 设置 / 修改 PIN。
  @override
  Future<void> setPin(String pin) async {
    await _secureStorage.write(key: _pinHashKey, value: _hashPin(pin));
  }

  /// 校验 PIN。
  @override
  Future<bool> verifyPin(String pin) async {
    final stored = await _secureStorage.read(key: _pinHashKey);
    if (stored == null) return false;
    return stored == _hashPin(pin);
  }

  /// 清除 PIN（仅用于极少数重置场景；应用锁本身不可关闭）。
  Future<void> clearPin() async {
    await _secureStorage.delete(key: _pinHashKey);
  }

  /// 设备当前可用的生物识别类型（面容 ID 优先）。
  /// 未录入或不支持时返回 [BiometricKind.none]。
  @override
  Future<BiometricKind> get biometricKind async {
    try {
      final canCheck = await _auth.canCheckBiometrics;
      final supported = await _auth.isDeviceSupported();
      if (!canCheck || !supported) return BiometricKind.none;
      final types = await _auth.getAvailableBiometrics();
      if (types.contains(BiometricType.face)) return BiometricKind.face;
      if (types.contains(BiometricType.fingerprint)) {
        return BiometricKind.fingerprint;
      }
      if (types.contains(BiometricType.strong) ||
          types.contains(BiometricType.weak)) {
        // Android 上的强/弱生物识别；iOS 不会走到这里。
        return BiometricKind.fingerprint;
      }
      return BiometricKind.none;
    } catch (_) {
      return BiometricKind.none;
    }
  }

  Future<bool> get isBiometricsAvailable async =>
      await biometricKind != BiometricKind.none;

  /// 生物识别验证。返回结果区分成功 / 失败（或用户取消）/ 系统锁定 / 不可用。
  @override
  Future<BiometricResult> authenticateWithBiometrics() async {
    try {
      final ok = await _auth.authenticate(
        localizedReason: '验证身份后才能查看您的证件',
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
      return ok ? BiometricResult.success : BiometricResult.failed;
    } on LocalAuthException catch (e) {
      switch (e.code) {
        case LocalAuthExceptionCode.temporaryLockout:
        case LocalAuthExceptionCode.biometricLockout:
          // 多次失败被系统锁定，只能走 PIN 兜底。
          return BiometricResult.lockedOut;
        case LocalAuthExceptionCode.noBiometricsEnrolled:
        case LocalAuthExceptionCode.noBiometricHardware:
        case LocalAuthExceptionCode.noCredentialsSet:
        case LocalAuthExceptionCode.biometricHardwareTemporarilyUnavailable:
          return BiometricResult.unavailable;
        case LocalAuthExceptionCode.userCanceled:
        case LocalAuthExceptionCode.systemCanceled:
        case LocalAuthExceptionCode.timeout:
        case LocalAuthExceptionCode.userRequestedFallback:
          return BiometricResult.failed;
        default:
          return BiometricResult.error;
      }
    } catch (_) {
      return BiometricResult.error;
    }
  }
}

/// 提醒开关等轻量设置。
class SettingsService {
  SettingsService._();

  static final SettingsService instance = SettingsService._();

  static const _remindersEnabledKey = 'reminders_enabled';

  Future<bool> get remindersEnabled async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getBool(_remindersEnabledKey) ?? true;
  }

  Future<void> setRemindersEnabled(bool enabled) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_remindersEnabledKey, enabled);
  }
}

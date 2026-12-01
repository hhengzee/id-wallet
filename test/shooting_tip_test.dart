import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/schemas.dart';

/// 拍摄提示（第 3 项）：各类提示后统一追加一句通用拍摄要点
/// （光线均匀、避免反光，证件占满画面），添加照片弹窗与证件上传区
/// 显示同一句。
void main() {
  test('银行卡提示保留原句并追加通用要点', () {
    final tip = shootingTipFor('bank_card');
    expect(tip, contains('请拍卡号面'));
    expect(tip, contains('光线均匀'));
    expect(tip, contains('避免反光'));
    expect(tip, contains('证件占满画面'));
  });

  test('身份证提示同样追加通用要点', () {
    final tip = shootingTipFor('id_card');
    expect(tip, contains('身份证'));
    expect(tip, contains('避免反光'));
  });

  test('未知类型走默认提示，同样追加通用要点', () {
    final tip = shootingTipFor('some_unknown_type');
    expect(tip, contains('请拍证件信息面'));
    expect(tip, contains('证件占满画面'));
  });
}

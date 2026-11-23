import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/utils/card_colors.dart';
import 'package:id_wallet/utils/format.dart';

void main() {
  group('maskNumber', () {
    test('空号码返回“未填写”', () {
      expect(maskNumber(''), '未填写');
      expect(maskNumber('   '), '未填写');
    });

    test('长号码保留前 3 后 4，中间打码', () {
      expect(maskNumber('110101199001011234'), '110•••••••••••1234');
      expect(maskNumber('6222021234567890'), '622•••••••••7890');
    });

    test('短号码只保留首尾', () {
      expect(maskNumber('12345'), '1•••5');
      expect(maskNumber('1234'), '1234');
    });
  });

  group('formatDate', () {
    test('中文年月日格式', () {
      expect(formatDate(DateTime(2026, 11, 23)), '2026年11月23日');
      expect(formatDate(null), '未填写');
    });

    test('短格式补零', () {
      expect(formatDateShort(DateTime(2026, 1, 5)), '2026-01-05');
    });
  });

  group('DocumentRecord 到期计算', () {
    test('30 天内到期判定', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final soon = DocumentRecord(
        id: '1',
        typeId: 'passport',
        label: '护照',
        expiryDate: today.add(const Duration(days: 10)),
        createdAt: now,
        updatedAt: now,
      );
      expect(soon.daysUntilExpiry, 10);
      expect(soon.isExpiringSoon, isTrue);
      expect(soon.isExpired, isFalse);
    });

    test('已过期判定', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final expired = DocumentRecord(
        id: '2',
        typeId: 'id_card',
        label: '身份证',
        expiryDate: today.subtract(const Duration(days: 3)),
        createdAt: now,
        updatedAt: now,
      );
      expect(expired.daysUntilExpiry, -3);
      expect(expired.isExpired, isTrue);
      expect(expired.isExpiringSoon, isTrue);
    });

    test('无有效期不提醒', () {
      final now = DateTime.now();
      final noExpiry = DocumentRecord(
        id: '3',
        typeId: 'household',
        label: '户口本',
        createdAt: now,
        updatedAt: now,
      );
      expect(noExpiry.daysUntilExpiry, isNull);
      expect(noExpiry.isExpiringSoon, isFalse);
    });

    test('expiryText 文案', () {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      expect(expiryText(null), '无有效期');
      expect(expiryText(today), '今天到期');
      expect(expiryText(today.add(const Duration(days: 1))), '明天到期');
      expect(expiryText(today.add(const Duration(days: 12))), '还有 12 天到期');
      expect(
          expiryText(today.subtract(const Duration(days: 2))), '已过期 2 天');
    });
  });

  group('内置证件类型', () {
    test('共 6 种内置类型', () {
      expect(BuiltinTypes.all.length, 6);
      expect(
        BuiltinTypes.all.map((t) => t.id),
        containsAll([
          'id_card',
          'passport',
          'driver_license',
          'bank_card',
          'social_security',
          'household',
        ]),
      );
    });
  });

  group('卡片配色', () {
    test('内置类型各有固定渐变', () {
      final a = gradientForType('id_card');
      final b = gradientForType('passport');
      expect(a.top, isNot(b.top));
    });

    test('自定义类型配色稳定', () {
      final first = gradientForCustomType('my-custom-id');
      final second = gradientForCustomType('my-custom-id');
      expect(first.top, second.top);
      expect(first.bottom, second.bottom);
    });
  });
}

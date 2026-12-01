import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/services/ocr/validators.dart';
import 'package:id_wallet/utils/card_colors.dart';
import 'package:id_wallet/utils/format.dart';

/// Luhn-valid test card number, generated at runtime (never a real number).
String _luhnValid16(String prefix15) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix15$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('no Luhn check digit for $prefix15');
}

void main() {
  group('maskNumber', () {
    test('空号码返回“未填写”', () {
      expect(maskNumber(''), '未填写');
      expect(maskNumber('   '), '未填写');
    });

    test('长号码保留前 3 后 4，中间打码', () {
      expect(maskNumber('110101199001011234'), '110•••••••••••1234');
      final card = _luhnValid16('622202123456789');
      expect(maskNumber(card), '622${'•' * 9}${card.substring(12)}');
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

  group('formatDateText', () {
    test('ISO 日期转中文年月日', () {
      expect(formatDateText('1999-08-24'), '1999年8月24日');
      expect(formatDateText('2028/09/08'), '2028年9月8日');
      expect(formatDateText('2028.09.08'), '2028年9月8日');
    });

    test('补零中文日期去零', () {
      expect(formatDateText('2025年02月17日'), '2025年2月17日');
    });

    test('有效期限两侧各转', () {
      expect(formatDateText('2025年02月17日 — 2035年02月17日'),
          '2025年2月17日 — 2035年2月17日');
      expect(formatDateText('2025-02-17 - 2035-02-17'),
          '2025年2月17日 — 2035年2月17日');
    });

    test('只有一边的有效期限', () {
      expect(formatDateText('2025年02月17日 — '), '2025年2月17日 — ');
      expect(formatDateText('2035年02月17日'), '2035年2月17日');
    });

    test('长期原样保留', () {
      expect(formatDateText('长期'), '长期');
      expect(
          formatDateText('2025年02月17日 — 长期'), '2025年2月17日 — 长期');
    });

    test('月年区间转中文年月', () {
      expect(formatDateText('2020.09-2023.06'), '2020年9月—2023年6月');
    });

    test('月/年转中文年月', () {
      expect(formatDateText('09/28'), '2028年9月');
      expect(formatDateText('2028年09月'), '2028年9月');
    });

    test('非日期原样返回', () {
      expect(formatDateText('张三'), '张三');
      expect(formatDateText(''), '');
    });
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
    test('共 7 种内置类型', () {
      expect(BuiltinTypes.all.length, 7);
      expect(
        BuiltinTypes.all.map((t) => t.id),
        containsAll([
          'id_card',
          'passport',
          'driver_license',
          'bank_card',
          'social_security',
          'household',
          'insurance',
        ]),
      );
    });
  });

  group('卡片配色', () {
    test('内置类型各有固定渐变', () {
      // 默认是实验室配色：7 种类型的上部都是同一块浅灰，
      // 靠大色块色（accent/下档）区分。
      final a = gradientForType('id_card');
      final b = gradientForType('passport');
      expect(a.accent, isNot(b.accent));
      expect(a.bottom, isNot(b.bottom));
    });

    test('自定义类型配色稳定', () {
      final first = gradientForCustomType('my-custom-id');
      final second = gradientForCustomType('my-custom-id');
      expect(first.top, second.top);
      expect(first.bottom, second.bottom);
    });
  });
}

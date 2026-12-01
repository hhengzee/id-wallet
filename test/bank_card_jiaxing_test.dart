import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/parser_registry.dart';
import 'package:id_wallet/services/ocr/type_detector.dart';
import 'package:id_wallet/services/ocr/validators.dart';

/// 测试用识别行（置信度 0.9）。
List<OcrLine> lines(List<String> texts) =>
    texts.map((t) => OcrLine(text: t, confidence: 0.9)).toList();

/// 按 Luhn 算一个测试卡号：前缀 + 一位校验位。
/// 生成的号码仅用于测试，与任何真实卡号无关。
String luhnValidNumber(String prefix) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('无法为前缀 $prefix 算出 Luhn 校验位');
}

/// 19 位银联测试卡号（62 开头，BIN 不在银行 BIN 表里，避免
/// 银行名被 BIN 认成别的行；按 4-4-4-4-3 分组写进模拟识别行）。
String testCardNumber19() => luhnValidNumber('622100123456789012');

String grouped(String digits) {
  final buf = StringBuffer();
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && i % 4 == 0) buf.write(' ');
    buf.write(digits[i]);
  }
  return buf.toString();
}

/// 嘉兴银行南湖卡（人民币借记卡）正面模拟识别行：按卡面印字顺序。
/// 卡面：嘉兴银行 / BANK OF JIAXING / 南湖卡 NAN HU CARD /
/// 人民币借记卡 / 浮雕卡号 / VALID THRU 01/27 / UnionPay 银联 /
/// ATM Debit Card。
List<String> jiaxingFront(String numberLine) => [
      '嘉兴银行',
      'BANK OF JIAXING',
      '南湖卡',
      'NAN HU CARD',
      '人民币借记卡 Valid on line only',
      numberLine,
      'VALID THRU 01/27',
      'UnionPay 银联',
      'ATM Debit Card',
    ];

void main() {
  group('嘉兴银行卡识别漏检', () {
    test('卡面文字齐全时：类型判成银行卡，银行名/卡类/卡号/有效期/卡组织都填上', () {
      final number = testCardNumber19();
      final texts = jiaxingFront(grouped(number));
      expect(detectDocumentType(texts), 'bank_card');
      final parsed = parseOcr('bank_card', lines(texts));
      expect(parsed.valueOf('bank_name'), '嘉兴银行');
      expect(parsed.valueOf('card_type'), '储蓄卡');
      expect(parsed.valueOf('card_number'), number);
      expect(parsed.valueOf('expiry_date'), '01/27');
      expect(parsed.valueOf('card_scheme'), '银联');
      // 卡面英文行（BANK OF JIAXING / NAN HU CARD）不是持卡人姓名。
      expect(parsed.valueOf('holder_name'), isNull);
    });

    test('浮雕卡号读坏时：银行名 + 强信号仍判银行卡，卡号留空不编造', () {
      // 银色浮雕数字常把 6 读成 b、2 读成 Z、9 读成 g；三处以上
      // 读错时纠错 + Luhn 也救不回来，卡号找不到——但“嘉兴银行”
      // + “借记卡”+ 银联 + DEBIT + 有效期已足够定类型，不能丢掉。
      final number = testCardNumber19();
      final broken = grouped(number)
          .replaceFirst('6', 'b')
          .replaceFirst('2', 'Z')
          .replaceFirst('9', 'g');
      final texts = jiaxingFront(broken);
      expect(detectDocumentType(texts), 'bank_card');
      final parsed = parseOcr('bank_card', lines(texts));
      expect(parsed.valueOf('bank_name'), '嘉兴银行');
      expect(parsed.valueOf('card_type'), '储蓄卡');
      expect(parsed.valueOf('card_number'), isNull);
      expect(parsed.valueOf('expiry_date'), '01/27');
      expect(parsed.valueOf('card_scheme'), '银联');
      expect(parsed.valueOf('holder_name'), isNull);
    });

    test('银行名不在表里时：卡号 + 借记卡信号仍判银行卡，银行名留空', () {
      final number = testCardNumber19();
      final texts = [
        '人民币借记卡',
        'UnionPay',
        'VALID THRU 01/27',
        grouped(number),
        'ATM Debit Card',
      ];
      expect(detectDocumentType(texts), 'bank_card');
      final parsed = parseOcr('bank_card', lines(texts));
      expect(parsed.valueOf('bank_name'), isNull);
      expect(parsed.valueOf('card_type'), '储蓄卡');
      expect(parsed.valueOf('card_number'), number);
      expect(parsed.valueOf('card_scheme'), '银联');
      expect(parsed.valueOf('expiry_date'), '01/27');
    });

    test('只有银行名时仍无法判断（不把单一名词当成卡）', () {
      expect(detectDocumentType(['嘉兴银行']), isNull);
    });
  });
}

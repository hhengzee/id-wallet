import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/text_utils.dart';
import 'package:id_wallet/services/ocr/validators.dart';

/// 银行卡号置信度感知纠错（第 2 项）测试。
///
/// 规则：Vision 只给行级置信度（没有逐字置信度），“没把握的字”按行
/// 判断——置信度 < 0.6 的行才允许最激进的纠错（纠 4 个、单位数字翻转），
/// 且须同时过 Luhn 与已知 BIN；高置信度行保持原有预算（无上下文 2 个、
/// 有强上下文 3 个），不放宽。
///
/// 测试卡号一律按 Luhn 现算（通用测试号段，与任何真实卡号无关）。

List<OcrLine> lines(List<String> texts, {double confidence = 0.9}) =>
    texts.map((t) => OcrLine(text: t, confidence: confidence)).toList();

/// 给 15 位前缀补一位 Luhn 校验位，拼成 16 位有效测试卡号。
String withCheckDigit(String first15) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$first15$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('no Luhn check digit for $first15');
}

String _grouped(String number) =>
    '${number.substring(0, 4)} ${number.substring(4, 8)} '
    '${number.substring(8, 12)} ${number.substring(12, 16)}';

/// Visa 测试号（现算）与第 6 位读错的版本（1 被读成 8）。
final _visaBase = withCheckDigit('411111111111111');
final _visaCorrupted =
    '${_visaBase.substring(0, 5)}8${_visaBase.substring(6)}';

void main() {
  group('低置信度行纠 4 个（须同时过 Luhn 与已知 BIN）', () {
    test('4 处误读在低置信度行上被救回', () {
      // Visa 测试号（现算），末 4 位被读成 llll（4 处误读）。
      final best = pickBestBankCardNumber([
        lines(['${_grouped(_visaBase).substring(0, 14)} llll'], confidence: 0.5),
      ]);
      expect(best?.value, _visaBase);
    });

    test('同一串在高置信度行上不救（只纠没把握的字）', () {
      final best = pickBestBankCardNumber([
        lines(['${_grouped(_visaBase).substring(0, 14)} llll'], confidence: 0.9),
      ]);
      expect(best, isNull);
    });

    test('4 处误读但 BIN 未知时不救', () {
      // 61 开头：卡组织未知。先算出一个过 Luhn 的 61 测试号，
      // 再把末 4 位换成 llll。
      final base = withCheckDigit('611111111111111');
      expect(hasKnownCardBin(base), isFalse);
      final corrupted = '${base.substring(0, 12)}llll';
      final best = pickBestBankCardNumber([
        lines([corrupted], confidence: 0.5),
      ]);
      expect(best, isNull);
    });

    test('断成两行的片段共 4 处误读，低置信度时拼回', () {
      final best = pickBestBankCardNumber([
        lines(['${_visaBase.substring(0, 4)} llll', '${_visaBase.substring(4, 8)} ${_visaBase.substring(8, 12)}'], confidence: 0.5),
      ]);
      expect(best?.value, _visaBase);
    });
  });

  group('数字读成另一位数字时不猜（留给多路试认）', () {
    test('一位数字读错时不逐位翻猜', () {
      // 测试号的第 6 位 1 被读成 8，Luhn 不过。
      // 逐位试翻会造出多个同样过 Luhn 与 BIN 的候选、无法判定真值，
      // 所以不翻猜：第 1 路原样返回读错的串（界面标橙请核对），
      // 而不是凭空翻出一个“正确”的号。
      final corrupted = _visaCorrupted;
      expect(luhnCheck(corrupted), isFalse);
      final best = pickBestBankCardNumber([
        lines([corrupted], confidence: 0.5),
      ]);
      expect(best?.value, corrupted);
    });

    test('另一路试认读对时汇总取读对的一路', () {
      final corrupted = _visaCorrupted;
      final best = pickBestBankCardNumber([
        lines([corrupted], confidence: 0.5),
        lines([_visaBase], confidence: 0.9),
      ]);
      expect(best?.value, _visaBase);
    });
  });
}

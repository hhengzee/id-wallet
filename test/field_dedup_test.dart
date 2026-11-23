import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/services/ocr/field_dedup.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/parser_registry.dart';
import 'package:id_wallet/services/photo_service.dart';

void main() {
  group('展示去重（第 6 条反馈）', () {
    test('类型号码字段与核心号码重复时去掉', () {
      final rows = dedupeDisplayFields(
        [
          (key: 'name', label: '姓名', value: '张三'),
          (key: 'id_number', label: '身份证号', value: '110101199001011237'),
        ],
        typeKey: 'id_card',
        coreNumber: '110101199001011237',
      );
      expect(rows.map((r) => r.key).toList(), ['name']);
    });

    test('比较时忽略空格与大小写', () {
      final rows = dedupeDisplayFields(
        [
          (key: 'passport_number', label: '护照号码', value: 'e12345678'),
        ],
        typeKey: 'passport',
        coreNumber: 'E123 45678',
      );
      expect(rows, isEmpty);
    });

    test('通用号码与具体号码值相同时只留具体的', () {
      final rows = dedupeDisplayFields(
        [
          (key: 'number', label: '号码', value: '110101199001011237'),
          (key: 'id_number', label: '身份证号', value: '110101199001011237'),
        ],
        typeKey: 'id_card',
      );
      expect(rows.map((r) => r.key).toList(), ['id_number']);
    });

    test('值不同时都保留', () {
      final rows = dedupeDisplayFields(
        [
          (key: 'id_number', label: '身份证号', value: '110101199001011237'),
          (key: 'card_number', label: '卡号', value: '6222021234567894'),
        ],
        typeKey: 'id_card',
        coreNumber: '110101199001011237',
      );
      // id_number 与核心号码重复被去掉，卡号保留。
      expect(rows.map((r) => r.key).toList(), ['card_number']);
    });

    test('核心号码为空时不去重', () {
      final rows = dedupeDisplayFields(
        [
          (key: 'id_number', label: '身份证号', value: '110101199001011237'),
        ],
        typeKey: 'id_card',
        coreNumber: '',
      );
      expect(rows.length, 1);
    });

    test('非号码字段值相同不去重', () {
      final rows = dedupeDisplayFields(
        [
          (key: 'name', label: '姓名', value: '张三'),
          (key: 'holder_name', label: '户主姓名', value: '张三'),
        ],
        typeKey: 'household',
      );
      expect(rows.length, 2);
    });
  });

  group('解析层合并去重', () {
    test('mergeParsed 去掉与 id_number 重复的通用号码', () {
      const a = ParsedDocument(
        typeKey: 'id_card',
        fields: [
          ParsedField(
              key: 'id_number', label: '身份证号', value: '110101199001011237'),
        ],
        rawText: '',
      );
      const b = ParsedDocument(
        typeKey: 'id_card',
        fields: [
          ParsedField(key: 'number', label: '号码', value: '110101199001011237'),
        ],
        rawText: '',
      );
      final merged = mergeParsed(a, b);
      expect(merged.valueOf('number'), isNull);
      expect(merged.valueOf('id_number'), '110101199001011237');
    });
  });

  group('按证件类型的照片上限（第 3 条反馈）', () {
    test('身份证/护照/驾驶证/银行卡/社保卡各 2 张', () {
      expect(maxPhotosForType('id_card'), 2);
      expect(maxPhotosForType('passport'), 2);
      expect(maxPhotosForType('driver_license'), 2);
      expect(maxPhotosForType('bank_card'), 2);
      expect(maxPhotosForType('social_security'), 2);
    });

    test('户口本与自定义类型 10 张', () {
      expect(maxPhotosForType('household'), 10);
      expect(maxPhotosForType('some_custom_type'), 10);
    });

    test('照片标注按序号：正面/反面/照片 N', () {
      expect(photoLabelForIndex(0), '正面');
      expect(photoLabelForIndex(1), '反面');
      expect(photoLabelForIndex(2), '照片 3');
      expect(photoLabelForIndex(9), '照片 10');
    });
  });
}

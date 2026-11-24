import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/services/ocr/ocr_models.dart';
import 'package:id_wallet/services/ocr/parser_registry.dart';
import 'package:id_wallet/services/ocr/parsers/bank_card_parser.dart';
import 'package:id_wallet/services/ocr/text_utils.dart';
import 'package:id_wallet/services/ocr/type_detector.dart';
import 'package:id_wallet/services/ocr/validators.dart';

/// 测试用识别行（置信度 0.9，除非特别指定）。
List<OcrLine> lines(List<String> texts, {double confidence = 0.9}) =>
    texts.map((t) => OcrLine(text: t, confidence: confidence)).toList();

void main() {
  group('身份证号校验（GB11643）', () {
    test('合法 18 位通过', () {
      expect(validateIdNumber('110101199001011237'), isNull);
    });

    test('校验码错误被发现', () {
      expect(validateIdNumber('110101199001011234'), '校验码不正确');
    });

    test('长度错误', () {
      expect(validateIdNumber('11010119900101123'), '长度应为 15 或 18 位');
      expect(validateIdNumber('1101011990010112378'), '长度应为 15 或 18 位');
    });

    test('非法字符', () {
      expect(validateIdNumber('11010119900101123A'), '末位应为数字或 X');
      expect(validateIdNumber('1101011990010112X7'), '含有非法字符');
    });

    test('出生日期无效', () {
      // 1990 年 13 月 40 日。
      expect(validateIdNumber('110101199013401237'), '出生日期无效');
    });

    test('15 位老证通过', () {
      expect(validateIdNumber('110101900101123'), isNull);
    });

    test('从号码取出生日期与性别', () {
      expect(birthDateFromIdNumber('110101199001011237'),
          DateTime(1990, 1, 1));
      expect(genderFromIdNumber('110101199001011237'), '男');
      // 第 17 位为偶数 -> 女。
      expect(genderFromIdNumber('110101199001012242'), '女');
    });
  });

  group('银行卡 Luhn 校验', () {
    test('合法卡号通过', () {
      expect(validateBankCardNumber('6222021234567894'), isNull);
    });

    test('Luhn 不通过', () {
      expect(validateBankCardNumber('6222021234567890'), '卡号校验未通过（Luhn）');
    });

    test('长度：只接受 16、18、19 位（第 5c 条）', () {
      // 以下均为按 Luhn 算出的通用假卡号，与任何真实卡号无关。
      expect(validateBankCardNumber('6225880123456783'), isNull);
      expect(validateBankCardNumber('622588012345678904'), isNull);
      expect(validateBankCardNumber('6225880123456789017'), isNull);
      expect(validateBankCardNumber('62258801234567890'),
          '卡号应为 16、18 或 19 位');
      expect(validateBankCardNumber('123456789012'), '卡号应为 16、18 或 19 位');
      expect(validateBankCardNumber('6222 0212 3456 7894'), isNull);
    });

    test('BIN 识别银行', () {
      expect(bankNameFromBin('6222021234567894'), '中国工商银行');
      expect(bankNameFromBin('6225881234567890'), '招商银行');
      expect(bankNameFromBin('9999991234567890'), isNull);
    });
  });

  group('日期与性别民族校验', () {
    test('2 月 30 日不存在', () {
      expect(validateDateText('2026年2月30日'), '日期不存在或格式非法');
      expect(validateDateText('2026-02-29'), '日期不存在或格式非法');
      expect(validateDateText('2024-02-29'), isNull); // 闰年
      expect(validateDateText('2026年13月1日'), '日期不存在或格式非法');
    });

    test('性别只能是男/女', () {
      expect(validateGender('男'), isNull);
      expect(validateGender('女'), isNull);
      expect(validateGender('未知'), '性别应为男或女');
    });

    test('民族校验', () {
      expect(validateEthnicity('汉'), isNull);
      expect(validateEthnicity('维吾尔'), isNull);
      expect(validateEthnicity(''), '民族为空');
      expect(validateEthnicity('汉1'), '民族应为汉字');
    });

    test('护照号码校验', () {
      expect(validatePassportNumber('E12345678'), isNull);
      expect(validatePassportNumber('12345678'), '护照号码应同时包含字母与数字');
      expect(validatePassportNumber('E123'), '护照号码应为 8~9 位');
    });

    test('有效期限校验', () {
      expect(validatePeriodText('2016.01.01-2026.01.01'), isNull);
      expect(validatePeriodText('长期'), isNull);
      expect(validatePeriodText('2026.01.01-2016.01.01'), '有效期起止颠倒');
      expect(validatePeriodText('2026年2月30日-2027年1月1日'),
          '有效期限中的日期不存在或格式非法');
      expect(periodEndFromText('2016.01.01-2026.01.01'),
          DateTime(2026, 1, 1));
      expect(periodEndFromText('长期'), isNull);
    });

    test('月/年校验', () {
      expect(validateMonthYearText('09/28'), isNull);
      expect(validateMonthYearText('13/28'), '月份应在 1~12 之间');
      expect(validateMonthYearText('2028年9月'), isNull);
      expect(parseMonthYearText('09/28'), DateTime(2028, 9, 30));
    });
  });

  group('身份证解析', () {
    test('正面 + 背面完整解析', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '姓名张三',
          '性别男',
          '民族汉',
          '出生1990年1月1日',
          '住址北京市东城区东华门大街1号',
          '公民身份号码110101199001011237',
          '签发机关北京市公安局东城分局',
          '有效期限2016.01.01-2026.01.01',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.valueOf('id_number'), '110101199001011237');
      expect(parsed.valueOf('gender'), '男');
      expect(parsed.valueOf('ethnicity'), '汉');
      expect(parsed.valueOf('birth_date'), '1990-01-01');
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
      expect(parsed.valueOf('authority'), '北京市公安局东城分局');
      expect(parsed.valueOf('valid_period'), '2016.01.01-2026.01.01');
      expect(parsed.fields.every((f) => f.issue == null), isTrue);
    });

    test('校验码错误标出', () {
      final parsed = parseOcr(
        'id_card',
        lines(['公民身份号码110101199001011234']),
      );
      expect(parsed.field('id_number')?.issue, '校验码不正确');
    });

    test('出生日期与号码不一致标出', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '出生1991年5月5日',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.field('birth_date')?.issue, '与身份证号内嵌日期不一致');
    });

    test('性别与号码奇偶不一致标出', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '性别女',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.field('gender')?.issue, '与身份证号第 17 位奇偶不一致');
    });

    test('识别不到的字段留空，不编造', () {
      final parsed = parseOcr('id_card', lines(['姓名张三']));
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.valueOf('id_number'), isNull);
      expect(parsed.rawText, contains('张三'));
    });

    test('低置信度字段也直接填入，不做区分标记', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张三'], confidence: 0.4),
      );
      // 识别结果直接填入字段，不再用“待确认”区分识别与手动输入；
      // 置信度只保留在数据里供正反面合并时取优。
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.field('name')?.confidence, 0.4);
      expect(parsed.field('name')?.issue, isNull);
    });
  });

  group('护照解析', () {
    test('个人信息页完整解析', () {
      final parsed = parseOcr(
        'passport',
        lines([
          '姓名王小明',
          'WANG XIAOMING',
          '护照号码E12345678',
          '性别女',
          '出生日期1988年3月5日',
          '出生地点北京',
          '签发地点北京',
          '签发日期2018年4月1日',
          '有效期至2028年3月31日',
        ]),
      );
      expect(parsed.valueOf('name'), '王小明');
      expect(parsed.valueOf('name_pinyin'), 'WANG XIAOMING');
      expect(parsed.valueOf('passport_number'), 'E12345678');
      expect(parsed.valueOf('gender'), '女');
      expect(parsed.valueOf('birth_date'), '1988-03-05');
      expect(parsed.valueOf('birth_place'), '北京');
      expect(parsed.valueOf('issue_place'), '北京');
      // 有效期限是一个字段：签发日期 — 有效期至。
      expect(parsed.valueOf('valid_period'), '2018年04月01日 — 2028年03月31日');
      expect(parsed.valueOf('issue_date'), isNull);
      expect(parsed.valueOf('expiry_date'), isNull);
      expect(parsed.fields.every((f) => f.issue == null), isTrue);
    });
  });

  group('驾驶证解析', () {
    test('主页完整解析，证号做身份证校验', () {
      final parsed = parseOcr(
        'driver_license',
        lines([
          '姓名张三',
          '证号110101199001011237',
          '性别男',
          '出生日期1990年1月1日',
          '住址北京市东城区东华门大街1号',
          '准驾车型C1',
          '初次领证日期2010年5月20日',
          '有效期限2016.05.20-2026.05.20',
          '签发机关北京市公安局公安交通管理局',
        ]),
      );
      expect(parsed.valueOf('license_number'), '110101199001011237');
      expect(parsed.valueOf('vehicle_class'), 'C1');
      expect(parsed.valueOf('first_issue_date'), '2010-05-20');
      expect(parsed.field('license_number')?.issue, isNull);
    });
  });

  group('银行卡解析', () {
    test('卡号 + BIN 银行 + 有效期', () {
      final parsed = parseOcr(
        'bank_card',
        lines([
          '中国工商银行',
          '6222 0212 3456 7894',
          'ZHANG SAN',
          '有效期 09/28',
        ]),
      );
      expect(parsed.valueOf('card_number'), '6222021234567894');
      expect(parsed.valueOf('bank_name'), '中国工商银行');
      expect(parsed.valueOf('holder_name'), 'ZHANG SAN');
      expect(parsed.valueOf('expiry_date'), '09/28');
      expect(parsed.field('card_number')?.issue, isNull);
    });

    test('无卡面文字时用 BIN 识别银行；BIN 对不上留空', () {
      final withBin = parseOcr(
        'bank_card',
        lines(['6222 0212 3456 7894']),
      );
      expect(withBin.valueOf('bank_name'), '中国工商银行');
      final unknownBin = parseOcr(
        'bank_card',
        lines(['9999 9999 9999 9999']),
      );
      expect(unknownBin.valueOf('bank_name'), isNull);
    });

    test('Luhn 不通过标出', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['6222 0212 3456 7890']),
      );
      expect(parsed.field('card_number')?.issue, '卡号校验未通过（Luhn）');
    });

    test('持卡人姓名不像名字时丢弃、不进字段（倒置误读的杂项，如“1”）', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', '6222 0212 3456 7894', '持卡人 1']),
      );
      expect(parsed.valueOf('holder_name'), isNull);
    });

    test('持卡人姓名是拼音时保留', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', '6222 0212 3456 7894', '持卡人 ZHANG SAN']),
      );
      expect(parsed.valueOf('holder_name'), 'ZHANG SAN');
    });
  });

  group('社保卡解析', () {
    test('姓名 + 社会保障号码 + 发卡日期 + 有效期', () {
      final parsed = parseOcr(
        'social_security',
        lines([
          '姓名张三',
          '社会保障号码110101199001011237',
          '发卡日期2020年1月10日',
          '有效期2020年01月至2030年01月',
          '发卡机构北京市社会保障卡服务中心',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.valueOf('social_number'), '110101199001011237');
      // 有效期限是一个字段：发卡日期 — 有效期（年月区间取截止月最后一天）。
      expect(parsed.valueOf('valid_period'), '2020年01月10日 — 2030年01月31日');
      expect(parsed.valueOf('issue_date'), isNull);
      expect(parsed.valueOf('expiry_date'), isNull);
      expect(parsed.field('social_number')?.issue, isNull);
    });
  });

  group('户口本解析', () {
    test('首页完整解析', () {
      final parsed = parseOcr(
        'household',
        lines([
          '户主姓名张大山',
          '户号123456789',
          '住址北京市朝阳区建国路1号',
          '签发机关北京市公安局朝阳分局',
          '签发日期2020年6月1日',
          '户别家庭户',
        ]),
      );
      expect(parsed.valueOf('holder_name'), '张大山');
      expect(parsed.valueOf('household_number'), '123456789');
      expect(parsed.valueOf('address'), '北京市朝阳区建国路1号');
      expect(parsed.valueOf('issue_date'), '2020-06-01');
      expect(parsed.valueOf('household_type'), '家庭户');
    });

    test('成员页提取姓名与关系', () {
      final parsed = parseOcr(
        'household',
        lines([
          '姓名张小山',
          '与户主关系之子',
        ]),
      );
      expect(parsed.valueOf('member_name'), '张小山');
      expect(parsed.valueOf('member_relation'), '之子');
    });
  });

  group('自定义类型通用解析', () {
    test('提取号码与日期，保留全文', () {
      final parsed = parseOcr(
        'custom_type_id',
        lines([
          '姓名张三',
          '编号 987654321',
          '2020年1月1日',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.valueOf('number'), '987654321');
      expect(parsed.valueOf('date'), '2020-01-01');
      expect(parsed.rawText, contains('编号'));
      expect(parsed.segments.length, 3);
    });
  });

  group('正反面合并与映射', () {
    test('mergeParsed 按置信度取优、字段取并集', () {
      final front = parseOcr(
        'id_card',
        lines(['姓名张三', '公民身份号码110101199001011237']),
      );
      final back = parseOcr(
        'id_card',
        lines(
          ['签发机关北京市公安局东城分局', '有效期限2016.01.01-2026.01.01'],
          confidence: 0.5,
        ),
      );
      final merged = mergeParsed(front, back);
      expect(merged.valueOf('name'), '张三');
      expect(merged.valueOf('authority'), '北京市公安局东城分局');
      expect(merged.valueOf('valid_period'), '2016.01.01-2026.01.01');
      expect(merged.field('authority')?.confidence, 0.5);
    });

    test('applyParsedToRecord 映射号码与到期日', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'id_card',
        label: '身份证',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'id_card',
        lines([
          '姓名张三',
          '公民身份号码110101199001011237',
          '有效期限2016.01.01-2026.01.01',
        ]),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.number, '110101199001011237');
      expect(applied.expiryDate, DateTime(2026, 1, 1));
      expect(applied.fields['name'], '张三');
      expect(applied.ocrText, contains('张三'));
    });

    test('applyParsedToRecord 不覆盖手动已填的值', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'bank_card',
        label: '银行卡',
        number: '6222021234567894',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'bank_card',
        lines(['6222 5888 8888 8888', '有效期 09/28']),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.number, '6222021234567894');
      expect(applied.expiryDate, DateTime(2028, 9, 30));
    });

    test('applyParsedToRecord 不再往 label 里填姓名（第 3 条修订）', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'id_card',
        label: '',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张三', '公民身份号码110101199001011237']),
      );
      final applied = applyParsedToRecord(doc, parsed);
      // label 原样透传（空就是空），姓名只进 fields，不再当证件名称。
      expect(applied.label, '');
      expect(applied.fields['name'], '张三');
    });

    test('applyParsedToRecord 已有名称时不被识别姓名覆盖', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'id_card',
        label: '我的身份证',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr('id_card', lines(['姓名张三']));
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.label, '我的身份证');
    });

    test('applyParsedToRecord 有效期限起日作为签发日期', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'passport',
        label: '',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'passport',
        lines(['姓名王小明', '签发日期2018年4月1日', '有效期至2028年3月31日']),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.label, '');
      expect(applied.issueDate, DateTime(2018, 4, 1));
      expect(applied.expiryDate, DateTime(2028, 3, 31));
    });

    test('applyParsedToRecord 银行卡持卡人姓名只进 fields，不当 label', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'bank_card',
        label: '',
        createdAt: now,
        updatedAt: now,
      );
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', '6222 0212 3456 7894', 'ZHANG SAN']),
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.label, '');
      expect(applied.fields['holder_name'], 'ZHANG SAN');
    });

    test('applyParsedToRecord label 原样透传，不受解析字段影响', () {
      final now = DateTime.now();
      final doc = DocumentRecord(
        id: '1',
        typeId: 'bank_card',
        label: '',
        createdAt: now,
        updatedAt: now,
      );
      // 直接构造带 issue 的 holder_name 字段：label 仍原样透传，
      // 字段本身照常进 fields（校验问题由界面标橙，用户核对）。
      const parsed = ParsedDocument(
        typeKey: 'bank_card',
        fields: [
          ParsedField(key: 'card_number', label: '卡号', value: '6222021234567894'),
          ParsedField(
            key: 'holder_name',
            label: '持卡人姓名',
            value: '1',
            issue: '姓名格式不正确',
          ),
        ],
        rawText: '',
      );
      final applied = applyParsedToRecord(doc, parsed);
      expect(applied.label, '');
      expect(applied.fields['holder_name'], '1');
    });
  });

  group('有效期限（一个字段）', () {
    test('只认出一边也算有效，不算事实性错误', () {
      expect(validatePeriodText('2028年03月31日'), isNull);
      expect(validatePeriodText('2018年04月01日 — '), isNull);
      expect(validatePeriodText('长期'), isNull);
      expect(validatePeriodText('2018年04月01日 — 长期'), isNull);
    });

    test('起止颠倒与非法日期仍标出', () {
      expect(validatePeriodText('2028年03月31日 — 2018年04月01日'),
          '有效期起止颠倒');
      expect(validatePeriodText('2018年13月01日 — 2028年03月31日'),
          '有效期限中的日期不存在或格式非法');
    });

    test('formatPeriodText 按缺边情况序列化', () {
      expect(
        formatPeriodText(DateTime(2018, 4, 1), DateTime(2028, 3, 31)),
        '2018年04月01日 — 2028年03月31日',
      );
      expect(
        formatPeriodText(DateTime(2018, 4, 1), null),
        '2018年04月01日 —',
      );
      expect(
        formatPeriodText(null, DateTime(2028, 3, 31)),
        '2028年03月31日',
      );
      expect(formatPeriodText(null, null), '');
    });

    test('护照只认出签发日期时期限只含起始', () {
      final parsed = parseOcr(
        'passport',
        lines(['姓名王小明', '签发日期2018年4月1日']),
      );
      expect(parsed.valueOf('valid_period'), '2018年04月01日 —');
      expect(parsed.field('valid_period')?.issue, isNull);
    });
  });

  group('智能填入去脏数据', () {
    test('签发机关重复前缀被剥离', () {
      final parsed = parseOcr(
        'id_card',
        lines(['签发机关：签发机关北京市公安局东城分局']),
      );
      expect(parsed.valueOf('authority'), '北京市公安局东城分局');
    });

    test('姓名含乱码字符时乱码被去掉', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张�三']),
      );
      expect(parsed.valueOf('name'), '张三');
      expect(parsed.field('name')?.issue, isNull);
    });
  });

  group('日期跨行识别', () {
    test('出生日期拆成两行能拼回', () {
      final parsed = parseOcr(
        'id_card',
        lines(['出生1990年5月', '12日']),
      );
      expect(parsed.valueOf('birth_date'), '1990-05-12');
    });

    test('带空格的日期能解析', () {
      final parsed = parseOcr(
        'id_card',
        lines(['出生 1990 年 5 月 12 日']),
      );
      expect(parsed.valueOf('birth_date'), '1990-05-12');
    });

    test('有效期限拆成两行能拼回，格式保持原样', () {
      final parsed = parseOcr(
        'id_card',
        lines(['有效期限2016.01.01-', '2026.01.01']),
      );
      expect(parsed.valueOf('valid_period'), '2016.01.01-2026.01.01');
    });
  });

  group('地址跨行识别', () {
    test('住址拆成两行拼成完整地址', () {
      final parsed = parseOcr(
        'id_card',
        lines(['住址北京市东城区东华门', '大街1号']),
      );
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
    });

    test('下一行是公民身份号码时不被误拼', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '住址北京市东城区东华门',
          '大街1号',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
      expect(parsed.valueOf('id_number'), '110101199001011237');
    });

    test('住址后紧跟字段标签行时不续拼', () {
      final parsed = parseOcr(
        'id_card',
        lines(['住址北京市', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('address'), '北京市');
    });
  });

  group('证件类型自动识别', () {
    test('身份证', () {
      expect(
        detectDocumentType([
          '姓名张三',
          '性别男',
          '民族汉',
          '出生1990年1月1日',
          '住址北京市东城区东华门大街1号',
          '公民身份号码110101199001011237',
          '签发机关北京市公安局东城分局',
          '有效期限2016.01.01-2026.01.01',
        ]),
        'id_card',
      );
    });

    test('护照', () {
      expect(
        detectDocumentType([
          '姓名王小明',
          'WANG XIAOMING',
          '护照号码E12345678',
          '性别女',
          '出生日期1988年3月5日',
          '出生地点北京',
          '签发地点北京',
          '签发日期2018年4月1日',
          '有效期至2028年3月31日',
        ]),
        'passport',
      );
    });

    test('驾驶证', () {
      expect(
        detectDocumentType([
          '姓名张三',
          '证号110101199001011237',
          '性别男',
          '出生日期1990年1月1日',
          '住址北京市东城区东华门大街1号',
          '准驾车型C1',
          '初次领证日期2010年5月20日',
          '有效期限2016.05.20-2026.05.20',
          '签发机关北京市公安局公安交通管理局',
        ]),
        'driver_license',
      );
    });

    test('银行卡', () {
      expect(
        detectDocumentType([
          '中国工商银行',
          '6222 0212 3456 7894',
          'ZHANG SAN',
          '有效期 09/28',
        ]),
        'bank_card',
      );
    });

    test('社保卡', () {
      expect(
        detectDocumentType([
          '姓名张三',
          '社会保障号码110101199001011237',
          '发卡日期2020年1月10日',
          '有效期2020年01月至2030年01月',
          '发卡机构北京市社会保障卡服务中心',
        ]),
        'social_security',
      );
    });

    test('户口本', () {
      expect(
        detectDocumentType([
          '户主姓名张大山',
          '户号123456789',
          '住址北京市朝阳区建国路1号',
          '签发机关北京市公安局朝阳分局',
          '签发日期2020年6月1日',
          '户别家庭户',
        ]),
        'household',
      );
    });

    test('模糊输入无法判断返回 null', () {
      expect(detectDocumentType(['姓名张三']), isNull);
      expect(detectDocumentType([]), isNull);
    });
  });

  group('姓名多层兜底（第 2 条反馈）', () {
    OcrLine boxLine(String text, double x, double y, double w, double h) =>
        OcrLine(text: text, confidence: 0.9, x: x, y: y, width: w, height: h);

    test('标签独占一行、名字在下一行', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '姓名',
          '张三',
          '性别男',
          '民族汉',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('名字独占一行、没有姓名标签', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '张三',
          '性别男',
          '民族汉',
          '出生1990年1月1日',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('名字中间带空格', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张 三', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('标签与名字之间插空格', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓 名 张 三', '性别男', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('名字后紧跟下一字段标签时截断', () {
      final parsed = parseOcr(
        'id_card',
        lines(['姓名张三性别男', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('包围盒：名字在标签同行右侧', () {
      final parsed = parseOcr(
        'id_card',
        [
          boxLine('姓名', 0.1, 0.8, 0.1, 0.05),
          boxLine('性别男', 0.1, 0.7, 0.1, 0.05),
          boxLine('民族汉', 0.3, 0.7, 0.1, 0.05),
          boxLine('张三', 0.25, 0.8, 0.1, 0.05),
          boxLine('公民身份号码110101199001011237', 0.1, 0.5, 0.6, 0.05),
        ],
      );
      expect(parsed.valueOf('name'), '张三');
    });

    test('没有姓名时不编造', () {
      final parsed = parseOcr(
        'id_card',
        lines(['性别男', '民族汉', '公民身份号码110101199001011237']),
      );
      expect(parsed.valueOf('name'), isNull);
    });
  });

  group('地址无空格（第 2 条反馈）', () {
    test('行内空格全部去掉', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '姓名张三',
          '住址北京市 东城区 东华门 大街1号',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
    });

    test('跨行拼接时空格全部去掉', () {
      final parsed = parseOcr(
        'id_card',
        lines([
          '住址北京市 东城区',
          '东华门 大街 1 号',
          '公民身份号码110101199001011237',
        ]),
      );
      expect(parsed.valueOf('address'), '北京市东城区东华门大街1号');
    });
  });

  group('银行卡多路汇总选号（第 5b 条）', () {
    // 以下均为按 Luhn 算出的通用假卡号，与任何真实卡号无关。
    // 19 位 BIN+Luhn 双过：6225880123456789017
    // 19 位仅 Luhn 通过（61 开头，BIN 未知）：6111111111111111118
    // 19 位 BIN 已知但 Luhn 不通过：622588012345678902
    test('BIN+Luhn 双过者胜过仅 Luhn 通过的候选', () {
      final best = pickBestBankCardNumber([
        lines(['6111111111111111118'], confidence: 0.9),
        lines(['6225880123456789017'], confidence: 0.6),
      ]);
      expect(best?.value, '6225880123456789017');
    });

    test('仅 Luhn 通过胜过 BIN 已知但 Luhn 不过的候选', () {
      final best = pickBestBankCardNumber([
        lines(['622588012345678902'], confidence: 0.9),
        lines(['6111111111111111118'], confidence: 0.6),
      ]);
      expect(best?.value, '6111111111111111118');
    });

    test('17 位等非 16/18/19 位数字串不算卡号', () {
      final best = pickBestBankCardNumber([
        lines(['62258801234567890'], confidence: 0.9),
      ]);
      expect(best, isNull);
    });

    test('解析时汇总各路试认行选号，不只取最好的一路', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', '6111111111111111118']),
        extraAttempts: [
          lines(['6225880123456789017'], confidence: 0.6),
        ],
      );
      expect(parsed.valueOf('card_number'), '6225880123456789017');
      expect(parsed.field('card_number')?.issue, isNull);
    });
  });

  group('银行卡名与持卡人（第 3 条修订前置修复）', () {
    test('招商银行不加“中国”前缀', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['招商银行', '6225880123456783', 'ZHANG SAN']),
      );
      expect(parsed.valueOf('bank_name'), '招商银行');
    });

    test('中国银行不拼成“中国中国银行”', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国银行', '6216600123456789', 'ZHANG SAN']),
      );
      expect(parsed.valueOf('bank_name'), '中国银行');
    });

    test('银行英文缩写不当持卡人姓名', () {
      final parsed = parseOcr(
        'bank_card',
        lines(['中国工商银行', '6222021234567894', 'ICBC']),
      );
      expect(parsed.valueOf('holder_name'), isNull);
      expect(parsed.valueOf('bank_name'), '中国工商银行');
    });
  });

  group('合并后按最终值重算校验（第 5a 条）', () {
    test('旧候选串的 Luhn issue 不带到合并后的正确号码上', () {
      final stale = parseOcr(
        'bank_card',
        lines(['6222021234567890']),
      );
      expect(stale.field('card_number')?.issue, '卡号校验未通过（Luhn）');
      final fixed = parseOcr(
        'bank_card',
        lines(['6222021234567894'], confidence: 0.95),
      );
      final merged = mergeParsed(stale, fixed);
      expect(merged.valueOf('card_number'), '6222021234567894');
      expect(merged.field('card_number')?.issue, isNull);
    });

    test('合并后仍不通过的号码保留 issue', () {
      final a = parseOcr(
        'bank_card',
        lines(['6222021234567890']),
      );
      final b = parseOcr(
        'bank_card',
        lines(['6222021234567890']),
      );
      final merged = mergeParsed(a, b);
      expect(merged.field('card_number')?.issue, '卡号校验未通过（Luhn）');
    });
  });

  group('证件类型自动识别：银行卡弱信号（第 2 条）', () {
    test('银行名 + 长数字串（Luhn 不过）+ VALID THRU 即判银行卡', () {
      expect(
        detectDocumentType([
          '中国工商银行',
          '622588012345678902',
          'VALID THRU 09/28',
        ]),
        'bank_card',
      );
    });

    test('只有银行名不够判银行卡', () {
      expect(detectDocumentType(['中国工商银行']), isNull);
    });
  });
}

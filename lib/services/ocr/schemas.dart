import 'ocr_models.dart';

/// 各证件类型的结构化字段定义（展示顺序 = 解析顺序）、拍摄提示，
/// 以及解析字段到核心记录字段（号码 / 签发日期 / 有效期至）的映射。

/// 证件类型 -> 字段定义。
const Map<String, List<FieldDef>> documentFieldSchemas = {
  'id_card': [
    FieldDef(key: 'name', label: '姓名'),
    FieldDef(key: 'id_number', label: '身份证号', kind: FieldKind.number),
    FieldDef(key: 'gender', label: '性别'),
    FieldDef(key: 'ethnicity', label: '民族'),
    FieldDef(key: 'birth_date', label: '出生', kind: FieldKind.date),
    FieldDef(key: 'address', label: '住址'),
    FieldDef(key: 'authority', label: '签发机关'),
    FieldDef(key: 'valid_period', label: '有效期限', kind: FieldKind.period),
  ],
  'passport': [
    FieldDef(key: 'name', label: '姓名'),
    FieldDef(key: 'name_pinyin', label: '姓名拼音'),
    FieldDef(key: 'passport_number', label: '护照号码', kind: FieldKind.number),
    FieldDef(key: 'gender', label: '性别'),
    FieldDef(key: 'birth_date', label: '出生日期', kind: FieldKind.date),
    FieldDef(key: 'birth_place', label: '出生地点'),
    FieldDef(key: 'issue_place', label: '签发地点'),
    // 有效期限是一个字段（起止两个日期），不拆成“签发日期”和“有效期至”。
    FieldDef(key: 'valid_period', label: '有效期限', kind: FieldKind.period),
  ],
  'driver_license': [
    FieldDef(key: 'name', label: '姓名'),
    FieldDef(key: 'license_number', label: '证号', kind: FieldKind.number),
    FieldDef(key: 'gender', label: '性别'),
    FieldDef(key: 'birth_date', label: '出生日期', kind: FieldKind.date),
    FieldDef(key: 'address', label: '住址'),
    FieldDef(key: 'vehicle_class', label: '准驾车型'),
    FieldDef(key: 'first_issue_date', label: '初次领证日期', kind: FieldKind.date),
    FieldDef(key: 'valid_period', label: '有效期限', kind: FieldKind.period),
    FieldDef(key: 'authority', label: '签发机关'),
  ],
  'bank_card': [
    FieldDef(key: 'bank_name', label: '发卡银行'),
    FieldDef(key: 'card_number', label: '卡号', kind: FieldKind.number),
    FieldDef(key: 'holder_name', label: '持卡人姓名'),
    FieldDef(key: 'expiry_date', label: '有效期', kind: FieldKind.monthYear),
  ],
  'social_security': [
    FieldDef(key: 'name', label: '姓名'),
    FieldDef(key: 'social_number', label: '社会保障号码', kind: FieldKind.number),
    // 有效期限是一个字段（发卡日期—有效期），不拆成两个日期字段。
    FieldDef(key: 'valid_period', label: '有效期限', kind: FieldKind.period),
    FieldDef(key: 'authority', label: '发卡机构'),
  ],
  'household': [
    FieldDef(key: 'holder_name', label: '户主姓名'),
    FieldDef(key: 'household_number', label: '户号', kind: FieldKind.number),
    FieldDef(key: 'address', label: '住址'),
    FieldDef(key: 'authority', label: '签发机关'),
    FieldDef(key: 'issue_date', label: '签发日期', kind: FieldKind.date),
    FieldDef(key: 'household_type', label: '户别'),
    FieldDef(key: 'member_name', label: '成员姓名'),
    FieldDef(key: 'member_relation', label: '与户主关系'),
  ],
};

/// 自定义类型：通用字段。
const List<FieldDef> genericFieldSchema = [
  FieldDef(key: 'name', label: '姓名'),
  FieldDef(key: 'number', label: '号码', kind: FieldKind.number),
  FieldDef(key: 'date', label: '日期', kind: FieldKind.date),
];

/// 证件类型 -> 拍摄提示。
const Map<String, String> shootingTips = {
  'id_card': '请拍身份证正面（人像面）或反面（国徽面），正反面可分开识别',
  'passport': '请拍护照个人信息页，保持文字清晰',
  'driver_license': '请拍驾驶证主页（正页）或副页，正反面可分开识别',
  'bank_card': '请拍卡号面，保持卡号清晰',
  'social_security': '请拍社保卡正面（带照片与号码的一面）',
  'household': '请拍户口本首页或成员内页，可分开识别',
};

const String defaultShootingTip = '请拍证件信息面，保持文字清晰、光线充足';

String shootingTipFor(String typeKey) =>
    shootingTips[typeKey] ?? defaultShootingTip;

/// 解析出的号码字段（按类型）映射到记录的 number。
const Map<String, String> numberFieldByType = {
  'id_card': 'id_number',
  'passport': 'passport_number',
  'driver_license': 'license_number',
  'bank_card': 'card_number',
  'social_security': 'social_number',
  'household': 'household_number',
};

/// 解析出的签发日期字段（按类型）映射到记录的 issueDate。
/// 只有户口本用单独的签发日期字段；其余类型的有效期限起日
/// 从 valid_period 字段的起始日期取（见 applyParsedToRecord）。
const Map<String, String> issueDateFieldByType = {
  'household': 'issue_date',
};

/// 解析出的有效期字段（按类型）映射到记录的 expiryDate。
/// 有效期限类字段取截止日期；银行卡月/年取该月最后一天。
const Map<String, String> expiryFieldByType = {
  'id_card': 'valid_period',
  'passport': 'valid_period',
  'driver_license': 'valid_period',
  'bank_card': 'expiry_date',
  'social_security': 'valid_period',
};

/// 各类型用于排序的“主姓名”字段键：合并后的字段列表按重要程度排，
/// 姓名放最前面（第 7 条补充）。身份证/护照/驾驶证/社保卡是 `name`，
/// 银行卡是 `holder_name`（持卡人姓名），户口本是 `holder_name`
/// （户主姓名）。
const Map<String, String> primaryNameFieldByType = {
  'id_card': 'name',
  'passport': 'name',
  'driver_license': 'name',
  'bank_card': 'holder_name',
  'social_security': 'name',
  'household': 'holder_name',
};

/// 核心记录字段已覆盖的结构化字段键（详情/首页的结构化字段列表
/// 与编辑页的结构化字段列表都不再重复展示这些键）：
/// 号码、签发日期、有效期（有效期限）都已由核心行展示。
Set<String> coreCoveredFieldKeys(String typeKey) {
  return {
    if (numberFieldByType[typeKey] != null) numberFieldByType[typeKey]!,
    if (issueDateFieldByType[typeKey] != null)
      issueDateFieldByType[typeKey]!,
    if (expiryFieldByType[typeKey] != null) expiryFieldByType[typeKey]!,
  };
}

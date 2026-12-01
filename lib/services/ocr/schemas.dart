import 'ocr_models.dart';
import 'validators.dart';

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
  // 第 8 条：银行卡字段顺序——持卡人姓名 → 卡类 → 卡号 → 卡组织 →
  // 发卡银行 → 开户行 → 有效期 → 安全码。展示顺序 = 解析顺序：
  // 展开面板/详情页/编辑页都按它展示（姓名、证件号码、有效期限三行
  // 是全类型通用的置顶约定，见 _ExpandedInfo；其余字段按此顺序）。
  'bank_card': [
    FieldDef(key: 'holder_name', label: '持卡人姓名'),
    // 第 3 条：卡类（只看卡面借记/贷记文字，BIN 分不出借记贷记；
    // 认不到留空手选）。第 8 条：移到持卡人姓名下面。
    FieldDef(key: 'card_type', label: '卡类', options: cardTypeOptions),
    FieldDef(key: 'card_number', label: '卡号', kind: FieldKind.number),
    // 第 1 条：卡组织（卡面标志文字或卡号 BIN 识别；认不到留空手选）。
    FieldDef(key: 'card_scheme', label: '卡组织', options: cardSchemeOptions),
    FieldDef(key: 'bank_name', label: '发卡银行'),
    // 第 8 条：开户行（卡面上没有，不做 OCR 识别，编辑页手动填写，
    // 留空不编造）。
    FieldDef(key: 'opening_branch', label: '开户行'),
    FieldDef(key: 'expiry_date', label: '有效期', kind: FieldKind.monthYear),
    // 第 2 条：安全码（卡片背面 CVV/CVC 下面的 3~4 位数字）；
    // 展示时按敏感字段打码（与证件号码同款眼睛切换）。
    FieldDef(key: 'security_code', label: '安全码', kind: FieldKind.number),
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
  // 第 7 条：保险。车牌只在车辆相关保险时出现（解析器按关键词判断，
  // 非车险不产出该字段；详情/展开面板只展示有值的字段，编辑页同样
  // 隐藏无值的车牌行，见 DocumentEditScreen._structuredFields）。
  'insurance': [
    FieldDef(key: 'policy_name', label: '保单名称'),
    // 保险单号：核心号码字段（接进 doc.number，见 numberFieldByType）。
    FieldDef(key: 'policy_number', label: '保险单号', kind: FieldKind.number),
    FieldDef(key: 'insurer', label: '保险方'),
    FieldDef(key: 'insured', label: '被保险方'),
    FieldDef(key: 'insurance_period', label: '保险期', kind: FieldKind.period),
    FieldDef(key: 'premium', label: '保险费'),
    FieldDef(key: 'plate_number', label: '车牌'),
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
  'insurance': '请拍保单首页或车辆信息页，也可上传 PDF 保单（每页转为图片识别）',
};

const String defaultShootingTip = '请拍证件信息面，保持文字清晰、光线充足';

/// 所有拍摄提示的通用后缀：浮雕字（银行卡号）和浅色印刷字最怕反光
/// 与斜拍，光线不均、卡没占满画面时识别率明显下降。
/// 统一追加到各类提示后面，添加照片弹窗与证件上传区都显示同一句。
const String shootingTipCommonSuffix = '光线均匀、避免反光，证件占满画面';

String shootingTipFor(String typeKey) =>
    '${shootingTips[typeKey] ?? defaultShootingTip}，$shootingTipCommonSuffix';

/// “复制信息”（第 11 条）：各类型只复制的重要字段键（按顺序）。
/// 号码类字段取核心记录号码（doc.number），期限类字段取格式化后的
/// 期限范围，其余取 fields 里的值；为空时跳过该行，不复制空行。
const Map<String, List<String>> keyCopyFieldKeysByType = {
  'id_card': ['name', 'id_number'],
  'bank_card': ['holder_name', 'card_number', 'opening_branch'],
  'passport': ['name', 'passport_number', 'valid_period'],
  'driver_license': ['name', 'license_number', 'vehicle_class'],
  'social_security': ['name', 'social_number', 'valid_period'],
  'household': ['holder_name', 'household_number', 'address'],
  'insurance': ['policy_name', 'insurer', 'insurance_period'],
};

/// 自定义类型的重要字段：姓名、号码、日期。
const List<String> keyCopyFieldKeysGeneric = ['name', 'number', 'date'];

/// 解析出的号码字段（按类型）映射到记录的 number。
const Map<String, String> numberFieldByType = {
  'id_card': 'id_number',
  'passport': 'passport_number',
  'driver_license': 'license_number',
  'bank_card': 'card_number',
  'social_security': 'social_number',
  'household': 'household_number',
  'insurance': 'policy_number',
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
  'insurance': 'insurance_period',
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
  'insurance': 'policy_name',
};

/// 某类型的“期限”字段键（kind == FieldKind.period 的字段），
/// 没有期限字段的类型返回 null。
/// 编辑页的三处 'valid_period' 硬编码（加载兜底、保存序列化、
/// 期限区段标题）与详情/展开面板的期限行都改走它，
/// 保险用 'insurance_period'，其余沿用 'valid_period'。
String? periodFieldKey(String typeKey) {
  final schema = documentFieldSchemas[typeKey];
  if (schema == null) return null;
  for (final d in schema) {
    if (d.kind == FieldKind.period) return d.key;
  }
  return null;
}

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

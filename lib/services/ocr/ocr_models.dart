// OCR 识别与结构化解析的数据模型。
//
// 识别本身由 iOS 端 Apple Vision 完成（平台通道），本文件只定义 Dart 层
// 流通的数据结构；解析与校验全部是纯 Dart，可单元测试。

/// Vision 返回的一行识别结果。
/// iOS 端同时返回归一化包围盒（x/y/width/height，原点在左下角），
/// 供解析层做“标签与值同行/相邻行”的位置兜底；无包围盒时为 0。
class OcrLine {
  const OcrLine({
    required this.text,
    required this.confidence,
    this.x = 0,
    this.y = 0,
    this.width = 0,
    this.height = 0,
    this.source = 'raw',
  });

  factory OcrLine.fromMap(Map<String, dynamic> map) => OcrLine(
        text: map['text'] as String? ?? '',
        confidence: (map['confidence'] as num?)?.toDouble() ?? 0,
        x: (map['x'] as num?)?.toDouble() ?? 0,
        y: (map['y'] as num?)?.toDouble() ?? 0,
        width: (map['width'] as num?)?.toDouble() ?? 0,
        height: (map['height'] as num?)?.toDouble() ?? 0,
      );

  final String text;

  /// Vision 给出的行置信度（0~1）。
  final double confidence;

  /// 归一化包围盒（0~1）；没有时为 0。
  final double x;
  final double y;
  final double width;
  final double height;

  /// 这行来自哪一路识别：'raw'（原图）或 'enhanced'（增强图）。
  /// Swift 通道只返回原图行，默认 'raw'；双路合并时增强图胜出的
  /// 行由 [mergeOcrLines] 标成 'enhanced'，供“识别原文”调试
  /// 入口展示，解析层不依赖它。
  final String source;

  OcrLine copyWith({
    String? text,
    double? confidence,
    double? x,
    double? y,
    double? width,
    double? height,
    String? source,
  }) =>
      OcrLine(
        text: text ?? this.text,
        confidence: confidence ?? this.confidence,
        x: x ?? this.x,
        y: y ?? this.y,
        width: width ?? this.width,
        height: height ?? this.height,
        source: source ?? this.source,
      );

  /// 是否带有可用包围盒。
  bool get hasBox => width > 0 && height > 0;

  /// 与另一行是否在同一行附近（纵向中心距离小于两行平均高度）。
  bool isSameRowAs(OcrLine other) {
    if (!hasBox || !other.hasBox) return false;
    final cy = y + height / 2;
    final oy = other.y + other.height / 2;
    return (cy - oy).abs() < (height + other.height) / 2;
  }
}

enum OcrStatus {
  /// 识别成功且有文字。
  ok,

  /// 识别成功但没有文字。
  empty,

  /// 识别失败（读图失败 / Vision 报错等）。
  failed,

  /// 当前平台不支持本机识别（非 iOS，或通道未注册）。
  unsupported,
}

/// 一次识别的结果。
class OcrResult {
  const OcrResult({required this.status, this.lines = const [], this.error});

  factory OcrResult.fromLines(List<OcrLine> lines) => OcrResult(
        status: lines.isEmpty ? OcrStatus.empty : OcrStatus.ok,
        lines: lines,
      );

  factory OcrResult.failure(String message) =>
      OcrResult(status: OcrStatus.failed, error: message);

  factory OcrResult.unsupported() =>
      const OcrResult(status: OcrStatus.unsupported);

  final OcrStatus status;
  final List<OcrLine> lines;
  final String? error;

  /// 全部识别文字（按行拼接）。
  String get text => lines.map((l) => l.text).join('\n');

  bool get hasText => lines.any((l) => l.text.trim().isNotEmpty);
}

/// 字段类型，决定用哪种校验。
enum FieldKind {
  /// 普通文字（姓名、住址、签发机关等）。
  text,

  /// 号码类（身份证号、卡号、护照号等）。
  number,

  /// 日期（出生、签发日期、有效期至等）。
  date,

  /// 月/年（银行卡有效期）。
  monthYear,

  /// 有效期限（起止日期或“长期”）。
  period,
}

/// 一个证件类型下的字段定义。
class FieldDef {
  const FieldDef({
    required this.key,
    required this.label,
    this.kind = FieldKind.text,
    this.options,
  });

  /// 字段键（稳定不变，如 'id_number'）。
  final String key;

  /// 展示标签，如“身份证号”。
  final String label;
  final FieldKind kind;

  /// 固定可选项（第 1、3 条：卡组织、卡类等枚举字段）：
  /// 非空时编辑页用下拉选择而不是文本框；识别不到留空手选，不猜。
  final List<String>? options;
}

/// 解析出的一个字段。
class ParsedField {
  const ParsedField({
    required this.key,
    required this.label,
    required this.value,
    this.confidence = 1.0,
    this.issue,
  });

  final String key;
  final String label;
  final String value;

  /// 该字段来源行的 Vision 置信度；< 0.6 视为低置信度。
  final double confidence;

  /// 校验发现的问题（如“校验码不正确”）；null 表示通过校验。
  final String? issue;

  bool get hasIssue => issue != null && issue!.isNotEmpty;

  ParsedField copyWith({
    String? value,
    double? confidence,
    String? issue,
    bool clearIssue = false,
  }) =>
      ParsedField(
        key: key,
        label: label,
        value: value ?? this.value,
        confidence: confidence ?? this.confidence,
        issue: clearIssue ? null : (issue ?? this.issue),
      );
}

/// 一次（或多次合并后）结构化解析的结果。
class ParsedDocument {
  const ParsedDocument({
    required this.typeKey,
    required this.fields,
    required this.rawText,
    this.segments = const [],
  });

  /// 证件类型键，如 'id_card'。
  final String typeKey;

  /// 解析出的结构化字段（按展示顺序）。
  final List<ParsedField> fields;

  /// 全部识别原文。
  final String rawText;

  /// 识别原文按行拆分的片段，供编辑页“点选填入”。
  final List<String> segments;

  ParsedField? field(String key) {
    for (final f in fields) {
      if (f.key == key) return f;
    }
    return null;
  }

  String? valueOf(String key) => field(key)?.value;
}

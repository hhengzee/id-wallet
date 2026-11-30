import 'dart:convert';

// 证件记录与证件类型的数据模型。
//
// 所有数据只保存在本机数据库与应用沙盒目录中，不联网.

/// 证件类型（内置类型 + 用户自定义类型）。
class DocumentType {
  const DocumentType({
    required this.id,
    required this.name,
    required this.icon,
    required this.isBuiltin,
    required this.sortOrder,
  });

  final String id;
  final String name;

  /// 图标名称，对应 [DocumentTypeIcons] 中的键。
  final String icon;
  final bool isBuiltin;
  final int sortOrder;

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'icon': icon,
        'is_builtin': isBuiltin ? 1 : 0,
        'sort_order': sortOrder,
      };

  factory DocumentType.fromMap(Map<String, dynamic> map) => DocumentType(
        id: map['id'] as String,
        name: map['name'] as String,
        icon: map['icon'] as String,
        isBuiltin: (map['is_builtin'] as int) == 1,
        sortOrder: map['sort_order'] as int,
      );

  DocumentType copyWith({String? name, String? icon, int? sortOrder}) =>
      DocumentType(
        id: id,
        name: name ?? this.name,
        icon: icon ?? this.icon,
        isBuiltin: isBuiltin,
        sortOrder: sortOrder ?? this.sortOrder,
      );
}

/// 内置证件类型。
class BuiltinTypes {
  static const List<DocumentType> all = [
    DocumentType(
        id: 'id_card', name: '身份证', icon: 'id_card', isBuiltin: true, sortOrder: 1),
    DocumentType(
        id: 'passport', name: '护照', icon: 'passport', isBuiltin: true, sortOrder: 2),
    DocumentType(
        id: 'driver_license',
        name: '驾驶证',
        icon: 'driver_license',
        isBuiltin: true,
        sortOrder: 3),
    DocumentType(
        id: 'bank_card', name: '银行卡', icon: 'bank_card', isBuiltin: true, sortOrder: 4),
    DocumentType(
        id: 'social_security',
        name: '社保卡',
        icon: 'social_security',
        isBuiltin: true,
        sortOrder: 5),
    DocumentType(
        id: 'household',
        name: '户口本',
        icon: 'household',
        isBuiltin: true,
        sortOrder: 6),
    DocumentType(
        id: 'insurance',
        name: '保险',
        icon: 'insurance',
        isBuiltin: true,
        sortOrder: 7),
  ];

  /// 内置类型默认需要填写证件号码；户口本等没有固定号码的也可以留空。
  static const Set<String> numbered = {
    'id_card',
    'passport',
    'driver_license',
    'bank_card',
    'social_security',
  };
}


/// 家庭成员：证件按成员归属，一张证件属于一位成员。
/// 第一位创建的成员自动为主成员；迁移时已有证件默认归属主成员。
class Member {
  const Member({
    required this.id,
    required this.name,
    required this.isPrimary,
    required this.createdAt,
  });

  /// 迁移时为已有证件创建的主成员固定 id（幂等，重复迁移不会重复建）。
  static const String seedPrimaryId = 'member_primary';

  /// 迁移 / 首次使用时自动创建的主成员名字。
  static const String seedPrimaryName = '我';

  final String id;
  final String name;
  final bool isPrimary;
  final DateTime createdAt;

  Map<String, dynamic> toMap() => {
        'id': id,
        'name': name,
        'is_primary': isPrimary ? 1 : 0,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory Member.fromMap(Map<String, dynamic> map) => Member(
        id: map['id'] as String,
        name: map['name'] as String,
        isPrimary: (map['is_primary'] as int) == 1,
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
      );

  Member copyWith({String? name, bool? isPrimary}) => Member(
        id: id,
        name: name ?? this.name,
        isPrimary: isPrimary ?? this.isPrimary,
        createdAt: createdAt,
      );
}

/// “最近删除”保留天数（第 14 条）：删除后 30 天内可恢复，
/// 超过 30 天自动彻底删除（含照片文件）。
const int kTrashRetentionDays = 30;

/// 一条证件记录。
class DocumentRecord {
  const DocumentRecord({
    required this.id,
    required this.typeId,
    required this.label,
    this.number = '',
    this.issueDate,
    this.expiryDate,
    this.notes = '',
    this.fields = const {},
    this.fieldConfidence = const {},
    this.ocrText,
    required this.createdAt,
    required this.updatedAt,
    this.sortOrder = 0,
    this.memberId,
    this.hidden = false,
    this.deletedAt,
    this.sourcePdfPath,
  });

  final String id;
  final String typeId;

  /// 证件名称，如“我的身份证”“招商银行储蓄卡”。
  final String label;

  /// 证件号码（银行卡号等敏感信息，展示时可打码）。
  final String number;
  final DateTime? issueDate;
  final DateTime? expiryDate;
  final String notes;

  /// OCR 结构化识别字段（键 -> 值），如 {'name': '张三', 'id_number': '...'}。
  final Map<String, String> fields;

  /// 各结构化字段的识别置信度（键 -> 0~1）；< 0.6 为低置信度，需人工核对。
  final Map<String, double> fieldConfidence;

  /// OCR 识别全文（供手动复制与点选填入）。
  final String? ocrText;
  final DateTime createdAt;
  final DateTime updatedAt;

  /// 手动排序序号（越小越靠前）：长按拖动排序后写入数据库；
  /// 0 表示未排过序（按更新时间倒序兜底）。
  final int sortOrder;

  /// 所属成员 id；null 表示迁移前的老记录（展示时按主成员处理）。
  final String? memberId;

  /// 已隐藏（第 13 条）：不在首页、筛选计数、到期提醒里出现，
  /// 只在设置－已隐藏中可见、可取消隐藏。
  final bool hidden;

  /// 软删除时间（第 14 条）：null 表示未删除；非 null 表示已放进
  /// “最近删除”，30 天内可恢复，逾期自动彻底删除。
  final DateTime? deletedAt;

  /// 原 PDF 文件（第 15 条，DB v7）：上传的是 PDF 时，除渲染成的
  /// 图片外，另存一份原 PDF 文件；只存相对文件名（与照片同款做法，
  /// 见 PhotoService），null 表示没有原 PDF（图片上传、或 v7 之前
  /// 导入的老记录）。
  final String? sourcePdfPath;

  /// “最近删除”里还剩几天可恢复（按日期算）：当天删除剩 30 天，
  /// 第 30 天剩 0 天（当天过期、启动或打开列表时彻底删除）。
  /// 未删除返回 null。
  int? get trashDaysRemaining {
    if (deletedAt == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final deletedDay = DateTime(
      deletedAt!.year,
      deletedAt!.month,
      deletedAt!.day,
    );
    return kTrashRetentionDays - today.difference(deletedDay).inDays;
  }

  /// 距到期天数（按日期比较，忽略时分秒）。无有效期返回 null。
  int? get daysUntilExpiry {
    if (expiryDate == null) return null;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final exp = DateTime(expiryDate!.year, expiryDate!.month, expiryDate!.day);
    return exp.difference(today).inDays;
  }

  bool get isExpired => (daysUntilExpiry ?? 1) < 0;

  /// 30 天内到期（含已过期）即视为即将到期。
  bool get isExpiringSoon {
    final days = daysUntilExpiry;
    return days != null && days <= 30;
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'type_id': typeId,
        'label': label,
        'number': number,
        'issue_date': issueDate?.millisecondsSinceEpoch,
        'expiry_date': expiryDate?.millisecondsSinceEpoch,
        'notes': notes,
        'fields_json': jsonEncode({
          for (final entry in fields.entries)
            entry.key: {
              'value': entry.value,
              'confidence': fieldConfidence[entry.key] ?? 1.0,
            },
        }),
        'ocr_text': ocrText,
        'created_at': createdAt.millisecondsSinceEpoch,
        'updated_at': updatedAt.millisecondsSinceEpoch,
        'sort_order': sortOrder,
        'member_id': memberId,
        'hidden': hidden ? 1 : 0,
        'deleted_at': deletedAt?.millisecondsSinceEpoch,
        'source_pdf_path': sourcePdfPath,
      };

  factory DocumentRecord.fromMap(Map<String, dynamic> map) {
    Map<String, String> fields = const {};
    Map<String, double> fieldConfidence = const {};
    final rawFields = map['fields_json'] as String?;
    if (rawFields != null && rawFields.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawFields) as Map<String, dynamic>;
        final values = <String, String>{};
        final confidences = <String, double>{};
        for (final entry in decoded.entries) {
          final v = entry.value;
          if (v is Map<String, dynamic>) {
            values[entry.key] = (v['value'] ?? '').toString();
            confidences[entry.key] =
                (v['confidence'] as num?)?.toDouble() ?? 1.0;
          } else {
            values[entry.key] = v.toString();
            confidences[entry.key] = 1.0;
          }
        }
        fields = values;
        fieldConfidence = confidences;
      } catch (_) {
        fields = const {};
        fieldConfidence = const {};
      }
    }
    return DocumentRecord(
      id: map['id'] as String,
      typeId: map['type_id'] as String,
      label: map['label'] as String,
      number: map['number'] as String? ?? '',
      issueDate: map['issue_date'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(map['issue_date'] as int),
      expiryDate: map['expiry_date'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(map['expiry_date'] as int),
      notes: map['notes'] as String? ?? '',
      fields: fields,
      fieldConfidence: fieldConfidence,
      ocrText: map['ocr_text'] as String?,
      createdAt:
          DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
      updatedAt:
          DateTime.fromMillisecondsSinceEpoch(map['updated_at'] as int),
      sortOrder: map['sort_order'] as int? ?? 0,
      memberId: map['member_id'] as String?,
      hidden: (map['hidden'] as int?) == 1,
      deletedAt: map['deleted_at'] == null
          ? null
          : DateTime.fromMillisecondsSinceEpoch(map['deleted_at'] as int),
      sourcePdfPath: map['source_pdf_path'] as String?,
    );
  }

  DocumentRecord copyWith({
    String? typeId,
    String? label,
    String? number,
    DateTime? issueDate,
    DateTime? expiryDate,
    bool clearIssueDate = false,
    bool clearExpiryDate = false,
    String? notes,
    Map<String, String>? fields,
    Map<String, double>? fieldConfidence,
    String? ocrText,
    bool clearOcrText = false,
    DateTime? updatedAt,
    int? sortOrder,
    String? memberId,
    bool? hidden,
    DateTime? deletedAt,
    bool clearDeletedAt = false,
    String? sourcePdfPath,
    bool clearSourcePdfPath = false,
  }) =>
      DocumentRecord(
        id: id,
        typeId: typeId ?? this.typeId,
        label: label ?? this.label,
        number: number ?? this.number,
        issueDate: clearIssueDate ? null : (issueDate ?? this.issueDate),
        expiryDate: clearExpiryDate ? null : (expiryDate ?? this.expiryDate),
        notes: notes ?? this.notes,
        fields: fields ?? this.fields,
        fieldConfidence: fieldConfidence ?? this.fieldConfidence,
        ocrText: clearOcrText ? null : (ocrText ?? this.ocrText),
        createdAt: createdAt,
        updatedAt: updatedAt ?? this.updatedAt,
        sortOrder: sortOrder ?? this.sortOrder,
        memberId: memberId ?? this.memberId,
        hidden: hidden ?? this.hidden,
        deletedAt: clearDeletedAt ? null : (deletedAt ?? this.deletedAt),
        sourcePdfPath:
            clearSourcePdfPath ? null : (sourcePdfPath ?? this.sourcePdfPath),
      );
}

/// 一张证件照片。文件保存在应用沙盒内，不写入系统相册。
class DocumentPhoto {
  const DocumentPhoto({
    required this.id,
    required this.documentId,
    required this.path,
    required this.label,
    required this.createdAt,
  });

  final String id;
  final String documentId;

  /// 应用沙盒内的绝对路径。
  final String path;

  /// 照片标注，如“正面”“反面”。
  final String label;
  final DateTime createdAt;

  /// 第 8 条：读库时 [DocumentRepository.getPhotos] 会把库里存的
  /// 相对路径解析成当前沙盒绝对路径（并迁移旧绝对路径记录），
  /// 内存里的 path 始终是解析后的绝对路径。
  DocumentPhoto copyWith({String? path, String? label}) => DocumentPhoto(
        id: id,
        documentId: documentId,
        path: path ?? this.path,
        label: label ?? this.label,
        createdAt: createdAt,
      );

  Map<String, dynamic> toMap() => {
        'id': id,
        'document_id': documentId,
        'path': path,
        'label': label,
        'created_at': createdAt.millisecondsSinceEpoch,
      };

  factory DocumentPhoto.fromMap(Map<String, dynamic> map) => DocumentPhoto(
        id: map['id'] as String,
        documentId: map['document_id'] as String,
        path: map['path'] as String,
        label: map['label'] as String? ?? '',
        createdAt:
            DateTime.fromMillisecondsSinceEpoch(map['created_at'] as int),
      );
}

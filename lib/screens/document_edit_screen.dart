import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../services/ocr/field_dedup.dart';
import '../services/ocr/ocr_flow.dart';
import '../services/ocr/ocr_models.dart';
import '../services/ocr/ocr_service.dart';
import '../services/ocr/parser_base.dart';
import '../services/ocr/parser_registry.dart';
import '../services/ocr/schemas.dart';
import '../services/ocr/text_utils.dart';
import '../services/ocr/validators.dart';
import '../services/photo_add_flow.dart';
import '../services/photo_service.dart';
import '../utils/format.dart';
import '../widgets/apple_design.dart';
import '../widgets/glass.dart';
import '../widgets/photo_image.dart';
import 'photo_crop_screen.dart';
import 'photo_viewer.dart';

/// 添加 / 编辑证件。照片在保存时才入库；取消时删除已暂存的新照片文件。
/// 拍照或选图后自动做本机 OCR 识别，结构化字段预填到表单中。
class DocumentEditScreen extends StatefulWidget {
  const DocumentEditScreen({super.key, this.doc});

  /// 为 null 时是新建。
  final DocumentRecord? doc;

  @override
  State<DocumentEditScreen> createState() => _DocumentEditScreenState();
}

class _DocumentEditScreenState extends State<DocumentEditScreen> {
  final _repo = DocumentRepository.instance;
  final _photoService = PhotoService.instance;
  final _formKey = GlobalKey<FormState>();
  final _uuid = const Uuid();

  final _numberController = TextEditingController();
  final _notesController = TextEditingController();
  final _numberFocus = FocusNode();
  final _notesFocus = FocusNode();

  List<DocumentType> _types = [];
  String? _typeId;
  DateTime? _issueDate;
  DateTime? _expiryDate;

  /// 成员列表与当前选中的所属成员（默认主成员）。
  List<Member> _members = [];
  String? _memberId;

  /// 当前展示的照片（含已入库与新暂存的）。
  List<DocumentPhoto> _photos = [];

  /// 新暂存（未入库）的照片 id。
  final Set<String> _stagedPhotoIds = {};

  /// 待删除的已入库照片。
  final List<DocumentPhoto> _photosToDelete = [];

  /// 本次编辑暂存的原 PDF 文件名（第 15 条）：新建时为刚导入的 PDF，
  /// 编辑已有证件时初值是记录原有的 sourcePdfPath；保存时写入记录。
  String? _stagedSourcePdf;

  /// 被新导入的 PDF 替换掉的旧原 PDF 文件名：只在保存成功后删除
  /// （取消编辑时旧文件必须保留，记录仍指着它）。
  String? _replacedSourcePdf;

  /// OCR 结构化字段值（键 -> 值）。
  Map<String, String> _fields = {};

  /// 各结构化字段的识别置信度（键 -> 0~1）。
  Map<String, double> _fieldConfidence = {};

  /// 结构化字段的输入框与焦点。
  final Map<String, TextEditingController> _fieldControllers = {};
  final Map<String, FocusNode> _fieldFocusNodes = {};

  /// 用户手动改过的结构化字段键：裁剪后重认时，这些字段以置信度 1.0
  /// 参与合并，不会被新识别结果覆盖（第 4 条）；其余识别字段用新结果刷新。
  final Set<String> _manuallyEditedKeys = {};

  /// 各结构化字段的校验问题（键 -> 错误说明），保存时重算。
  Map<String, String?> _fieldIssues = {};

  /// 证件号码的校验问题（核心号码输入框）。
  String? _numberIssue;

  /// 是否已展示过字段校验错误（展示后才显示橙色报错）。
  bool _showFieldErrors = false;

  /// 已提示过“有字段可能有误”；再点一次保存即保存（不强制拦截）。
  bool _saveConfirmedWithIssues = false;

  /// 识别全文（随记录保存，不再单独展示点选）。
  String? _ocrRawText;

  /// 最近一次识别的调试文本：最终进解析器的那组行（双路合并后），
  /// 每行标来源（原图/增强图）与置信度。只保存在内存里，不入库、
  /// 不上传；有内容时照片区下方出现“识别原文”入口，可查看与复制，
  /// 用于向开发者反馈识别问题。
  String? _ocrDebugText;

  bool _loading = true;
  bool _saving = false;

  bool get _isNew => widget.doc == null;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final types = await _repo.getTypes();
    final doc = widget.doc;
    // 成员为空时先建一位主成员（“我”），保证所属成员总有可选项。
    final primary = await _repo.ensurePrimaryMember();
    final members = await _repo.getMembers();
    List<DocumentPhoto> photos = [];
    if (doc != null) {
      photos = await _repo.getPhotos(doc.id);
      _numberController.text = doc.number;
      _notesController.text = doc.notes;
      _issueDate = doc.issueDate;
      _expiryDate = doc.expiryDate;
      _fields = Map<String, String>.from(doc.fields);
      _fieldConfidence = Map<String, double>.from(doc.fieldConfidence);
      _ocrRawText = doc.ocrText;
      // 第 15 条：编辑已有证件时，暂存的原 PDF 初值就是记录原有的。
      _stagedSourcePdf = doc.sourcePdfPath;
      // 老记录的签发日期可能为空：从期限字段文本里取起始日兜底
      // （有效期限 / 保险期，见 periodFieldKey）。
      final periodKey = periodFieldKey(doc.typeId);
      _issueDate ??= validityStartOf(
        issueDate: _issueDate,
        periodText: periodKey == null ? null : doc.fields[periodKey],
      );
    }
    if (!mounted) return;
    setState(() {
      _types = types;
      // 新建不默认选类型：用户没手动选过、识别也没判断出来时，
      // 类型保持为空（不默认成列表第一项）；编辑已有证件时沿用它
      // 自己的类型，无类型（空串）的老记录同样按空处理。
      final savedTypeId = doc?.typeId ?? '';
      _typeId = savedTypeId.isEmpty ? null : savedTypeId;
      _members = members;
      // 编辑已有证件：用它自己的成员；老记录 memberId 为空按主成员算；
      // 新建：默认主成员。
      _memberId = doc?.memberId ?? primary.id;
      _photos = photos;
      _loading = false;
    });
    _rebuildFieldControllers();
  }

  @override
  void dispose() {
    _numberController.dispose();
    _notesController.dispose();
    _numberFocus.dispose();
    _notesFocus.dispose();
    for (final c in _fieldControllers.values) {
      c.dispose();
    }
    for (final n in _fieldFocusNodes.values) {
      n.dispose();
    }
    super.dispose();
  }

  /// 当前类型的字段定义（自定义类型走通用字段）。
  List<FieldDef> get _schema {
    final key = _typeId ?? '';
    if (key.isEmpty) return genericFieldSchema;
    final builtin = documentFieldSchemas[key];
    if (builtin != null) return builtin;
    return genericFieldSchema;
  }

  String _labelFor(String key) {
    for (final d in _schema) {
      if (d.key == key) return d.label;
    }
    return key;
  }

  /// 核心输入框已覆盖的字段键（不重复展示）：号码、签发日期、
  /// 有效期（有效期限）都已由核心行展示。
  Set<String> get _coveredKeys => coreCoveredFieldKeys(_typeId ?? '');

  /// 期限区段标题：有期限字段的类型用该字段的标签（保险“保险期”，
  /// 其余“有效期限”）；没有期限字段的类型仍显示“有效期限”
  /// （银行卡月/年有效期也走这对日期框）。
  String get _periodLabel {
    final key = periodFieldKey(_typeId ?? '');
    if (key == null) return '有效期限';
    return defOf(_typeId ?? '', key).label;
  }

  /// 结构化字段（去掉核心输入框已覆盖的，以及与核心号码重复的号码类字段，
  /// 如通用“号码”与“证件号码”输入框值相同就不重复展示）。
  /// 顺序：主姓名字段最前（第 7 条补充：姓名、号码在前），其余按 schema 顺序。
  List<FieldDef> get _structuredFields {
    final numberNorm = normalizeFieldValue(_numberController.text);
    final list = _schema.where((d) {
      if (_coveredKeys.contains(d.key)) return false;
      if (numberNorm.isNotEmpty && numberFieldKeys.contains(d.key)) {
        final current = _fieldControllers[d.key]?.text ??
            _fields[d.key] ??
            '';
        if (normalizeFieldValue(current) == numberNorm) return false;
      }
      // 第 7 条：车牌只在车辆相关保险时显示——已有值（已填或识别到）
      // 时显示；无值时只有保单文本（保单名称/识别全文）含车辆关键词
      // 才显示，非车险不显示该行。
      if (d.key == 'plate_number') {
        final current = _fieldControllers[d.key]?.text ??
            _fields[d.key] ??
            '';
        if (current.trim().isEmpty) {
          final haystack =
              '${_fields['policy_name'] ?? ''}\n${_ocrRawText ?? ''}';
          if (!containsVehicleInsuranceKeyword(haystack)) return false;
        }
      }
      return true;
    }).toList();
    final nameKey = primaryNameFieldByType[_typeId ?? ''];
    if (nameKey == null) return list;
    return [
      for (final d in list)
        if (d.key == nameKey) d,
      for (final d in list)
        if (d.key != nameKey) d,
    ];
  }

  /// 按当前类型重建结构化字段输入框（保留已有的值）。
  void _rebuildFieldControllers() {
    for (final c in _fieldControllers.values) {
      c.dispose();
    }
    for (final n in _fieldFocusNodes.values) {
      n.dispose();
    }
    _fieldControllers.clear();
    _fieldFocusNodes.clear();
    for (final def in _structuredFields) {
      // 固定可选项字段（第 1、3 条：卡组织、卡类）不用文本框，
      // 用下拉选择，值直接存在 _fields 里。
      if (def.options != null) continue;
      // 日期类字段显示成年 月日（存储仍是 ISO，见 _save 的转回），
      // 其余字段 displayFieldValue 原样返回。
      final controller = TextEditingController(
        text: displayFieldValue(def.kind, _fields[def.key] ?? ''),
      );
      final node = FocusNode();
      _fieldControllers[def.key] = controller;
      _fieldFocusNodes[def.key] = node;
    }
    if (mounted) setState(() {});
  }

  String _nextPhotoLabel() {
    if (_photos.isEmpty) return '正面';
    if (_photos.length == 1) return '反面';
    return '照片 ${_photos.length + 1}';
  }

  Future<void> _addPhoto(ImageSourceKind kind) async {
    // 照片数量不设上限。
    final docId = widget.doc?.id ?? 'pending-${_uuid.v4()}';
    // 选图可能要等 iCloud 下载原图：显示等待状态，失败时给明确提示。
    if (kind == ImageSourceKind.camera) {
      final photo = await PhotoAddFlow.pickWithProgress<DocumentPhoto>(
        context,
        progressLabel: '正在处理照片…',
        pick: () =>
            _photoService.takePhotoToSandbox(docId, _nextPhotoLabel()),
      );
      if (photo == null || !mounted) return;
      setState(() {
        _photos = [..._photos, photo];
        _stagedPhotoIds.add(photo.id);
      });
      // 上传时裁剪（第 4 条）：选图后、识别前可裁剪；取消即跳过，
      // 直接用原图识别。
      await _cropPhotoFile(photo, willReRecognize: false);
      if (!mounted) return;
      await _recognizePhoto(photo);
      return;
    }
    final added = await PhotoAddFlow.pickWithProgress<List<DocumentPhoto>>(
      context,
      progressLabel: '正在从 iCloud 下载原图…',
      pick: () => _photoService.pickMultipleFromGalleryToSandbox(
        docId,
        _photos.length,
      ),
    );
    if (added == null || added.isEmpty || !mounted) return;
    setState(() {
      _photos = [..._photos, ...added];
      for (final photo in added) {
        _stagedPhotoIds.add(photo.id);
      }
    });
    // 上传时裁剪（第 4 条）：逐张可裁剪，每张取消即跳过该张。
    for (final photo in added) {
      await _cropPhotoFile(photo, willReRecognize: false);
      if (!mounted) return;
    }
    await _recognizePhotos(added);
  }

  /// 上传 PDF（第 7 条保险起步，第 11 条起所有类型）：选 PDF → 每页渲染成图片
  /// 存入沙盒 → 走同一套 OCR 识别流程。PDF 页已是整页，不再逐页弹
  /// 出裁剪；全部页都导入（照片数量不设上限）。
  /// 保险专属字段逻辑只在类型为保险时由解析器走，与本入口无关。
  Future<void> _addPdf() async {
    final docId = widget.doc?.id ?? 'pending-${_uuid.v4()}';
    final pdfPath = await PhotoAddFlow.pickWithProgress<String>(
      context,
      progressLabel: '正在打开文件…',
      failureTitle: 'PDF 选择失败',
      pick: () => _photoService.pickPdfPath(),
    );
    if (pdfPath == null || !mounted) return;
    final imported =
        await PhotoAddFlow.pickWithProgress<
            ({List<DocumentPhoto> photos, int totalPages, String? sourcePdf})>(
      context,
      progressLabel: '正在渲染 PDF 页面…',
      failureTitle: 'PDF 导入失败',
      pick: () => _photoService.importPdfPages(
        pdfPath,
        docId,
        _photos.length,
      ),
    );
    if (imported == null || imported.photos.isEmpty || !mounted) return;
    final added = imported.photos;
    // 第 15 条：记下导入的原 PDF（渲染图照常走照片流程）；
    // 已有原 PDF 时被替换掉的旧文件先记下，保存成功后再删。
    final newSourcePdf = imported.sourcePdf;
    if (newSourcePdf != null && newSourcePdf != _stagedSourcePdf) {
      _replacedSourcePdf = _stagedSourcePdf;
      _stagedSourcePdf = newSourcePdf;
    }
    setState(() {
      _photos = [..._photos, ...added];
      for (final photo in added) {
        _stagedPhotoIds.add(photo.id);
      }
    });
    await _recognizePhotos(added);
  }

  /// 刷新“识别原文”调试文本：从识别服务里取最近一次识别合并后的
  /// 原始行（每行来源与置信度），按照片标注拼起来；识别失败时也
  /// 刷新（调试文本里会写明未做合并的原因）。
  void _refreshOcrDebug(List<DocumentPhoto> photos) {
    final parts = <String>[];
    for (final photo in photos) {
      final debug = OcrService.instance.recognitionDebug(photo.path);
      if (debug != null && debug.isNotEmpty) {
        parts.add('【${photo.label}】\n$debug');
      }
    }
    if (!mounted) return;
    setState(() {
      _ocrDebugText = parts.isEmpty ? null : parts.join('\n\n');
    });
  }

  /// 对多张新照片做 OCR 识别并合并到表单：只弹一次框、逐张识别后合并。
  /// 没选过类型时，先自动判断证件类型并预选；判断不出则类型保持为空
  /// （不再默认回落到身份证），用通用字段解析。
  Future<void> _recognizePhotos(List<DocumentPhoto> photos) async {
    if (!mounted) return;
    final paths = photos.map((p) => p.path).toList();
    if (_typeId == null) {
      final result = await OcrFlow.recognizePhotosAutoType(
        context,
        photoPaths: paths,
        fallbackTypeKey: '',
      );
      _refreshOcrDebug(photos);
      if (result == null || !mounted) return;
      if (result.typeKey.isNotEmpty && result.typeKey != _typeId) {
        final match = _types.where((t) => t.id == result.typeKey);
        setState(() => _typeId = result.typeKey);
        if (match.isNotEmpty && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已识别为${match.first.name}')),
          );
        }
      }
      await _applyParsed(result.parsed);
      return;
    }
    final typeKey = _typeId!;
    if (!mounted) return;
    final parsed = await OcrFlow.recognizePhotos(
      context,
      typeKey: typeKey,
      photoPaths: paths,
    );
    _refreshOcrDebug(photos);
    if (parsed == null || !mounted) return;
    await _applyParsed(parsed);
  }

  /// 对一张照片做 OCR 识别并合并到表单。
  /// 没选过类型时，先自动判断证件类型并预选，再用判断出的类型解析；
  /// 判断不出则类型保持为空，用通用字段解析。
  Future<void> _recognizePhoto(DocumentPhoto photo) async {
    if (!mounted) return;
    if (_typeId == null) {
      final result = await OcrFlow.recognizePhotoAutoType(
        context,
        photoPath: photo.path,
        fallbackTypeKey: '',
      );
      _refreshOcrDebug([photo]);
      if (result == null || !mounted) return;
      if (result.typeKey.isNotEmpty && result.typeKey != _typeId) {
        final match = _types.where((t) => t.id == result.typeKey);
        setState(() => _typeId = result.typeKey);
        if (match.isNotEmpty && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已识别为${match.first.name}')),
          );
        }
      }
      await _applyParsed(result.parsed);
      return;
    }
    final typeKey = _typeId!;
    if (!mounted) return;
    final parsed = await OcrFlow.recognizePhoto(
      context,
      typeKey: typeKey,
      photoPath: photo.path,
    );
    _refreshOcrDebug([photo]);
    if (parsed == null || !mounted) return;
    await _applyParsed(parsed);
  }

  /// 把解析结果合并进当前表单（正反面多次识别时按置信度取优）。
  /// - 用户手动改过的字段以置信度 1.0 参与合并，不会被新识别结果覆盖
  ///   （第 4 条：裁剪后重认时保留手动修改；号码/日期/备注本来就只填空）。
  /// - 证件名称（label）已去掉，不再从识别结果里填（第 3 条修订）。
  Future<void> _applyParsed(ParsedDocument parsed) async {
    // 当前已填字段转成解析结果，与新结果合并。
    final current = ParsedDocument(
      typeKey: parsed.typeKey,
      fields: _fields.entries
          .map((e) => ParsedField(
                key: e.key,
                label: _labelFor(e.key),
                value: e.value,
                confidence: _manuallyEditedKeys.contains(e.key)
                    ? 1.0
                    : (_fieldConfidence[e.key] ?? 1.0),
              ))
          .toList(),
      rawText: _ocrRawText ?? '',
      segments: const [],
    );
    final merged = mergeParsed(current, parsed);
    // 用草稿记录把解析字段映射到核心字段（号码/签发日期/有效期至）。
    final draft = DocumentRecord(
      id: widget.doc?.id ?? 'draft',
      typeId: parsed.typeKey,
      label: widget.doc?.label ?? '',
      number: _numberController.text.trim(),
      issueDate: _issueDate,
      expiryDate: _expiryDate,
      notes: _notesController.text,
      fields: {for (final f in merged.fields) f.key: f.value},
      fieldConfidence: {
        for (final f in merged.fields) f.key: f.confidence
      },
      ocrText: _ocrRawText,
      createdAt: DateTime.now(),
      updatedAt: DateTime.now(),
    );
    final applied = applyParsedToRecord(draft, merged);
    if (!mounted) return;
    setState(() {
      _fields = Map<String, String>.from(applied.fields);
      _fieldConfidence = Map<String, double>.from(applied.fieldConfidence);
      _numberController.text = applied.number;
      _issueDate = applied.issueDate;
      _expiryDate = applied.expiryDate;
      _ocrRawText = applied.ocrText;
    });
    _rebuildFieldControllers();
    // 第 6 条：银行卡持卡人姓名为空时，默认填主用户的真实姓名；
    // 取不到真实姓名时留空，绝不填“我”。
    if (parsed.typeKey == 'bank_card') {
      final holder = (_fields['holder_name'] ?? '').trim();
      if (holder.isEmpty) {
        final realName = await _repo.primaryMemberRealName();
        if (realName != null && mounted) {
          setState(() {
            _fields['holder_name'] = realName;
            // 只是默认值（推测）：置信度给 0.5，之后真正识别到持卡人
            // 姓名时能覆盖它；用户手动改过后按 1.0 保护，不再被覆盖。
            _fieldConfidence['holder_name'] = 0.5;
          });
          _rebuildFieldControllers();
        }
      }
    }
    // 识别后重新校验一次，让有问题的字段立刻标橙色。
    _validateStructured(showErrors: true);
  }

  /// 校验全部结构化字段与核心号码，返回问题数量。
  int _validateStructured({bool showErrors = false}) {
    final typeKey = _typeId ?? '';
    final issues = <String, String?>{};
    var count = 0;
    for (final def in _structuredFields) {
      // 固定可选项字段的值存在 _fields 里（无文本框），其余读输入框。
      final value = def.options != null
          ? (_fields[def.key] ?? '').trim()
          : (_fieldControllers[def.key]?.text.trim() ?? '');
      final issue =
          value.isEmpty ? null : validateParsedValue(typeKey, def, value);
      issues[def.key] = issue;
      if (issue != null) count++;
    }
    // 核心号码同样按类型校验。
    final numberKey = numberFieldByType[typeKey];
    String? numberIssue;
    if (numberKey != null) {
      final value = _numberController.text.trim();
      if (value.isNotEmpty) {
        final def = FieldDef(key: numberKey, label: '证件号码', kind: FieldKind.number);
        numberIssue = validateParsedValue(typeKey, def, value);
        if (numberIssue != null) count++;
      }
    }
    setState(() {
      _fieldIssues = issues;
      _numberIssue = numberIssue;
      if (showErrors) _showFieldErrors = true;
    });
    return count;
  }

  void _showAddPhotoSheet() {
    showModalBottomSheet<void>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
              child: Text(
                shootingTipFor(_typeId ?? ''),
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            ),
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('拍照'),
              onTap: () {
                Navigator.of(context).pop();
                _addPhoto(ImageSourceKind.camera);
              },
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择'),
              onTap: () {
                Navigator.of(context).pop();
                _addPhoto(ImageSourceKind.gallery);
              },
            ),
            // 第 11 条：所有类型都可上传 PDF——每页渲染成图片再识别；
            // 保险仍叫“上传 PDF 保单”，其余类型叫“上传 PDF”。
            // 页数按张数计入各类型的照片数量上限（见 _addPdf）。
            ListTile(
              leading: const Icon(Icons.picture_as_pdf_outlined),
              title: Text(
                  _typeId == 'insurance' ? '上传 PDF 保单' : '上传 PDF'),
              subtitle: const Text('每页转为图片识别'),
              onTap: () {
                Navigator.of(context).pop();
                _addPdf();
              },
            ),
            ListTile(
              leading: const Icon(Icons.close),
              title: const Text('取消'),
              onTap: () => Navigator.of(context).pop(),
            ),
          ],
        ),
      ),
    );
  }

  void _removePhoto(DocumentPhoto photo) {
    setState(() {
      _photos = _photos.where((p) => p.id != photo.id).toList();
      if (_stagedPhotoIds.remove(photo.id)) {
        // 暂存的新照片：直接删除文件。
        _photoService.deleteFile(photo.path);
      } else {
        _photosToDelete.add(photo);
      }
    });
  }

  /// 点缩略图进全屏放大预览（第 4 条）：查看器里可横滑、双指缩放；
  /// 改标注 / 删除 / 裁剪都在查看器里完成，改动后刷新本页照片区。
  Future<void> _openPhotoViewer(int index) async {
    await Navigator.of(context).push(
      ApplePageRoute<void>(
        builder: (context) => PhotoViewer(
          photos: _photos,
          initialIndex: index,
          onPhotosChanged: () {
            if (mounted) setState(() {});
          },
          onRenamePhoto: (photo, newLabel) async {
            setState(() {
              _photos = _photos
                  .map((p) => p.id == photo.id
                      ? DocumentPhoto(
                          id: p.id,
                          documentId: p.documentId,
                          path: p.path,
                          label: newLabel,
                          createdAt: p.createdAt,
                        )
                      : p)
                  .toList();
            });
          },
          onDeletePhoto: (photo) async {
            _removePhoto(photo);
          },
          onCropPhoto: _cropPhoto,
        ),
      ),
    );
  }

  /// ID-1 尺寸的卡片类证件（第 4 条 a）：裁剪框固定成卡片比例。
  /// 护照是 ID-3、户口本是竖版，不强制。
  bool _isId1Type(String? typeId) => const {
        'id_card',
        'bank_card',
        'driver_license',
        'social_security',
      }.contains(typeId);

  /// 打开裁剪页并执行裁剪（文件就地改写）；取消返回 false。
  /// 不做重认，由调用方决定随后是否识别。
  /// [willReRecognize] 只控制裁剪页底部的提示文案：上传时裁剪是
  /// 识别前裁剪（确认后按裁剪后的照片识别），上传后裁剪是重新识别。
  /// 卡片类证件（身份证 / 银行卡 / 驾驶证 / 社保卡）裁剪框固定成
  /// ID-1 比例（第 4 条 a）；手动旋转的圈数先旋转文件、再裁剪。
  Future<bool> _cropPhotoFile(
    DocumentPhoto photo, {
    required bool willReRecognize,
  }) async {
    final result = await Navigator.of(context)
        .push<({math.Rectangle<int> rect, int quarterTurns})>(
      ApplePageRoute<({math.Rectangle<int> rect, int quarterTurns})>(
        builder: (_) => PhotoCropScreen(
          imagePath: photo.path,
          willReRecognize: willReRecognize,
          cardAspectRatio:
              _isId1Type(_typeId) ? kId1CardAspectRatio : null,
        ),
      ),
    );
    if (result == null || !mounted) return false;
    final ok = await PhotoAddFlow.pickWithProgress<bool>(
      context,
      progressLabel: '正在裁剪照片…',
      // 裁剪是已知慢操作（整张原图编解码）：不等 600ms，立即显示等待框，
      // 否则点确认后先冻住几秒、用户不知道点到了没有。
      progressDelay: Duration.zero,
      failureTitle: '裁剪失败',
      pick: () async {
        if (result.quarterTurns != 0) {
          await _photoService.rotateImageFile(
            photo.path,
            result.quarterTurns,
          );
        }
        await _photoService.cropImageFile(photo.path, result.rect);
        return true;
      },
    );
    if (ok != true || !mounted) return false;
    // 文件已改写：旧识别缓存与方向试认失效；清掉图片缓存再刷新缩略图。
    OcrService.instance.invalidateRecognition(photo.path);
    await FileImage(File(photo.path)).evict();
    if (mounted) setState(() {});
    return true;
  }

  /// 上传后裁剪（查看器 / 缩略图入口）：裁剪后重新识别；
  /// 用户手动改过的字段保留，其余识别字段用新结果刷新（见 _applyParsed）。
  Future<bool> _cropPhoto(DocumentPhoto photo) async {
    final cropped = await _cropPhotoFile(photo, willReRecognize: true);
    if (!cropped || !mounted) return false;
    await _recognizePhoto(photo);
    return true;
  }

  Future<void> _pickDate({required bool isIssue}) async {
    final initial = isIssue ? _issueDate : _expiryDate;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial ?? DateTime.now(),
      firstDate: DateTime(1900),
      lastDate: DateTime(2100),
      locale: const Locale('zh', 'CN'),
    );
    if (picked == null) return;
    setState(() {
      if (isIssue) {
        _issueDate = picked;
      } else {
        _expiryDate = picked;
      }
    });
  }

  Future<void> _createCustomType() async {
    final nameController = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('新建证件类型'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          maxLength: 10,
          decoration: const InputDecoration(
            labelText: '类型名称',
            hintText: '如：结婚证、房产证',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(nameController.text.trim()),
            child: const Text('创建'),
          ),
        ],
      ),
    );
    nameController.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    final type = await _repo.createCustomType(name, 'custom');
    setState(() {
      _types = [..._types, type];
      _typeId = type.id;
    });
    _rebuildFieldControllers();
  }

  String _typeNameOf(String typeId) {
    final t = _types.where((t) => t.id == typeId);
    return t.isEmpty ? '证件' : t.first.name;
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    // 类型可以为空：没手动选过、识别也没判断出来时，类型就空着存
    // （不再默认成身份证）；无类型证件用通用字段。
    final typeId = _typeId ?? '';
    // 同步结构化字段输入框的值。
    for (final entry in _fieldControllers.entries) {
      _fields[entry.key] = entry.value.text.trim();
    }
    // 日期类字段：输入框里显示的是年月日，入库仍用原来的存储格式
    // （日期 → ISO yyyy-MM-dd，月/年 → MM/YY）；解析不出时原样保留，
    // 不丢用户输入。
    for (final def in _schema) {
      final raw = _fields[def.key];
      if (raw == null || raw.isEmpty) continue;
      if (def.kind == FieldKind.date) {
        final parsed = parseDateText(raw);
        if (parsed != null) {
          _fields[def.key] =
              '${parsed.year}-${parsed.month.toString().padLeft(2, '0')}-${parsed.day.toString().padLeft(2, '0')}';
        }
      } else if (def.kind == FieldKind.monthYear) {
        final parsed = parseMonthYearText(raw);
        if (parsed != null) {
          _fields[def.key] =
              '${parsed.month.toString().padLeft(2, '0')}/${(parsed.year % 100).toString().padLeft(2, '0')}';
        }
      }
    }
    // 重新校验；有问题时留在本页标橙色，提示后可再点一次保存。
    final issueCount = _validateStructured(showErrors: true);
    if (issueCount > 0 && !_saveConfirmedWithIssues) {
      setState(() => _saveConfirmedWithIssues = true);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('有 $issueCount 个字段可能有误（橙色标出），请核对；确认无误可再点一次保存'),
        ),
      );
      return;
    }
    // 期限字段由两个日期框同步：起止日期即该字段的起止，
    // 缺一边时序列化里空着（见 formatPeriodText）。
    // 字段键按类型取（保险是 insurance_period，其余是 valid_period）。
    final periodKey = periodFieldKey(typeId);
    if (periodKey != null) {
      final periodText = formatPeriodText(_issueDate, _expiryDate);
      if (periodText.isEmpty) {
        _fields.remove(periodKey);
      } else {
        _fields[periodKey] = periodText;
      }
    }
    setState(() => _saving = true);
    try {
      DocumentRecord doc;
      final fields = Map<String, String>.from(_fields)
        ..removeWhere((_, v) => v.isEmpty);
      final confidences = Map<String, double>.from(_fieldConfidence)
        ..removeWhere((k, _) => !fields.containsKey(k));
      if (_isNew) {
        doc = await _repo.create(
          typeId: typeId,
          // 第 3 条修订：证件名称字段已去掉，新证件的 label 直接存类型名
          // （卡片标题用类型名；存量 label 原样保留）。
          // 无类型时 label 为“证件”（_typeNameOf 的中性兜底）。
          label: _typeNameOf(typeId),
          number: _numberController.text,
          issueDate: _issueDate,
          expiryDate: _expiryDate,
          notes: _notesController.text,
          fields: fields,
          fieldConfidence: confidences,
          ocrText: _ocrRawText,
          memberId: _memberId,
          sourcePdfPath: _stagedSourcePdf,
        );
      } else {
        doc = await _repo.update(widget.doc!.copyWith(
          typeId: typeId,
          label: widget.doc!.label,
          number: _numberController.text.trim(),
          issueDate: _issueDate,
          expiryDate: _expiryDate,
          notes: _notesController.text.trim(),
          fields: fields,
          fieldConfidence: confidences,
          ocrText: _ocrRawText,
          memberId: _memberId,
          sourcePdfPath: _stagedSourcePdf,
        ));
      }
      // 新照片入库（文件已在沙盒中，只需按证件 id 写数据库）。
      for (final photo in _photos) {
        if (_stagedPhotoIds.contains(photo.id)) {
          await _insertStagedPhoto(doc.id, photo);
        }
      }
      // 删除已标记的旧照片。
      for (final photo in _photosToDelete) {
        await _repo.deletePhoto(photo);
      }
      // 第 15 条：被替换掉的旧原 PDF 只在保存成功后删；
      // 暂存标记复位到保存前的值，避免返回时 _discardStaged
      // 把刚保存的原 PDF 当成未入库的暂存文件删掉。
      if (_replacedSourcePdf != null) {
        await _photoService.deleteSourcePdfFile(_replacedSourcePdf!);
        _replacedSourcePdf = null;
      }
      _stagedSourcePdf = widget.doc?.sourcePdfPath;
      // 入库完成：清空暂存标记，避免返回时误删刚保存的照片文件。
      _stagedPhotoIds.clear();
      _photosToDelete.clear();
      if (!mounted) return;
      Navigator.of(context).pop(true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _insertStagedPhoto(String docId, DocumentPhoto photo) async {
    // 暂存时用的 documentId 是临时值，入库时改成真实证件 id。
    final real = DocumentPhoto(
      id: photo.id,
      documentId: docId,
      path: photo.path,
      label: photo.label,
      createdAt: photo.createdAt,
    );
    await _repo.addStagedPhoto(real);
  }

  /// 取消时清理未入库的新照片文件，避免沙盒残留。
  /// 第 15 条：本次新暂存的原 PDF 同样清理（与记录原有的不同才删；
  /// 被替换的旧原 PDF 不在这里删——记录仍指着它，只在保存成功后删）。
  Future<void> _discardStaged() async {
    for (final photo in _photos) {
      if (_stagedPhotoIds.contains(photo.id)) {
        await _photoService.deleteFile(photo.path);
      }
    }
    final originalPdf = widget.doc?.sourcePdfPath;
    if (_stagedSourcePdf != null && _stagedSourcePdf != originalPdf) {
      await _photoService.deleteSourcePdfFile(_stagedSourcePdf!);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // 第 1 条：方向调试信息不再在界面上显示（服务侧的记录与 debugPrint
    // 保留，排障时仍可从日志里看）。
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        flexibleSpace: frostedBarBackground(context),
        title: Text(_isNew ? '添加证件' : '编辑证件',
            style: AppText.title(context)),
        actions: [
          TextButton(
            onPressed: _saving ? null : _save,
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('保存'),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : PopScope(
              canPop: true,
              onPopInvokedWithResult: (didPop, _) {
                if (didPop) _discardStaged();
              },
              child: Form(
                key: _formKey,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    // ---- 添加图片（放最上方）：拍照/选图后自动识别，
                    // 新建且未手动选类型时自动判断证件类型并预选 ----
                    GlassContainer(
                      borderRadius: 20,
                      blurSigma: 14,
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: Text(
                                  '证件上传',
                                  // 与右侧“添加”按钮字号对齐到同一大小。
                                  style: AppText.section(context).copyWith(
                                    fontSize: kPhotoSectionFontSize,
                                  ),
                                ),
                              ),
                              const Spacer(),
                              FilledButton.tonalIcon(
                                onPressed: _showAddPhotoSheet,
                                icon:
                                    const Icon(Icons.add_a_photo_outlined),
                                label: const Text(
                                  '添加',
                                  style: TextStyle(
                                    fontSize: kPhotoSectionFontSize,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Text(
                            shootingTipFor(_typeId ?? ''),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color:
                                  theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            '已添加 ${_photos.length} 张',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (_photos.isEmpty)
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(
                                border: Border.all(
                                  color: theme.colorScheme.outline
                                      .withValues(alpha: 0.3),
                                ),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: const Text(
                                '还没有照片。建议拍摄证件正反面，照片只保存在本机。',
                                textAlign: TextAlign.center,
                              ),
                            )
                          else
                            GridView.builder(
                              shrinkWrap: true,
                              physics:
                                  const NeverScrollableScrollPhysics(),
                              gridDelegate:
                                  const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 3,
                                crossAxisSpacing: 10,
                                mainAxisSpacing: 10,
                              ),
                              itemCount: _photos.length,
                              itemBuilder: (context, index) {
                                final photo = _photos[index];
                                // 点缩略图进全屏放大预览（第 4 条）；右上角删除、
                                // 左下角重新识别、左上角裁剪互不干扰。
                                return GestureDetector(
                                  onTap: () => _openPhotoViewer(index),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      ClipRRect(
                                        borderRadius:
                                            BorderRadius.circular(10),
                                        child: PhotoImage(
                                          path: photo.path,
                                          fit: BoxFit.cover,
                                        ),
                                      ),
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 3),
                                          color: Colors.black54,
                                          child: Text(
                                            photo.label,
                                            style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 12),
                                            maxLines: 1,
                                            overflow:
                                                TextOverflow.ellipsis,
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        top: 2,
                                        left: 2,
                                        child: InkWell(
                                          onTap: () => _cropPhoto(photo),
                                          child: Container(
                                            padding:
                                                const EdgeInsets.all(4),
                                            decoration: const BoxDecoration(
                                              color: Colors.black54,
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(
                                                Icons.crop_outlined,
                                                size: 16,
                                                color: Colors.white),
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        top: 2,
                                        right: 2,
                                        child: InkWell(
                                          onTap: () => _removePhoto(photo),
                                          child: Container(
                                            padding: const EdgeInsets.all(4),
                                            decoration: const BoxDecoration(
                                              color: Colors.black54,
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(Icons.close,
                                                size: 16,
                                                color: Colors.white),
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        left: 2,
                                        bottom: 24,
                                        child: InkWell(
                                          onTap: () =>
                                              _recognizePhoto(photo),
                                          child: Container(
                                            padding:
                                                const EdgeInsets.all(5),
                                            decoration: const BoxDecoration(
                                              color: Colors.black54,
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(
                                                Icons
                                                    .document_scanner_outlined,
                                                size: 16,
                                                color: Colors.white),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                          // 调试入口：最近一次识别的原始行（来源+置信度），
                          // 只在识别过后出现；文本只保存在内存里，可一键
                          // 复制发回来定位识别问题，不改变正常流程。
                          if (_ocrDebugText != null &&
                              _ocrDebugText!.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Align(
                              alignment: Alignment.centerLeft,
                              child: TextButton.icon(
                                onPressed: () => showOcrDebugDialog(
                                  context,
                                  _ocrDebugText!,
                                ),
                                icon: const Icon(
                                  Icons.text_snippet_outlined,
                                  size: 16,
                                ),
                                label: const Text(
                                  '识别原文',
                                  style: TextStyle(fontSize: 13),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    _sectionTitle(context, '证件类型'),
                    DropdownButtonFormField<String>(
                      // 类型可能由拍照识别自动改掉：用 key 强制下拉框跟随最新类型。
                      key: ValueKey('type-$_typeId'),
                      initialValue: _typeId,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      // 类型可以为空：没选时显示提示，不默认选中第一项。
                      hint: const Text('请选择证件类型'),
                      items: [
                        for (final t in _types)
                          DropdownMenuItem(value: t.id, child: Text(t.name)),
                        const DropdownMenuItem(
                          value: '__new__',
                          child: Text('+ 新建类型…'),
                        ),
                      ],
                      onChanged: (value) {
                        if (value == '__new__') {
                          _createCustomType();
                        } else {
                          setState(() {
                            _typeId = value;
                          });
                          _rebuildFieldControllers();
                        }
                      },
                    ),
                    const SizedBox(height: 20),
                    _sectionTitle(context, '所属成员'),
                    DropdownButtonFormField<String>(
                      key: ValueKey('member-$_memberId'),
                      initialValue: _memberId,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                      ),
                      items: [
                        for (final m in _members)
                          DropdownMenuItem(
                            value: m.id,
                            child: Text(
                              m.isPrimary ? '${m.name}（主成员）' : m.name,
                            ),
                          ),
                      ],
                      onChanged: (value) {
                        setState(() => _memberId = value);
                      },
                    ),
                    const SizedBox(height: 20),
                    _sectionTitle(context, '证件号码'),
                    TextFormField(
                      controller: _numberController,
                      focusNode: _numberFocus,
                      decoration: InputDecoration(
                        border: const OutlineInputBorder(),
                        hintText: '仅保存在本机，可在详情页打码显示',
                        errorText: _showFieldErrors ? _numberIssue : null,
                        suffixIcon: IconButton(
                          tooltip: '复制证件号码',
                          icon: const Icon(Icons.copy_outlined),
                          onPressed: () async {
                            final text = _numberController.text.trim();
                            if (text.isEmpty) return;
                            await Clipboard.setData(
                                ClipboardData(text: text));
                            if (!context.mounted) return;
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('已复制')),
                            );
                          },
                        ),
                      ),
                      keyboardType: TextInputType.visiblePassword,
                      // 第 5a 条：号码改动时立刻按当前值重校验，通过 Luhn 的
                      // 号码不再被旧的校验报错误标。
                      onChanged: (_) => _validateStructured(),
                    ),
                    const SizedBox(height: 20),
                    // 期限是一个字段：两个日期框中间一个横杠，
                    // [开始日期] — [结束日期]，缺的一边留空。
                    // 保险叫“保险期”，其余叫“有效期限”（字段标签即标题）。
                    _sectionTitle(
                      context,
                      _periodLabel,
                    ),
                    _periodRow(context),
                    if (_expiryDate != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          expiryText(_expiryDate),
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: theme.colorScheme.primary,
                          ),
                        ),
                      ),
                    // ---- OCR 结构化字段（第 7 条）：不再单独分“识别信息”区，
                    // 与核心字段同属一段表单；姓名字段已排最前（见 _structuredFields）。
                    if (_structuredFields.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      Text(
                        '由本机识别自动填写，可手动修改；橙色为校验出的问题，请核对',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final def in _structuredFields)
                        _structuredField(context, def),
                    ],
                    // 备注最后（第 7 条补充）。
                    const SizedBox(height: 20),
                    _sectionTitle(context, '备注'),
                    TextFormField(
                      controller: _notesController,
                      focusNode: _notesFocus,
                      maxLines: 3,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: '如：放在家里抽屉第二格',
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  /// 一个结构化字段输入框：校验有问题时整行橙色
  /// （值橙色 + 一行小字说明）。识别结果直接填入，不再区分
  /// 识别与手动输入（不标“待确认”）。
  Widget _structuredField(BuildContext context, FieldDef def) {
    final theme = Theme.of(context);
    final issue = _showFieldErrors ? _fieldIssues[def.key] : null;
    // 固定可选项字段（第 1、3 条：卡组织、卡类）用下拉选择：
    // 识别不到留空、用户手选，不猜。值直接写 _fields。
    if (def.options != null) {
      final current = _fields[def.key];
      final value =
          current != null && def.options!.contains(current) ? current : null;
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              def.label,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 6),
            DropdownButtonFormField<String>(
              value: value,
              hint: const Text('请选择'),
              items: def.options!
                  .map((o) => DropdownMenuItem(value: o, child: Text(o)))
                  .toList(),
              decoration: InputDecoration(
                border: const OutlineInputBorder(),
                errorText: issue,
                errorStyle: const TextStyle(color: Colors.orange),
              ),
              style: issue == null
                  ? null
                  : const TextStyle(color: Colors.orange),
              onChanged: (v) {
                _manuallyEditedKeys.add(def.key);
                setState(() {
                  _fields[def.key] = v ?? '';
                });
                if (_showFieldErrors) _validateStructured(showErrors: true);
              },
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                def.label,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              // 复制按钮与标签同一行、收紧到 32×28，不撑高行高。
              SizedBox(
                width: 32,
                height: 28,
                child: IconButton(
                  tooltip: '复制${def.label}',
                  padding: EdgeInsets.zero,
                  constraints:
                      const BoxConstraints.tightFor(width: 32, height: 28),
                  icon: const Icon(Icons.copy_outlined, size: 18),
                  onPressed: () async {
                    final text =
                        _fieldControllers[def.key]?.text.trim() ?? '';
                    if (text.isEmpty) return;
                    await Clipboard.setData(ClipboardData(text: text));
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('已复制')),
                    );
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          TextFormField(
            controller: _fieldControllers[def.key],
            focusNode: _fieldFocusNodes[def.key],
            // 安全码是 3~4 位数字：弹数字键盘（mobile-ui-design §9）。
            keyboardType:
                def.key == 'security_code' ? TextInputType.number : null,
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              errorText: issue,
              errorStyle: const TextStyle(color: Colors.orange),
            ),
            style: issue == null
                ? null
                : const TextStyle(color: Colors.orange),
            onChanged: (_) {
              // 用户手动改过：裁剪后重认时保留这个值（见 _applyParsed）。
              _manuallyEditedKeys.add(def.key);
              _fields[def.key] = _fieldControllers[def.key]!.text.trim();
              if (_showFieldErrors) _validateStructured(showErrors: true);
            },
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: AppText.section(context),
      ),
    );
  }

  /// 有效期限行：两个日期框中间一个横杠，[开始日期] — [结束日期]。
  /// 点框选日期；已选的日期可点 × 清除，缺的一边留空。
  Widget _periodRow(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: _dateBox(
            context,
            date: _issueDate,
            hint: '开始日期',
            onPick: () => _pickDate(isIssue: true),
            onClear: () => setState(() => _issueDate = null),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Text(
            '—',
            style: theme.textTheme.titleMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(
          child: _dateBox(
            context,
            date: _expiryDate,
            hint: '结束日期',
            onPick: () => _pickDate(isIssue: false),
            onClear: () => setState(() => _expiryDate = null),
          ),
        ),
      ],
    );
  }

  Widget _dateBox(BuildContext context, {
    required DateTime? date,
    required String hint,
    required VoidCallback onPick,
    required VoidCallback onClear,
  }) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onPick,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
        decoration: BoxDecoration(
          border: Border.all(
              color: theme.colorScheme.outline.withValues(alpha: 0.5)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                date == null ? hint : formatDate(date),
                style: theme.textTheme.bodyLarge?.copyWith(
                  color: date == null
                      ? theme.colorScheme.onSurfaceVariant
                      : theme.colorScheme.onSurface,
                ),
              ),
            ),
            if (date != null)
              InkWell(
                onTap: onClear,
                child: const Icon(Icons.clear, size: 20),
              )
            else
              const Icon(Icons.calendar_today_outlined, size: 20),
          ],
        ),
      ),
    );
  }
}

enum ImageSourceKind { camera, gallery }

/// 识别原文调试弹窗：展示最近一次识别合并后的原始文本行（含每行
/// 来源与置信度），可一键复制；只用于向开发者反馈识别问题，
/// 文本只保存在内存里、不上传、不入库。
Future<void> showOcrDebugDialog(
  BuildContext context,
  String debugText,
) async {
  await showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('识别原文'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: SelectableText(
            debugText,
            style: const TextStyle(fontSize: 13),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
        FilledButton(
          onPressed: () async {
            await Clipboard.setData(ClipboardData(text: debugText));
            if (context.mounted) {
              final messenger = ScaffoldMessenger.of(context);
              Navigator.of(context).pop();
              messenger.showSnackBar(
                const SnackBar(content: Text('已复制识别原文')),
              );
            }
          },
          child: const Text('复制'),
        ),
      ],
    ),
  );
}

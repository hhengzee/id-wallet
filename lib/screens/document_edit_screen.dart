import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../services/ocr/field_dedup.dart';
import '../services/ocr/ocr_flow.dart';
import '../services/ocr/ocr_models.dart';
import '../services/ocr/parser_base.dart';
import '../services/ocr/parser_registry.dart';
import '../services/ocr/schemas.dart';
import '../services/ocr/validators.dart';
import '../services/photo_add_flow.dart';
import '../services/photo_service.dart';
import '../utils/format.dart';
import '../widgets/glass.dart';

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

  final _labelController = TextEditingController();
  final _numberController = TextEditingController();
  final _notesController = TextEditingController();
  final _labelFocus = FocusNode();
  final _numberFocus = FocusNode();
  final _notesFocus = FocusNode();

  List<DocumentType> _types = [];
  String? _typeId;
  DateTime? _issueDate;
  DateTime? _expiryDate;

  /// 用户是否手动选过证件类型（下拉选择或新建类型）。
  /// 没手动选过时，拍照识别后自动判断类型并预选。
  bool _typeManuallySelected = false;

  /// 当前展示的照片（含已入库与新暂存的）。
  List<DocumentPhoto> _photos = [];

  /// 新暂存（未入库）的照片 id。
  final Set<String> _stagedPhotoIds = {};

  /// 待删除的已入库照片。
  final List<DocumentPhoto> _photosToDelete = [];

  /// OCR 结构化字段值（键 -> 值）。
  Map<String, String> _fields = {};

  /// 各结构化字段的识别置信度（键 -> 0~1）。
  Map<String, double> _fieldConfidence = {};

  /// 结构化字段的输入框与焦点。
  final Map<String, TextEditingController> _fieldControllers = {};
  final Map<String, FocusNode> _fieldFocusNodes = {};

  /// 各结构化字段的校验问题（键 -> 错误说明），保存时重算。
  Map<String, String?> _fieldIssues = {};

  /// 证件号码的校验问题（核心号码输入框）。
  String? _numberIssue;

  /// 是否已展示过字段校验错误（展示后才显示橙色报错）。
  bool _showFieldErrors = false;

  /// 已提示过“有字段可能有误”；再点一次保存即保存（不强制拦截）。
  bool _saveConfirmedWithIssues = false;

  /// 识别原文片段（供点选填入）。
  List<String> _ocrSegments = [];
  String? _ocrRawText;

  /// 当前获得焦点的字段键（核心字段用 'label'/'number'/'notes'）。
  String? _focusedFieldKey;

  /// 有效期限原文（用于判断用户是否改过它；改过则以它重新推导到期日）。
  String? _originalPeriodText;

  bool _loading = true;
  bool _saving = false;

  bool get _isNew => widget.doc == null;

  @override
  void initState() {
    super.initState();
    _labelFocus.addListener(() => _onFocusChanged('label', _labelFocus));
    _numberFocus.addListener(() => _onFocusChanged('number', _numberFocus));
    _notesFocus.addListener(() => _onFocusChanged('notes', _notesFocus));
    _init();
  }

  void _onFocusChanged(String key, FocusNode node) {
    if (node.hasFocus) {
      setState(() => _focusedFieldKey = key);
    } else if (_focusedFieldKey == key) {
      setState(() => _focusedFieldKey = null);
    }
  }

  Future<void> _init() async {
    final types = await _repo.getTypes();
    final doc = widget.doc;
    List<DocumentPhoto> photos = [];
    if (doc != null) {
      photos = await _repo.getPhotos(doc.id);
      _labelController.text = doc.label;
      _numberController.text = doc.number;
      _notesController.text = doc.notes;
      _issueDate = doc.issueDate;
      _expiryDate = doc.expiryDate;
      _fields = Map<String, String>.from(doc.fields);
      _fieldConfidence = Map<String, double>.from(doc.fieldConfidence);
      _ocrRawText = doc.ocrText;
      _ocrSegments = (doc.ocrText ?? '')
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      _originalPeriodText = doc.fields['valid_period'];
    }
    if (!mounted) return;
    setState(() {
      _types = types;
      _typeId = doc?.typeId ?? types.first.id;
      _photos = photos;
      _loading = false;
    });
    _rebuildFieldControllers();
  }

  @override
  void dispose() {
    _labelController.dispose();
    _numberController.dispose();
    _notesController.dispose();
    _labelFocus.dispose();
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

  /// 核心输入框已覆盖的字段键（不重复展示）。
  Set<String> get _coveredKeys {
    final typeKey = _typeId ?? '';
    return {
      if (numberFieldByType[typeKey] != null) numberFieldByType[typeKey]!,
      if (issueDateFieldByType[typeKey] != null) issueDateFieldByType[typeKey]!,
      if (expiryFieldByType[typeKey] != null &&
          expiryFieldByType[typeKey] != 'valid_period')
        expiryFieldByType[typeKey]!,
    };
  }

  /// 结构化字段（去掉核心输入框已覆盖的，以及与核心号码重复的号码类字段，
  /// 如通用“号码”与“证件号码”输入框值相同就不重复展示）。
  List<FieldDef> get _structuredFields {
    final numberNorm = normalizeFieldValue(_numberController.text);
    return _schema.where((d) {
      if (_coveredKeys.contains(d.key)) return false;
      if (numberNorm.isNotEmpty && numberFieldKeys.contains(d.key)) {
        final current = _fieldControllers[d.key]?.text ??
            _fields[d.key] ??
            '';
        if (normalizeFieldValue(current) == numberNorm) return false;
      }
      return true;
    }).toList();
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
      final controller =
          TextEditingController(text: _fields[def.key] ?? '');
      final node = FocusNode();
      node.addListener(() => _onFocusChanged(def.key, node));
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
    // 按证件类型限量：身份证等 2 张、户口本 10 张；到上限时明确提示。
    final max = maxPhotosForType(_typeId ?? '');
    final remaining = max - _photos.length;
    if (remaining <= 0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('该类型最多添加 $max 张照片')),
      );
      return;
    }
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
      await _recognizePhoto(photo);
      return;
    }
    final added = await PhotoAddFlow.pickWithProgress<List<DocumentPhoto>>(
      context,
      progressLabel: '正在从 iCloud 下载原图…',
      pick: () => _photoService.pickMultipleFromGalleryToSandbox(
        docId,
        _photos.length,
        maxCount: remaining,
      ),
    );
    if (added == null || added.isEmpty || !mounted) return;
    setState(() {
      _photos = [..._photos, ...added];
      for (final photo in added) {
        _stagedPhotoIds.add(photo.id);
      }
    });
    await _recognizePhotos(added);
  }

  /// 对多张新照片做 OCR 识别并合并到表单：只弹一次框、逐张识别后合并。
  /// 新建且未手动选过类型时，先用第一张自动判断证件类型并预选。
  Future<void> _recognizePhotos(List<DocumentPhoto> photos) async {
    if (!mounted) return;
    final paths = photos.map((p) => p.path).toList();
    if (_isNew && !_typeManuallySelected) {
      final result = await OcrFlow.recognizePhotosAutoType(
        context,
        photoPaths: paths,
        fallbackTypeKey: _typeId ?? 'id_card',
      );
      if (result == null || !mounted) return;
      if (result.typeKey != _typeId) {
        final match = _types.where((t) => t.id == result.typeKey);
        setState(() => _typeId = result.typeKey);
        if (match.isNotEmpty && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已识别为${match.first.name}')),
          );
        }
      }
      _applyParsed(result.parsed);
      return;
    }
    final typeKey = _typeId;
    if (typeKey == null || !mounted) return;
    final parsed = await OcrFlow.recognizePhotos(
      context,
      typeKey: typeKey,
      photoPaths: paths,
    );
    if (parsed == null || !mounted) return;
    _applyParsed(parsed);
  }

  /// 对一张照片做 OCR 识别并合并到表单。
  /// 新建且用户没手动选过类型时，先自动判断证件类型并预选，
  /// 再用判断出的类型解析；判断不出则用当前类型解析。
  Future<void> _recognizePhoto(DocumentPhoto photo) async {
    if (!mounted) return;
    if (_isNew && !_typeManuallySelected) {
      final result = await OcrFlow.recognizePhotoAutoType(
        context,
        photoPath: photo.path,
        fallbackTypeKey: _typeId ?? 'id_card',
      );
      if (result == null || !mounted) return;
      if (result.typeKey != _typeId) {
        final match = _types.where((t) => t.id == result.typeKey);
        setState(() => _typeId = result.typeKey);
        if (match.isNotEmpty && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('已识别为${match.first.name}')),
          );
        }
      }
      _applyParsed(result.parsed);
      return;
    }
    final typeKey = _typeId;
    if (typeKey == null || !mounted) return;
    final parsed = await OcrFlow.recognizePhoto(
      context,
      typeKey: typeKey,
      photoPath: photo.path,
    );
    if (parsed == null || !mounted) return;
    _applyParsed(parsed);
  }

  /// 把解析结果合并进当前表单（正反面多次识别时按置信度取优）。
  void _applyParsed(ParsedDocument parsed) {
    // 当前已填字段转成解析结果，与新结果合并。
    final current = ParsedDocument(
      typeKey: parsed.typeKey,
      fields: _fields.entries
          .map((e) => ParsedField(
                key: e.key,
                label: _labelFor(e.key),
                value: e.value,
                confidence: _fieldConfidence[e.key] ?? 1.0,
              ))
          .toList(),
      rawText: _ocrRawText ?? '',
      segments: _ocrSegments,
    );
    final merged = mergeParsed(current, parsed);
    // 用草稿记录把解析字段映射到核心字段（号码/签发日期/有效期至）。
    final draft = DocumentRecord(
      id: widget.doc?.id ?? 'draft',
      typeId: parsed.typeKey,
      label: _labelController.text,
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
    setState(() {
      _fields = Map<String, String>.from(applied.fields);
      _fieldConfidence = Map<String, double>.from(applied.fieldConfidence);
      _numberController.text = applied.number;
      _issueDate = applied.issueDate;
      _expiryDate = applied.expiryDate;
      _ocrRawText = applied.ocrText;
      _ocrSegments = (applied.ocrText ?? '')
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      _originalPeriodText = applied.fields['valid_period'];
    });
    _rebuildFieldControllers();
    // 识别后重新校验一次，让有问题的字段立刻标橙色。
    _validateStructured(showErrors: true);
  }

  /// 校验全部结构化字段与核心号码，返回问题数量。
  int _validateStructured({bool showErrors = false}) {
    final typeKey = _typeId ?? '';
    final issues = <String, String?>{};
    var count = 0;
    for (final def in _structuredFields) {
      final value = _fieldControllers[def.key]?.text.trim() ?? '';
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

  /// 点选识别原文片段填入字段：有焦点字段时直接填入，
  /// 否则弹出字段选择。
  Future<void> _fillFromSegment(String segment) async {
    final focused = _focusedFieldKey;
    if (focused != null) {
      _fillField(focused, segment);
      return;
    }
    final targets = <({String key, String label})>[
      (key: 'label', label: '证件名称'),
      (key: 'number', label: '证件号码'),
      for (final d in _structuredFields) (key: d.key, label: d.label),
      (key: 'notes', label: '备注'),
    ];
    final chosen = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text('填入哪个字段？',
                  style: TextStyle(fontWeight: FontWeight.w600)),
            ),
            for (final t in targets)
              ListTile(
                title: Text(t.label),
                onTap: () => Navigator.of(context).pop(t.key),
              ),
          ],
        ),
      ),
    );
    if (chosen == null) return;
    _fillField(chosen, segment);
  }

  void _fillField(String key, String value) {
    setState(() {
      if (key == 'label') {
        _labelController.text = value;
      } else if (key == 'number') {
        _numberController.text = value;
      } else if (key == 'notes') {
        _notesController.text = value;
      } else if (_fieldControllers.containsKey(key)) {
        _fieldControllers[key]!.text = value;
        _fields[key] = value;
      }
    });
    _validateStructured(showErrors: _showFieldErrors);
  }

  void _showAddPhotoSheet() {
    final max = maxPhotosForType(_typeId ?? '');
    final remaining = max - _photos.length;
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
              subtitle: Text('本次最多选 $remaining 张'),
              onTap: () {
                Navigator.of(context).pop();
                _addPhoto(ImageSourceKind.gallery);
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
      _typeManuallySelected = true;
    });
    _rebuildFieldControllers();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    if (_typeId == null) return;
    // 同步结构化字段输入框的值。
    for (final entry in _fieldControllers.entries) {
      _fields[entry.key] = entry.value.text.trim();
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
    // 用户改过有效期限时，以新期限的截止日作为到期日。
    var expiryDate = _expiryDate;
    final periodText = _fields['valid_period'];
    if (periodText != null &&
        periodText.isNotEmpty &&
        periodText != _originalPeriodText) {
      final end = periodEndFromText(periodText);
      if (end != null) expiryDate = end;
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
          typeId: _typeId!,
          label: _labelController.text,
          number: _numberController.text,
          issueDate: _issueDate,
          expiryDate: expiryDate,
          notes: _notesController.text,
          fields: fields,
          fieldConfidence: confidences,
          ocrText: _ocrRawText,
        );
      } else {
        doc = await _repo.update(widget.doc!.copyWith(
          typeId: _typeId,
          label: _labelController.text.trim(),
          number: _numberController.text.trim(),
          issueDate: _issueDate,
          expiryDate: expiryDate,
          notes: _notesController.text.trim(),
          fields: fields,
          fieldConfidence: confidences,
          ocrText: _ocrRawText,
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
  Future<void> _discardStaged() async {
    for (final photo in _photos) {
      if (_stagedPhotoIds.contains(photo.id)) {
        await _photoService.deleteFile(photo.path);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(_isNew ? '添加证件' : '编辑证件'),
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
                              _sectionTitle(context, '证件照片'),
                              const Spacer(),
                              FilledButton.tonalIcon(
                                onPressed: _showAddPhotoSheet,
                                icon:
                                    const Icon(Icons.add_a_photo_outlined),
                                label: const Text('添加照片'),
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
                            '该类型最多添加 ${maxPhotosForType(_typeId ?? '')} 张照片，已添加 ${_photos.length} 张',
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
                                return Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ClipRRect(
                                      borderRadius:
                                          BorderRadius.circular(10),
                                      child: Image.file(
                                        File(photo.path),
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
                                );
                              },
                            ),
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
                            _typeManuallySelected = true;
                          });
                          _rebuildFieldControllers();
                        }
                      },
                    ),
                    const SizedBox(height: 20),
                    _sectionTitle(context, '证件名称'),
                    TextFormField(
                      controller: _labelController,
                      focusNode: _labelFocus,
                      decoration: const InputDecoration(
                        border: OutlineInputBorder(),
                        hintText: '如：我的身份证、招商银行储蓄卡',
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? '请填写证件名称' : null,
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
                    ),
                    const SizedBox(height: 20),
                    _sectionTitle(context, '签发日期'),
                    _dateRow(context, _issueDate, '选择签发日期',
                        () => _pickDate(isIssue: true), () {
                      setState(() => _issueDate = null);
                    }),
                    const SizedBox(height: 20),
                    _sectionTitle(context, '有效期至'),
                    _dateRow(context, _expiryDate, '选择到期日期',
                        () => _pickDate(isIssue: false), () {
                      setState(() => _expiryDate = null);
                    }),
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
                    // ---- OCR 结构化字段 ----
                    if (_structuredFields.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _sectionTitle(context, '识别信息'),
                      Text(
                        '由本机识别自动填写，可手动修改；橙色小点为待确认字段',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      for (final def in _structuredFields)
                        _structuredField(context, def),
                    ],
                    // ---- 识别原文（点选填入） ----
                    if (_ocrSegments.isNotEmpty) ...[
                      const SizedBox(height: 24),
                      _sectionTitle(context, '识别原文'),
                      Text(
                        '点一段文字，可填入当前正在编辑的字段；未点中字段时可选择填入哪个字段',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          for (final segment in _ocrSegments)
                            ActionChip(
                              label: Text(
                                segment,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onPressed: () => _fillFromSegment(segment),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
    );
  }

  /// 一个结构化字段输入框：低置信度时字段旁显示橙色小点与“待确认”，
  /// 校验有问题时整行橙色（值橙色 + 一行小字说明）。
  Widget _structuredField(BuildContext context, FieldDef def) {
    final theme = Theme.of(context);
    final confidence = _fieldConfidence[def.key] ?? 1.0;
    final lowConfidence = confidence < 0.6;
    final issue = _showFieldErrors ? _fieldIssues[def.key] : null;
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
              if (lowConfidence) ...[
                const SizedBox(width: 6),
                Container(
                  width: 8,
                  height: 8,
                  decoration: const BoxDecoration(
                    color: Colors.orange,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 4),
                const Text(
                  '待确认',
                  style: TextStyle(color: Colors.orange, fontSize: 12),
                ),
              ],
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
            decoration: InputDecoration(
              border: const OutlineInputBorder(),
              errorText: issue,
              errorStyle: const TextStyle(color: Colors.orange),
            ),
            style: issue == null
                ? null
                : const TextStyle(color: Colors.orange),
            onChanged: (_) {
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
        style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
            ),
      ),
    );
  }

  Widget _dateRow(BuildContext context, DateTime? date, String hint,
      VoidCallback onPick, VoidCallback onClear) {
    final theme = Theme.of(context);
    return InkWell(
      onTap: onPick,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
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
              IconButton(
                tooltip: '清除日期',
                icon: const Icon(Icons.clear),
                onPressed: onClear,
              )
            else
              const Icon(Icons.calendar_today_outlined),
          ],
        ),
      ),
    );
  }
}

enum ImageSourceKind { camera, gallery }

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../services/ocr/field_dedup.dart';
import '../services/ocr/ocr_flow.dart';
import '../services/ocr/parser_base.dart';
import '../services/ocr/parser_registry.dart';
import '../services/ocr/schemas.dart';
import '../services/photo_add_flow.dart';
import '../services/photo_service.dart';
import '../services/photo_share.dart';
import '../utils/format.dart';
import '../widgets/apple_design.dart';
import '../widgets/document_card.dart';
import '../widgets/field_row.dart';
import '../widgets/glass.dart';
import 'document_edit_screen.dart';

/// 证件详情：上半部分像卡片的正面（渐变卡 + 信息），下半部分是证件照片。
class DocumentDetailScreen extends StatefulWidget {
  const DocumentDetailScreen({super.key, required this.doc});

  final DocumentRecord doc;

  @override
  State<DocumentDetailScreen> createState() => _DocumentDetailScreenState();
}

class _DocumentDetailScreenState extends State<DocumentDetailScreen> {
  final _repo = DocumentRepository.instance;

  late DocumentRecord _doc;
  List<DocumentPhoto> _photos = [];
  List<DocumentType> _types = [];
  bool _showNumber = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _doc = widget.doc;
    _load();
  }

  Future<void> _load() async {
    final photos = await _repo.getPhotos(_doc.id);
    final types = await _repo.getTypes();
    final fresh = await _repo.getAll();
    final updated =
        fresh.where((d) => d.id == _doc.id).toList();
    if (!mounted) return;
    setState(() {
      _photos = photos;
      _types = types;
      if (updated.isNotEmpty) _doc = updated.first;
      _loading = false;
    });
  }

  String get _typeName {
    final t = _types.where((t) => t.id == _doc.typeId);
    return t.isEmpty ? '其他' : t.first.name;
  }

  String get _typeIcon {
    final t = _types.where((t) => t.id == _doc.typeId);
    return t.isEmpty ? 'custom' : t.first.icon;
  }

  String _nextPhotoLabel() {
    if (_photos.isEmpty) return '正面';
    if (_photos.length == 1) return '反面';
    return '照片 ${_photos.length + 1}';
  }

  Future<void> _addPhoto() async {
    // 按证件类型限量：身份证等 2 张、户口本 10 张；到上限时明确提示。
    final max = maxPhotosForType(_doc.typeId);
    final remaining = max - _photos.length;
    if (remaining <= 0) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$_typeName最多添加 $max 张照片')),
      );
      return;
    }
    final kind = await showModalBottomSheet<ImageSourceKind>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.camera_alt_outlined),
              title: const Text('拍照'),
              onTap: () =>
                  Navigator.of(context).pop(ImageSourceKind.camera),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('从相册选择'),
              subtitle: Text('本次最多选 $remaining 张'),
              onTap: () =>
                  Navigator.of(context).pop(ImageSourceKind.gallery),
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
    if (kind == null) return;
    final pickedKind = kind;
    // 选图可能要等 iCloud 下载原图：显示等待状态，失败时给明确提示。
    if (pickedKind == ImageSourceKind.camera) {
      final photo = await PhotoAddFlow.pickWithProgress<DocumentPhoto>(
        context,
        progressLabel: '正在处理照片…',
        pick: () => _repo.addPhotoFromCamera(_doc.id, _nextPhotoLabel()),
      );
      await _load();
      // 新照片自动做本机 OCR 识别，结构化字段合并到本条记录。
      if (photo != null && mounted) {
        await _recognizeAddedPhotos([photo]);
      }
      return;
    }
    final added = await PhotoAddFlow.pickWithProgress<List<DocumentPhoto>>(
      context,
      progressLabel: '正在从 iCloud 下载原图…',
      pick: () => _repo.addPhotosFromGallery(
        _doc.id,
        _photos.length,
        maxCount: remaining,
      ),
    );
    await _load();
    // 新照片自动做本机 OCR 识别，结构化字段合并到本条记录。
    if (added != null && added.isNotEmpty && mounted) {
      await _recognizeAddedPhotos(added);
    }
  }

  /// 对新加的照片做 OCR 识别并合并到本条记录：
  /// 一张走单张流程，多张只弹一次框、逐张识别后合并。
  Future<void> _recognizeAddedPhotos(List<DocumentPhoto> photos) async {
    final parsed = photos.length == 1
        ? await OcrFlow.recognizePhoto(
            context,
            typeKey: _doc.typeId,
            photoPath: photos.first.path,
          )
        : await OcrFlow.recognizePhotos(
            context,
            typeKey: _doc.typeId,
            photoPaths: photos.map((p) => p.path).toList(),
          );
    if (parsed != null) {
      final updated = applyParsedToRecord(_doc, parsed);
      await _repo.update(updated);
      await _load();
    }
  }

  Future<void> _openViewer(int index) async {
    await Navigator.of(context).push(
      ApplePageRoute(
        builder: (_) => _PhotoViewer(
          photos: _photos,
          initialIndex: index,
          onPhotosChanged: _load,
        ),
      ),
    );
    _load();
  }

  Future<void> _openEdit() async {
    await Navigator.of(context).push(
      ApplePageRoute(
          builder: (_) => DocumentEditScreen(doc: _doc)),
    );
    _load();
  }

  /// 复制一段文字到剪贴板并提示。
  Future<void> _copyText(String value) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制')),
    );
  }

  /// 复制全部信息：核心字段 + 去重后的识别字段，一行一条“标签：值”。
  Future<void> _copyAll() async {
    final lines = <String>[
      '证件类型：$_typeName',
      '证件名称：${_doc.label}',
      if (_doc.number.isNotEmpty) '证件号码：${_doc.number}',
      if (_doc.issueDate != null || _doc.expiryDate != null)
        '有效期限：${formatPeriodRange(validityStartOf(issueDate: _doc.issueDate, periodText: _doc.fields['valid_period']), _doc.expiryDate)}',
      if (_doc.notes.isNotEmpty) '备注：${_doc.notes}',
    ];
    for (final row in _dedupedOcrRows()) {
      lines.add('${row.label}：${row.value}');
    }
    await _copyText(lines.join('\n'));
  }

  /// 去重后的 OCR 字段行：类型号码字段与核心号码重复时去掉，
  /// 号码类字段值相同时只留标签更具体的；核心行已展示的字段
  /// （号码、签发日期、有效期限）不再重复出现。
  List<DisplayFieldRow> _dedupedOcrRows() {
    final schema =
        documentFieldSchemas[_doc.typeId] ?? genericFieldSchema;
    final covered = coreCoveredFieldKeys(_doc.typeId);
    final rows = <DisplayFieldRow>[];
    for (final def in schema) {
      if (covered.contains(def.key)) continue;
      final value = _doc.fields[def.key];
      if (value == null || value.isEmpty) continue;
      rows.add((
        key: def.key,
        label: def.label,
        value: displayFieldValue(def.kind, value),
      ));
    }
    for (final entry in _doc.fields.entries) {
      if (schema.any((d) => d.key == entry.key)) continue;
      if (covered.contains(entry.key)) continue;
      if (entry.value.isEmpty) continue;
      rows.add((key: entry.key, label: entry.key, value: entry.value));
    }
    return dedupeDisplayFields(
      rows,
      typeKey: _doc.typeId,
      coreNumber: _doc.number,
    );
  }

  Future<void> _deleteDoc() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这张证件？'),
        content: Text('将同时删除「${_doc.label}」的全部照片，此操作无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm != true || !mounted) return;
    await _repo.delete(_doc);
    if (!mounted) return;
    Navigator.of(context).pop(true);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        surfaceTintColor: Colors.transparent,
        flexibleSpace: frostedBarBackground(context),
        title: Text(_doc.label, style: AppText.title(context)),
        actions: [
          Builder(
            builder: (buttonContext) => IconButton(
              tooltip: '分享照片',
              icon: const Icon(Icons.share_outlined),
              onPressed: _photos.isEmpty
                  ? null
                  : () => PhotoShare.sharePhotos(
                        buttonContext,
                        _photos.map((p) => p.path).toList(),
                        subject: _doc.label,
                      ),
            ),
          ),
          IconButton(
            tooltip: '编辑',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _openEdit,
          ),
          IconButton(
            tooltip: '删除',
            icon: const Icon(Icons.delete_outlined),
            onPressed: _deleteDoc,
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
              children: [
                // 卡片正面。
                WalletCard(
                  doc: _doc,
                  typeName: _typeName,
                  typeIcon: _typeIcon,
                  title: _doc.label,
                  showNumber: _showNumber,
                  heroTag: 'card-${_doc.id}',
                ),
                const SizedBox(height: 20),
                // 信息列表（iOS 分组列表风格）。
                _infoCard(context, [
                  FieldRow(
                    label: '证件类型',
                    value: _typeName,
                    onCopy: () => _copyText(_typeName),
                  ),
                  FieldRow(
                    label: '证件名称',
                    value: _doc.label,
                    onCopy: () => _copyText(_doc.label),
                  ),
                  FieldRow(
                    label: '证件号码',
                    value: _showNumber
                        ? (_doc.number.isEmpty ? '未填写' : _doc.number)
                        : maskNumber(_doc.number),
                    onCopy: _doc.number.isEmpty
                        ? null
                        : () => _copyText(_doc.number),
                    trailing: _doc.number.isEmpty
                        ? null
                        : FieldRow.compactIconButton(
                            tooltip: _showNumber ? '隐藏号码' : '显示号码',
                            icon: _showNumber
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            onPressed: () => setState(
                                () => _showNumber = !_showNumber),
                          ),
                  ),
                  // 有效期限是一个字段：[开始日期] — [结束日期]。
                  FieldRow(
                    label: '有效期限',
                    value: formatPeriodRange(
                      validityStartOf(
                        issueDate: _doc.issueDate,
                        periodText: _doc.fields['valid_period'],
                      ),
                      _doc.expiryDate,
                    ),
                    onCopy: (_doc.issueDate == null &&
                            _doc.expiryDate == null)
                        ? null
                        : () => _copyText(formatPeriodRange(
                              validityStartOf(
                                issueDate: _doc.issueDate,
                                periodText: _doc.fields['valid_period'],
                              ),
                              _doc.expiryDate,
                            )),
                    valueColor: _doc.isExpiringSoon
                        ? theme.colorScheme.error
                        : null,
                    subValue: _doc.expiryDate == null
                        ? null
                        : expiryText(_doc.expiryDate),
                  ),
                  if (_doc.notes.isNotEmpty)
                    FieldRow(
                      label: '备注',
                      value: _doc.notes,
                      onCopy: () => _copyText(_doc.notes),
                    ),
                ]),
                // OCR 结构化识别字段（有问题的字段橙色报错）。
                if (_doc.fields.isNotEmpty) ...[
                  const SizedBox(height: 24),
                  Text(
                    '识别信息',
                    style: AppText.headline(context),
                  ),
                  const SizedBox(height: 12),
                  _infoCard(context, [
                    for (final entry in _ocrFieldRows()) entry,
                  ]),
                ],
                const SizedBox(height: 20),
                // 信息列表最下方的“复制全部 / 修改”按钮。
                Row(
                  children: [
                    Expanded(
                      child: GlassButton(
                        label: '复制全部',
                        icon: Icons.copy_outlined,
                        onPressed: _copyAll,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: _openEdit,
                        icon: const Icon(Icons.edit_outlined),
                        label: const Text('修改'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Text(
                      '证件照片',
                      style: AppText.headline(context),
                    ),
                    const Spacer(),
                    Text(
                      '最多 ${maxPhotosForType(_doc.typeId)} 张 · 已添加 ${_photos.length} 张',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: _addPhoto,
                      icon: const Icon(Icons.add_a_photo_outlined),
                      label: const Text('添加照片'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                if (_photos.isEmpty)
                  const GlassContainer(
                    borderRadius: 14,
                    blurSigma: 14,
                    padding: EdgeInsets.all(20),
                    child: Text(
                      '还没有照片。建议拍摄证件正反面，照片只保存在本机。',
                      textAlign: TextAlign.center,
                    ),
                  )
                else
                  GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 10,
                      mainAxisSpacing: 10,
                    ),
                    itemCount: _photos.length,
                    itemBuilder: (context, index) {
                      final photo = _photos[index];
                      return InkWell(
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => _openViewer(index),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(10),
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
                                      color: Colors.white, fontSize: 12),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
              ],
            ),
    );
  }

  /// OCR 识别字段行（按类型字段顺序，已去重）：值有问题时整行橙色
  /// （数据校验，不是识别区分；识别结果直接填入，不标“待确认”）。
  List<Widget> _ocrFieldRows() {
    final schema =
        documentFieldSchemas[_doc.typeId] ?? genericFieldSchema;
    final rows = <Widget>[];
    for (final row in _dedupedOcrRows()) {
      final def = schema.where((d) => d.key == row.key).firstOrNull;
      final issue = def == null
          ? null
          : validateParsedValue(_doc.typeId, def, row.value);
      rows.add(FieldRow(
        label: row.label,
        value: row.value,
        issue: issue,
        onCopy: () => _copyText(row.value),
      ));
    }
    return rows;
  }

  Widget _infoCard(BuildContext context, List<Widget> rows) {
    return GlassContainer(
      borderRadius: 14,
      blurSigma: 14,
      child: Column(children: rows),
    );
  }
}

/// 照片全屏查看：左右滑动切换，双指缩放，支持改标注与删除。
class _PhotoViewer extends StatefulWidget {
  const _PhotoViewer({
    required this.photos,
    required this.initialIndex,
    required this.onPhotosChanged,
  });

  final List<DocumentPhoto> photos;
  final int initialIndex;
  final VoidCallback onPhotosChanged;

  @override
  State<_PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<_PhotoViewer> {
  final _repo = DocumentRepository.instance;
  late final PageController _controller;
  late int _index;

  @override
  void initState() {
    super.initState();
    _index = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  List<DocumentPhoto> get _photos => widget.photos;

  Future<void> _rename() async {
    final photo = _photos[_index];
    final controller = TextEditingController(text: photo.label);
    final label = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('照片标注'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 10,
          decoration: const InputDecoration(hintText: '如：正面、反面'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(context).pop(controller.text.trim()),
            child: const Text('保存'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (label == null || label.isEmpty) return;
    await _repo.renamePhoto(photo, label);
    widget.onPhotosChanged();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _delete() async {
    final photo = _photos[_index];
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('删除这张照片？'),
        content: const Text('照片文件将从本机删除，无法恢复。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    await _repo.deletePhoto(photo);
    widget.onPhotosChanged();
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _shareCurrent(BuildContext buttonContext) async {
    final photo = _photos[_index];
    await PhotoShare.sharePhotos(buttonContext, [photo.path]);
  }

  Future<void> _saveCurrent() async {
    final photo = _photos[_index];
    try {
      final saved = await PhotoShare.saveToAlbum(photo.path);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(saved
              ? '已保存到相册'
              : '没有相册写入权限，请在系统设置里允许后重试'),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('保存失败，请重试')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
        title: Text('${_index + 1} / ${_photos.length}'),
        actions: [
          Builder(
            builder: (buttonContext) => IconButton(
              tooltip: '分享',
              icon: const Icon(Icons.share_outlined),
              onPressed: () => _shareCurrent(buttonContext),
            ),
          ),
          IconButton(
            tooltip: '保存到相册',
            icon: const Icon(Icons.download_outlined),
            onPressed: _saveCurrent,
          ),
          IconButton(
            tooltip: '改标注',
            icon: const Icon(Icons.edit_outlined),
            onPressed: _rename,
          ),
          IconButton(
            tooltip: '删除',
            icon: const Icon(Icons.delete_outlined),
            onPressed: _delete,
          ),
        ],
      ),
      body: PageView.builder(
        controller: _controller,
        itemCount: _photos.length,
        onPageChanged: (i) => setState(() => _index = i),
        itemBuilder: (context, i) {
          final photo = _photos[i];
          return Column(
            children: [
              Expanded(
                child: InteractiveViewer(
                  minScale: 1,
                  maxScale: 4,
                  child: Center(
                    child: Image.file(File(photo.path)),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 32, top: 8),
                child: Text(
                  photo.label,
                  style: const TextStyle(color: Colors.white70, fontSize: 15),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

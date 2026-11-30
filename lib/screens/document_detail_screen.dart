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
import '../widgets/photo_image.dart';
import 'document_edit_screen.dart';
import 'photo_viewer.dart';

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

  /// 安全码默认打码（第 2 条）：与证件号码同款眼睛切换。
  bool _showSecurityCode = false;
  bool _loading = true;

  /// 期限区段标题与期限字段文本（第 7 条）：有期限字段的类型用该字段
  /// 的标签（保险“保险期”，其余“有效期限”）；没有期限字段的类型
  /// 仍显示“有效期限”、取数为空（只按 issueDate/expiryDate 展示）。
  String get _periodLabel {
    final key = periodFieldKey(_doc.typeId);
    if (key == null) return '有效期限';
    return defOf(_doc.typeId, key).label;
  }

  String? get _periodText {
    final key = periodFieldKey(_doc.typeId);
    if (key == null) return null;
    return _doc.fields[key];
  }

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
        builder: (_) => PhotoViewer(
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

  /// 分享原 PDF（第 15 条）：调起系统分享菜单，用户可在里面选
  /// “图书”/“文件”等打开查看，或发给别人；没有原 PDF 的证件
  /// 不显示入口。文件已不在本机时明确提示，不静默无反应。
  Future<void> _shareSourcePdf() async {
    final stored = _doc.sourcePdfPath;
    if (stored == null) return;
    final path = await PhotoService.instance.resolveSourcePdfPath(stored);
    if (!mounted) return;
    final exists = await File(path).exists();
    if (!mounted) return;
    if (!exists) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('原 PDF 文件已不在本机')),
      );
      return;
    }
    await PhotoShare.sharePhotos(context, [path], subject: '原 PDF');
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

  /// 复制全部信息：合并后的字段列表，一行一条“标签：值”
  /// （姓名最前、备注最后；不含证件类型与证件名称，与界面列表一致）。
  Future<void> _copyAll() async {
    final lines = <String>[];
    final ocrRows = _dedupedOcrRows();
    final nameKey = primaryNameFieldByType[_doc.typeId];
    final nameRow = nameKey == null
        ? null
        : ocrRows.where((r) => r.key == nameKey).firstOrNull;
    if (nameRow != null) lines.add('${nameRow.label}：${nameRow.value}');
    if (_doc.number.isNotEmpty) lines.add('证件号码：${_doc.number}');
    if (_doc.issueDate != null || _doc.expiryDate != null)
      lines.add(
          '$_periodLabel：${formatPeriodRange(validityStartOf(issueDate: _doc.issueDate, periodText: _periodText), _doc.expiryDate)}');
    for (final row in ocrRows) {
      if (row.key == nameKey) continue;
      lines.add('${row.label}：${row.value}');
    }
    if (_doc.notes.isNotEmpty) lines.add('备注：${_doc.notes}');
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
        content: const Text('删除后不会立即销毁，可在 30 天内在设置－最近删除中恢复。'),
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
    // 合并后的字段顺序（第 7 条 + 10:13/10:16 补充）：姓名最前，其次
    // 证件号码、有效期限，其余识别字段按 schema 顺序，备注最后。
    final ocrRows = _dedupedOcrRows();
    final nameKey = primaryNameFieldByType[_doc.typeId];
    final nameRow = nameKey == null
        ? null
        : ocrRows.where((r) => r.key == nameKey).firstOrNull;
    final restRows = ocrRows.where((r) => r.key != nameKey).toList();
    // 第 10 条：顶部导航栏改成长条悬浮玻璃（与首页顶部按钮同款），
    // 浮在内容上方；内容滚动时玻璃条不动（Stack 上层 + 内容顶部留空）。
    final topPadding = MediaQuery.paddingOf(context).top;
    return Scaffold(
      body: Stack(
        children: [
          _loading
              ? const Center(child: CircularProgressIndicator())
              : ListView(
                  padding: EdgeInsets.fromLTRB(16, topPadding + 72, 16, 32),
                  children: [
                    // 卡片正面。
                    WalletCard(
                      doc: _doc,
                      typeName: _typeName,
                      typeIcon: _typeIcon,
                      showNumber: _showNumber,
                  heroTag: 'card-${_doc.id}',
                ),
                const SizedBox(height: 20),
                // 信息列表（iOS 分组列表风格；第 7 条）：核心字段与识别字段
                // 合并成一段连续列表，不再分“识别信息”区；姓名最前，其次
                // 证件号码、有效期限，其余识别字段按 schema 顺序，备注最后；
                // 证件类型不显示（卡片上已有），证件名称字段已去掉。
                _infoCard(context, [
                  if (nameRow != null) _ocrFieldRowWidget(nameRow),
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
                  // 期限是一个字段：[开始日期] — [结束日期]。
                  // 标题与取数按类型走 periodFieldKey：保险叫“保险期”
                  // （insurance_period），其余叫“有效期限”。
                  FieldRow(
                    label: _periodLabel,
                    value: formatPeriodRange(
                      validityStartOf(
                        issueDate: _doc.issueDate,
                        periodText: _periodText,
                      ),
                      _doc.expiryDate,
                    ),
                    onCopy: (_doc.issueDate == null &&
                            _doc.expiryDate == null)
                        ? null
                        : () => _copyText(formatPeriodRange(
                              validityStartOf(
                                issueDate: _doc.issueDate,
                                periodText: _periodText,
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
                  for (final row in restRows) _ocrFieldRowWidget(row),
                  if (_doc.notes.isNotEmpty)
                    FieldRow(
                      label: '备注',
                      value: _doc.notes,
                      onCopy: () => _copyText(_doc.notes),
                    ),
                ]),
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
                      '证件上传',
                      // 与右侧“添加”按钮字号对齐到同一大小。
                      style: AppText.headline(context).copyWith(
                        fontSize: kPhotoSectionFontSize,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '已添加 ${_photos.length} 张',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonalIcon(
                      onPressed: _addPhoto,
                      icon: const Icon(Icons.add_a_photo_outlined),
                      label: const Text(
                        '添加',
                        style: TextStyle(
                          fontSize: kPhotoSectionFontSize,
                        ),
                      ),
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
                // 第 15 条：原 PDF 入口（只在上传过 PDF 的证件上显示）。
                // 渲染图仍是证件照片；原 PDF 走系统分享菜单打开或分享。
                if (_doc.sourcePdfPath != null) ...[
                  const SizedBox(height: 16),
                  GlassContainer(
                    borderRadius: 14,
                    blurSigma: 14,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 8),
                    child: Row(
                      children: [
                        const Icon(Icons.picture_as_pdf_outlined),
                        const SizedBox(width: 12),
                        const Expanded(child: Text('原 PDF 文件')),
                        FilledButton.tonalIcon(
                          onPressed: _shareSourcePdf,
                          icon: const Icon(Icons.share_outlined),
                          label: const Text('分享'),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          // 顶部悬浮玻璃长条（第 10 条）：浮在内容上方，滚动时不动。
          Positioned(
            top: topPadding + 8,
            left: 12,
            right: 12,
            child: FloatingGlassBar(
              title: _typeName,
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
                              subject: _typeName,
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
          ),
        ],
      ),
    );
  }

  /// 一行 OCR 识别字段（按类型字段顺序，已去重）：值有问题时整行橙色
  /// （数据校验，不是识别区分；识别结果直接填入，不标“待确认”）。
  /// 安全码（第 2 条）默认打码，点眼睛才显示明文，复制仍复制原值。
  Widget _ocrFieldRowWidget(DisplayFieldRow row) {
    final schema =
        documentFieldSchemas[_doc.typeId] ?? genericFieldSchema;
    final def = schema.where((d) => d.key == row.key).firstOrNull;
    final issue = def == null
        ? null
        : validateParsedValue(_doc.typeId, def, row.value);
    if (row.key == 'security_code') {
      return FieldRow(
        label: row.label,
        value: _showSecurityCode ? row.value : '•' * row.value.length,
        issue: issue,
        onCopy: () => _copyText(row.value),
        trailing: FieldRow.compactIconButton(
          tooltip: _showSecurityCode ? '隐藏安全码' : '显示安全码',
          icon: _showSecurityCode
              ? Icons.visibility_off_outlined
              : Icons.visibility_outlined,
          onPressed: () =>
              setState(() => _showSecurityCode = !_showSecurityCode),
        ),
      );
    }
    return FieldRow(
      label: row.label,
      value: row.value,
      issue: issue,
      onCopy: () => _copyText(row.value),
    );
  }

  Widget _infoCard(BuildContext context, List<Widget> rows) {
    return GlassContainer(
      borderRadius: 14,
      blurSigma: 14,
      child: Column(children: rows),
    );
  }
}

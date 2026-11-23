import 'dart:io';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../services/ocr/field_dedup.dart';
import '../services/ocr/schemas.dart';
import '../utils/format.dart';
import '../widgets/apple_design.dart';
import '../widgets/document_card.dart';
import '../widgets/field_row.dart';
import '../widgets/glass.dart';
import 'document_detail_screen.dart';
import 'document_edit_screen.dart';
import 'settings_screen.dart';

/// 首页：苹果钱包式卡片堆叠。
///
/// - 未点开：证件竖向层叠，每张卡露出上半部分，左上角显示“持有人姓名 + 证件类型”；
/// - 上下滑动时卡片跟随滚动，靠近屏幕边缘的卡片轻微缩小、位移（视差过渡）；
/// - 点开一张：该卡移到上方展开，下方显示信息面板（字段列表、可复制），
///   其余卡片收拢到堆叠下方、只露出标题边缘；再点一次或按返回收起。
/// 卡片本身为液态玻璃风格，按证件类型配色。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const double _cardHeight = 200;
  static const double _peekHeight = 76;

  /// 展开时其余卡片露出的边缘高度（刚好露出标题行）。
  static const double _edgeHeight = 48;

  /// 展开信息面板的固定高度（内容多时内部滚动）。
  static const double _infoHeight = 340;

  /// 展开面板有照片时额外加高的高度（照片横滑区 128 + 指示行与间距）。
  static const double _photoStripHeight = 160;
  static const double _stackGap = 12;

  final _repo = DocumentRepository.instance;
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  final _stackKey = GlobalKey();

  List<DocumentType> _types = [];
  List<DocumentRecord> _docs = [];
  List<DocumentRecord> _expiring = [];

  /// 各证件的照片张数（展开面板有照片时加高，供自适应面板高度用）。
  Map<String, int> _photoCounts = {};
  String _query = '';
  String? _selectedTypeId; // null = 全部
  bool _expiringOnly = false;
  bool _loading = true;

  /// 当前展开的证件 id；null 表示堆叠状态。
  String? _expandedDocId;

  /// 卡片堆叠在屏幕上的位置（滚动缩放动效用，布局变化后重新测量）。
  double? _stackOriginY;
  double _stackOriginOffset = 0;

  @override
  void initState() {
    super.initState();
    _load();
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureStackOrigin());
  }

  @override
  void dispose() {
    _searchController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final types = await _repo.getTypes();
    final docs = _query.isEmpty
        ? await _repo.getAll()
        : await _repo.search(_query);
    final expiring = await _repo.getExpiringSoon();
    final counts = <String, int>{};
    for (final d in docs) {
      counts[d.id] = (await _repo.getPhotos(d.id)).length;
    }
    if (!mounted) return;
    setState(() {
      _types = types;
      _docs = docs;
      _expiring = expiring;
      _photoCounts = counts;
      _loading = false;
      // 展开的证件被删掉或筛掉后，回到堆叠状态。
      if (_expandedDocId != null &&
          !docs.any((d) => d.id == _expandedDocId)) {
        _expandedDocId = null;
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureStackOrigin());
  }

  void _measureStackOrigin() {
    final box = _stackKey.currentContext?.findRenderObject();
    if (box is! RenderBox || !box.hasSize) return;
    final y = box.localToGlobal(Offset.zero).dy;
    final offset =
        _scrollController.hasClients ? _scrollController.offset : 0.0;
    if (_stackOriginY == y && _stackOriginOffset == offset) return;
    setState(() {
      _stackOriginY = y;
      _stackOriginOffset = offset;
    });
  }

  List<DocumentRecord> get _visibleDocs {
    var list = _docs;
    if (_expiringOnly) {
      final ids = _expiring.map((d) => d.id).toSet();
      list = list.where((d) => ids.contains(d.id)).toList();
    }
    if (_selectedTypeId != null) {
      list = list.where((d) => d.typeId == _selectedTypeId).toList();
    }
    return list;
  }

  String _typeName(String typeId) {
    final t = _types.where((t) => t.id == typeId);
    return t.isEmpty ? '其他' : t.first.name;
  }

  String _typeIcon(String typeId) {
    final t = _types.where((t) => t.id == typeId);
    return t.isEmpty ? 'custom' : t.first.icon;
  }

  /// 卡片左上角主信息：持有人姓名 + 证件类型；没有识别到姓名时用证件名称。
  String _cardTitle(DocumentRecord doc) =>
      cardTitleFor(doc, _typeName(doc.typeId));

  void _toggleExpand(DocumentRecord doc) {
    setState(() {
      _expandedDocId =
          _expandedDocId == doc.id ? null : doc.id;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureStackOrigin());
  }

  void _collapse() {
    if (_expandedDocId == null) return;
    setState(() => _expandedDocId = null);
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureStackOrigin());
  }

  Future<void> _openDetail(DocumentRecord doc) async {
    await Navigator.of(context).push(
      ApplePageRoute(builder: (_) => DocumentDetailScreen(doc: doc)),
    );
    _load();
  }

  Future<void> _openAdd() async {
    await Navigator.of(context).push(
      ApplePageRoute(builder: (_) => const DocumentEditScreen()),
    );
    _load();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      ApplePageRoute(builder: (_) => const SettingsScreen()),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = _visibleDocs;

    return PopScope(
      // 展开时按返回先收起，不直接退出。
      canPop: _expandedDocId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _collapse();
      },
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: GlassBackground(
          child: CustomScrollView(
            controller: _scrollController,
            slivers: [
              // 标准高度标题栏（不用 large：large 标题太靠下、上方留白太多）。
              // 磨砂栏：半透明底色 + 高斯模糊，内容在其下滚动时透出。
              SliverAppBar(
                pinned: true,
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                flexibleSpace: frostedBarBackground(context),
                title: Text('证件收纳', style: AppText.title(context)),
                actions: [
                  IconButton(
                    tooltip: '设置',
                    icon: const Icon(Icons.settings_outlined),
                    onPressed: _openSettings,
                  ),
                  IconButton(
                    tooltip: '添加证件',
                    icon: const Icon(Icons.add),
                    onPressed: _openAdd,
                  ),
                ],
              ),
              // 搜索框。
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: CupertinoSearchTextField(
                    controller: _searchController,
                    placeholder: '搜索证件名称或号码',
                    onChanged: (value) {
                      setState(() => _query = value);
                      _load();
                    },
                  ),
                ),
              ),
              // 即将到期提醒条（玻璃质感提示卡）。
              if (_expiring.isNotEmpty && _query.isEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                    child: PressScale(
                      child: GlassContainer(
                      borderRadius: 14,
                      blurSigma: 14,
                      tint: theme.colorScheme.errorContainer,
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () {
                            setState(() {
                              _expiringOnly = !_expiringOnly;
                              if (_expiringOnly) _selectedTypeId = null;
                            });
                            WidgetsBinding.instance.addPostFrameCallback(
                                (_) => _measureStackOrigin());
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 12),
                            child: Row(
                              children: [
                                Icon(Icons.warning_amber_rounded,
                                    color: theme.colorScheme.onErrorContainer,
                                    size: 20),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    _expiringOnly
                                        ? '正在只看即将到期的证件，点一下恢复全部'
                                        : '${_expiring.length} 张证件即将到期',
                                    style: theme.textTheme.bodyMedium
                                        ?.copyWith(
                                      color: theme
                                          .colorScheme.onErrorContainer,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                Icon(
                                  _expiringOnly
                                      ? Icons.close
                                      : Icons.chevron_right,
                                  color: theme.colorScheme.onErrorContainer,
                                  size: 20,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    ),
                  ),
                ),
              // 类型筛选。
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 40,
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      _filterChip(context, null, '全部', _docs.length),
                      for (final t in _types)
                        _filterChip(
                          context,
                          t.id,
                          t.name,
                          _docs.where((d) => d.typeId == t.id).length,
                        ),
                    ],
                  ),
                ),
              ),
              const SliverToBoxAdapter(child: SizedBox(height: 12)),
              // 卡片堆叠。
              if (_loading)
                const SliverFillRemaining(
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (visible.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.credit_card_outlined,
                            size: 64,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            _query.isNotEmpty || _expiringOnly
                                ? '没有找到相关证件'
                                : '钱包还是空的',
                            style: theme.textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _query.isNotEmpty || _expiringOnly
                                ? '换个条件试试'
                                : '点右上角 + 添加你的第一张证件',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
                    child: _CardStack(
                      key: _stackKey,
                      docs: visible,
                      cardHeight: _cardHeight,
                      peekHeight: _peekHeight,
                      edgeHeight: _edgeHeight,
                      // 展开的证件有照片时，信息面板加高一截放照片横滑区。
                      infoHeight: _infoHeight +
                          ((_photoCounts[_expandedDocId] ?? 0) > 0
                              ? _photoStripHeight
                              : 0),
                      gap: _stackGap,
                      expandedDocId: _expandedDocId,
                      typeName: _typeName,
                      typeIcon: _typeIcon,
                      cardTitle: _cardTitle,
                      scrollController: _scrollController,
                      stackOriginY: _stackOriginY,
                      stackOriginOffset: _stackOriginOffset,
                      onTapCard: _toggleExpand,
                      onCollapse: _collapse,
                      onOpenDetail: _openDetail,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterChip(
      BuildContext context, String? typeId, String label, int count) {
    final selected = _selectedTypeId == typeId && !_expiringOnly;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: FilterChip(
        selected: selected,
        label: Text(count > 0 ? '$label（$count）' : label),
        onSelected: (_) {
          setState(() {
            _selectedTypeId = typeId;
            _expiringOnly = false;
          });
        },
      ),
    );
  }
}

/// 苹果钱包式卡片堆叠：Stack + 弹簧驱动实现展开/收起动效；
/// 滚动时按卡片在屏幕中的位置做轻微缩放与视差位移。
///
/// 动效（apple-design Skill）：展开高度与各卡的 top 位置都由
/// [SpringValue]（临界阻尼弹簧、响应 0.35s）驱动——点另一张卡
/// 切换展开目标时，每张卡都从当前位置起跳、带上当前速度；
/// 信息面板入场用 [SpringAppear]（淡入 + 从 0.96 放大）。
class _CardStack extends StatelessWidget {
  const _CardStack({
    super.key,
    required this.docs,
    required this.cardHeight,
    required this.peekHeight,
    required this.edgeHeight,
    required this.infoHeight,
    required this.gap,
    required this.expandedDocId,
    required this.typeName,
    required this.typeIcon,
    required this.cardTitle,
    required this.scrollController,
    required this.stackOriginY,
    required this.stackOriginOffset,
    required this.onTapCard,
    required this.onCollapse,
    required this.onOpenDetail,
  });

  final List<DocumentRecord> docs;
  final double cardHeight;
  final double peekHeight;
  final double edgeHeight;
  final double infoHeight;
  final double gap;
  final String? expandedDocId;
  final String Function(String) typeName;
  final String Function(String) typeIcon;
  final String Function(DocumentRecord) cardTitle;
  final ScrollController scrollController;
  final double? stackOriginY;
  final double stackOriginOffset;
  final ValueChanged<DocumentRecord> onTapCard;
  final VoidCallback onCollapse;
  final ValueChanged<DocumentRecord> onOpenDetail;

  bool get _expanded => expandedDocId != null;

  int get _expandedIndex {
    if (expandedDocId == null) return -1;
    final i = docs.indexWhere((d) => d.id == expandedDocId);
    return i < 0 ? -1 : i;
  }

  double get _collapsedHeight =>
      (docs.length - 1) * peekHeight + cardHeight;

  double get _infoTop => cardHeight + gap;

  double get _expandedHeight {
    final others = docs.length - 1;
    return _infoTop + infoHeight + gap + others * edgeHeight;
  }

  /// 某张卡在当前状态下的目标 top。
  double _cardTop(int index) {
    if (!_expanded) return index * peekHeight;
    if (index == _expandedIndex) return 0;
    // 其余卡按原顺序收拢到信息面板下方，只露出标题边缘。
    var k = 0;
    for (var i = 0; i < docs.length; i++) {
      if (i == _expandedIndex) continue;
      if (i == index) break;
      k++;
    }
    return _infoTop + infoHeight + gap + k * edgeHeight;
  }

  @override
  Widget build(BuildContext context) {
    final expandedDoc = _expanded
        ? docs[_expandedIndex]
        : null;
    return AnimatedBuilder(
      animation: scrollController,
      builder: (context, _) {
        final offset =
            scrollController.hasClients ? scrollController.offset : 0.0;
        final viewportHeight = MediaQuery.of(context).size.height;
        final originY = stackOriginY;
        final totalHeight = _expanded ? _expandedHeight : _collapsedHeight;
        return SpringValue(
          value: totalHeight,
          builder: (context, height, child) =>
              SizedBox(height: height, child: child),
          child: Stack(
            children: [
              // 先放非选中卡（按原顺序倒序，后放的在上层），最后放选中卡。
              for (var i = docs.length - 1; i >= 0; i--)
                if (i != _expandedIndex)
                  _positionedCard(context, i, offset, viewportHeight,
                      originY),
              if (expandedDoc != null)
                _positionedCard(context, _expandedIndex, offset,
                    viewportHeight, originY),
              // 展开信息面板：入场用弹簧淡入 + 从 0.96 放大；收起时随卡片复位消失。
              if (expandedDoc != null)
                Positioned(
                  top: _infoTop,
                  left: 0,
                  right: 0,
                  height: infoHeight,
                  child: SpringAppear(
                    child: _ExpandedInfo(
                      doc: expandedDoc,
                      typeName: typeName(expandedDoc.typeId),
                      onOpenDetail: () => onOpenDetail(expandedDoc),
                      onCollapse: onCollapse,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _positionedCard(
    BuildContext context,
    int index,
    double offset,
    double viewportHeight,
    double? originY,
  ) {
    final doc = docs[index];
    final top = _cardTop(index);
    // 滚动动效（仅堆叠状态）：卡片离屏幕中心越远，缩放越小、位移越大。
    var scale = 1.0;
    var translateY = 0.0;
    if (!_expanded && originY != null && viewportHeight > 0) {
      final cardCenterY =
          originY - (offset - stackOriginOffset) + top + cardHeight / 2;
      final dist = (cardCenterY - viewportHeight / 2).abs();
      final f = (dist / viewportHeight).clamp(0.0, 1.0);
      scale = 1.0 - f * 0.06;
      translateY = ((cardCenterY - viewportHeight / 2) * 0.02)
          .clamp(-8.0, 8.0);
    }
    return SpringValue(
      value: top,
      builder: (context, topValue, child) => Positioned(
        top: topValue,
        left: 0,
        right: 0,
        height: cardHeight,
        child: child!,
      ),
      child: Transform.translate(
        offset: Offset(0, translateY),
        child: Transform.scale(
          scale: scale,
          alignment: Alignment.center,
          // 按下即时反馈（Listener 直接收指针按下事件，不等手势裁决）。
          child: PressScale(
            child: WalletCard(
              doc: doc,
              typeName: typeName(doc.typeId),
              typeIcon: typeIcon(doc.typeId),
              title: cardTitle(doc),
              heroTag: 'card-${doc.id}',
              onTap: () => onTapCard(doc),
            ),
          ),
        ),
      ),
    );
  }
}

/// 展开后显示在卡片下方的信息面板：字段列表（可单项复制）+ 操作按钮。
class _ExpandedInfo extends StatefulWidget {
  const _ExpandedInfo({
    required this.doc,
    required this.typeName,
    required this.onOpenDetail,
    required this.onCollapse,
  });

  final DocumentRecord doc;
  final String typeName;
  final VoidCallback onOpenDetail;
  final VoidCallback onCollapse;

  @override
  State<_ExpandedInfo> createState() => _ExpandedInfoState();
}

class _ExpandedInfoState extends State<_ExpandedInfo> {
  bool _showNumber = false;

  /// 本证件的照片（卡片封面下方横滑区用）。
  List<DocumentPhoto> _photos = [];
  int _photoIndex = 0;
  late final PageController _photoController;

  @override
  void initState() {
    super.initState();
    _photoController = PageController(viewportFraction: 0.88);
    _loadPhotos();
  }

  @override
  void dispose() {
    _photoController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant _ExpandedInfo oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 展开的证件换了：重新加载照片并回到第一张。
    if (oldWidget.doc.id != widget.doc.id) {
      _photoIndex = 0;
      _photos = [];
      _photoController.jumpToPage(0);
      _loadPhotos();
    }
  }

  Future<void> _loadPhotos() async {
    final photos =
        await DocumentRepository.instance.getPhotos(widget.doc.id);
    if (!mounted) return;
    setState(() => _photos = photos);
  }

  Future<void> _copy(String value) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制')),
    );
  }

  /// 去重后的 OCR 字段行：类型号码字段与核心号码重复时去掉，
  /// 号码类字段值相同时只留标签更具体的；核心行已展示的字段
  /// （号码、签发日期、有效期限）不再重复出现。
  List<DisplayFieldRow> _dedupedRows() {
    final doc = widget.doc;
    final schema =
        documentFieldSchemas[doc.typeId] ?? genericFieldSchema;
    final covered = coreCoveredFieldKeys(doc.typeId);
    final rows = <DisplayFieldRow>[];
    for (final def in schema) {
      if (covered.contains(def.key)) continue;
      final value = doc.fields[def.key];
      if (value == null || value.isEmpty) continue;
      rows.add((key: def.key, label: def.label, value: value));
    }
    for (final entry in doc.fields.entries) {
      if (schema.any((d) => d.key == entry.key)) continue;
      if (covered.contains(entry.key)) continue;
      if (entry.value.isEmpty) continue;
      rows.add((key: entry.key, label: entry.key, value: entry.value));
    }
    return dedupeDisplayFields(
      rows,
      typeKey: doc.typeId,
      coreNumber: doc.number,
    );
  }

  Future<void> _copyAll() async {
    final doc = widget.doc;
    final lines = <String>[
      '证件类型：${widget.typeName}',
      '证件名称：${doc.label}',
      if (doc.number.isNotEmpty) '证件号码：${doc.number}',
      if (doc.issueDate != null || doc.expiryDate != null)
        '有效期限：${formatPeriodRange(validityStartOf(issueDate: doc.issueDate, periodText: doc.fields['valid_period']), doc.expiryDate)}',
      if (doc.notes.isNotEmpty) '备注：${doc.notes}',
    ];
    for (final row in _dedupedRows()) {
      lines.add('${row.label}：${row.value}');
    }
    await _copy(lines.join('\n'));
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.doc;
    final theme = Theme.of(context);
    return GlassContainer(
      borderRadius: 20,
      blurSigma: 16,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  doc.label,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              IconButton(
                tooltip: '收起',
                icon: const Icon(Icons.keyboard_arrow_up),
                onPressed: widget.onCollapse,
              ),
            ],
          ),
          // 照片横滑区：卡片封面下方叠放排布，向左滑动查看各张照片。
          if (_photos.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 128,
              child: PageView.builder(
                controller: _photoController,
                itemCount: _photos.length,
                onPageChanged: (i) => setState(() => _photoIndex = i),
                itemBuilder: (context, i) {
                  final photo = _photos[i];
                  return Padding(
                    padding: EdgeInsets.only(
                        right: i == _photos.length - 1 ? 0 : 10),
                    child: GestureDetector(
                      onTap: widget.onOpenDetail,
                      child: PressScale(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              Image.file(
                                File(photo.path),
                                fit: BoxFit.cover,
                              ),
                              Positioned(
                                left: 0,
                                right: 0,
                                bottom: 0,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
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
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                for (var i = 0; i < _photos.length; i++)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 4),
                    decoration: BoxDecoration(
                      color: i == _photoIndex
                          ? theme.colorScheme.primary
                          : theme.colorScheme.outline
                              .withValues(alpha: 0.4),
                      shape: BoxShape.circle,
                    ),
                  ),
                const Spacer(),
                Text(
                  '${_photoIndex + 1} / ${_photos.length}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
          ],
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                FieldRow(
                  label: '证件类型',
                  value: widget.typeName,
                  onCopy: () => _copy(widget.typeName),
                ),
                FieldRow(
                  label: '证件名称',
                  value: doc.label,
                  onCopy: () => _copy(doc.label),
                ),
                FieldRow(
                  label: '证件号码',
                  value: doc.number.isEmpty
                      ? '未填写'
                      : (_showNumber
                          ? doc.number
                          : maskNumber(doc.number)),
                  onCopy: doc.number.isEmpty
                      ? null
                      : () => _copy(doc.number),
                  trailing: doc.number.isEmpty
                      ? null
                      : FieldRow.compactIconButton(
                          tooltip: _showNumber ? '隐藏号码' : '显示号码',
                          icon: _showNumber
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          onPressed: () =>
                              setState(() => _showNumber = !_showNumber),
                        ),
                ),
                // 有效期限是一个字段：[开始日期] — [结束日期]。
                FieldRow(
                  label: '有效期限',
                  value: formatPeriodRange(
                    validityStartOf(
                      issueDate: doc.issueDate,
                      periodText: doc.fields['valid_period'],
                    ),
                    doc.expiryDate,
                  ),
                  onCopy: (doc.issueDate == null && doc.expiryDate == null)
                      ? null
                      : () => _copy(formatPeriodRange(
                            validityStartOf(
                              issueDate: doc.issueDate,
                              periodText: doc.fields['valid_period'],
                            ),
                            doc.expiryDate,
                          )),
                ),
                if (doc.notes.isNotEmpty)
                  FieldRow(
                    label: '备注',
                    value: doc.notes,
                    onCopy: () => _copy(doc.notes),
                  ),
                for (final row in _dedupedRows())
                  FieldRow(
                    label: row.label,
                    value: row.value,
                    onCopy: () => _copy(row.value),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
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
                  onPressed: widget.onOpenDetail,
                  icon: const Icon(Icons.open_in_new_outlined),
                  label: const Text('查看详情'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

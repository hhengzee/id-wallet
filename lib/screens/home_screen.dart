import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../widgets/apple_design.dart';
import '../widgets/document_card.dart';
import '../widgets/glass.dart';
import '../widgets/wallet_stack.dart';
import 'document_detail_screen.dart';
import 'document_edit_screen.dart';
import 'settings_screen.dart';

/// 首页：苹果钱包式卡片堆叠。
///
/// 布局是固定 AppBar + Column：搜索框、到期提醒、类型筛选在上方固定，
/// 卡片堆叠占满剩余空间——堆叠区独占纵向手势（上下滑动切换卡片），
/// 不再与外层滚动抢手势（上一轮 CustomScrollView 里堆叠的滑动
/// 和页面滚动抢手势，卡片跟手感出不来）。
///
/// 手势（见 [WalletStack]）：上下滑动切换卡片（跟手 + 弹簧吸附）、
/// 点卡展开/收起、展开时下滑收起、右滑删除（确认框）、长按拖动排序（写库）。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const double _cardHeight = 200;

  /// 轮播时两张卡之间的间距：Wallet 视频里静止态卡片几乎全露、
  /// 间距约一整张卡高（仅 10px 交叠出层叠感）；上滑一张顶上来、
  /// 下滑一张从顶部回来，松手弹簧吸附。
  static const double _peekHeight = 190;

  /// 展开时其余卡片露出的边缘高度（刚好露出标题行）。
  static const double _edgeHeight = 48;

  /// 展开信息面板的高度（内容多时内部滚动；超出可用空间时堆叠会压矮它）。
  static const double _infoHeight = 340;

  /// 展开面板有照片时额外加高的高度（照片横滑区 128 + 指示行与间距）。
  static const double _photoStripHeight = 160;
  static const double _stackGap = 12;

  final _repo = DocumentRepository.instance;
  final _searchController = TextEditingController();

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

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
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
      _expandedDocId = _expandedDocId == doc.id ? null : doc.id;
    });
  }

  void _collapse() {
    if (_expandedDocId == null) return;
    setState(() => _expandedDocId = null);
  }

  /// 右滑删除确认后：删库并刷新；删的是展开那张就先收起。
  Future<void> _deleteDoc(DocumentRecord doc) async {
    await _repo.delete(doc);
    if (!mounted) return;
    if (_expandedDocId == doc.id) _expandedDocId = null;
    _load();
  }

  /// 长按拖动排序完成：把新顺序写库，下次打开仍是这个顺序。
  Future<void> _reorderDocs(List<String> orderedIds) async {
    await _repo.reorderDocuments(orderedIds);
    if (!mounted) return;
    _load();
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
        // 磨砂导航栏：半透明底色 + 高斯模糊，内容在其下滚动时透出。
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          flexibleSpace: frostedBarBackground(context),
          title: Text('证件夹夹', style: AppText.title(context)),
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
        body: GlassBackground(
          child: Column(
            children: [
              // 搜索框。
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                child: CupertinoSearchTextField(
                  controller: _searchController,
                  placeholder: '搜索证件名称或号码',
                  onChanged: (value) {
                    setState(() => _query = value);
                    _load();
                  },
                ),
              ),
              // 即将到期提醒条（玻璃质感提示卡）。
              if (_expiring.isNotEmpty && _query.isEmpty)
                Padding(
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
              // 类型筛选。
              SizedBox(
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
              const SizedBox(height: 12),
              // 卡片堆叠（占满剩余空间）。
              Expanded(
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : visible.isEmpty
                        ? Center(
                            child: Padding(
                              padding: const EdgeInsets.all(32),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.credit_card_outlined,
                                    size: 64,
                                    color:
                                        theme.colorScheme.onSurfaceVariant,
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
                                    style: theme.textTheme.bodyMedium
                                        ?.copyWith(
                                      color: theme
                                          .colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : Padding(
                            padding:
                                const EdgeInsets.fromLTRB(16, 4, 16, 16),
                            child: WalletStack(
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
                              onTapCard: _toggleExpand,
                              onCollapse: _collapse,
                              onOpenDetail: _openDetail,
                              onDelete: _deleteDoc,
                              onReorder: _reorderDocs,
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

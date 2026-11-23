import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../widgets/document_card.dart';
import 'document_detail_screen.dart';
import 'document_edit_screen.dart';
import 'settings_screen.dart';

/// 首页：Apple Wallet 风格的卡片堆叠。
/// 每张证件是一张圆角渐变卡片，上下层叠、微微错开；点一张卡展开查看详情。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const double _cardHeight = 200;
  static const double _peekHeight = 76;

  final _repo = DocumentRepository.instance;
  final _searchController = TextEditingController();

  List<DocumentType> _types = [];
  List<DocumentRecord> _docs = [];
  List<DocumentRecord> _expiring = [];
  String _query = '';
  String? _selectedTypeId; // null = 全部
  bool _expiringOnly = false;
  bool _loading = true;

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
    if (!mounted) return;
    setState(() {
      _types = types;
      _docs = docs;
      _expiring = expiring;
      _loading = false;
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

  Future<void> _openDetail(DocumentRecord doc) async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => DocumentDetailScreen(doc: doc)),
    );
    _load();
  }

  Future<void> _openAdd() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const DocumentEditScreen()),
    );
    _load();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const SettingsScreen()),
    );
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final visible = _visibleDocs;

    return Scaffold(
      backgroundColor: theme.colorScheme.surface,
      body: CustomScrollView(
        slivers: [
          SliverAppBar.large(
            title: const Text('证件收纳'),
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
          // 即将到期提醒条（钱包风格的提示卡）。
          if (_expiring.isNotEmpty && _query.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                child: Material(
                  color: theme.colorScheme.errorContainer,
                  borderRadius: BorderRadius.circular(14),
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
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: theme.colorScheme.onErrorContainer,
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
                  docs: visible,
                  cardHeight: _cardHeight,
                  peekHeight: _peekHeight,
                  typeName: _typeName,
                  typeIcon: _typeIcon,
                  onTap: _openDetail,
                ),
              ),
            ),
        ],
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

/// 卡片堆叠：每张卡向下错开一个 peek 高度，第一张在最上层。
/// 用 Stack + Positioned 实现，保证点按区域与视觉层叠一致。
class _CardStack extends StatelessWidget {
  const _CardStack({
    required this.docs,
    required this.cardHeight,
    required this.peekHeight,
    required this.typeName,
    required this.typeIcon,
    required this.onTap,
  });

  final List<DocumentRecord> docs;
  final double cardHeight;
  final double peekHeight;
  final String Function(String) typeName;
  final String Function(String) typeIcon;
  final ValueChanged<DocumentRecord> onTap;

  @override
  Widget build(BuildContext context) {
    final totalHeight =
        (docs.length - 1) * peekHeight + cardHeight;
    return SizedBox(
      height: totalHeight,
      child: Stack(
        // 先放后面的卡，最后放第一张卡，第一张在最上层。
        children: [
          for (var i = docs.length - 1; i >= 0; i--)
            Positioned(
              top: i * peekHeight,
              left: 0,
              right: 0,
              height: cardHeight,
              child: WalletCard(
                doc: docs[i],
                typeName: typeName(docs[i].typeId),
                typeIcon: typeIcon(docs[i].typeId),
                heroTag: 'card-${docs[i].id}',
                onTap: () => onTap(docs[i]),
              ),
            ),
        ],
      ),
    );
  }
}

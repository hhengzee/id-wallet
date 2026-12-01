import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../widgets/apple_design.dart';
import '../widgets/glass.dart';
import '../widgets/wallet_stack.dart';
import 'document_detail_screen.dart';
import 'document_edit_screen.dart';
import 'settings_screen.dart';

/// 首页：苹果钱包式卡片堆叠。
///
/// 布局是 SafeArea 内 Stack：顶部三个独立的磨砂悬浮按钮（左成员选择、
/// 右设置、挨着设置的全部类型筛选，各自独立、不连成一条）浮在卡片
/// 堆叠之上——卡片堆叠向上延伸到 Stack 顶部、整个卡片区域伸到按钮
/// 下方；静止时第一张卡顶在 y84（按钮下沿 y64 下方 20px，第 3 条
/// v1.0.21：72 太挤、打开首页第一张卡贴着按钮），这个 84 由 WalletStack
/// 自身的 topOffset 实现、不占 Column 位置；卡片滑动时可以越过 84
/// 上滑进按钮区、从按钮后面经过（内层
/// Stack Clip.none，和底部 + /搜索两个悬浮按钮一样的真悬浮）；
/// 下方 Column（搜索框、到期提醒、卡片堆叠），底部两个圆形悬浮按钮
/// （添加 / 搜索）浮在卡面之上——卡片堆叠占满剩余空间、独占纵向手势
/// （上下滑动切换卡片），不再与外层滚动抢手势（上一轮 CustomScrollView
/// 里堆叠的滑动和页面滚动抢手势，卡片跟手感出不来）。
/// 手势（见 [WalletStack]）：上下滑动切换卡片（跟手 + 弹簧吸附）、
/// 点卡展开/收起、展开时下滑收起、左滑隐藏/删除（第 13 条）、
/// 长按拖动排序（写库）。
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  static const double _cardHeight = 200;

  /// 轮播时两张卡之间的间距（第 1 条）：折叠态露出一行标题——
  /// 卡片标题行在卡顶下 18–42px（20 号字 + 18px 内边距），
  /// 副标题与大字在同一行（第 4 条 v1.0.19：折叠态也显示副标题，
  /// 用来分辨不同的卡），一行标题占的高度不变；间距 56 时每张卡
  /// 露出一行标题、标题下方留约 14px 空间（第 8 条 v1.0.18）。
  /// 间距同时是跟手拖动的换算单位（56px 一划换一张卡），
  /// 松手弹簧吸附的逻辑不变。
  /// 折叠露出高度（第 8 条 v1.0.18：48 → 56）：类型名行高约 24px，
  /// 卡片内边距 18px，露出 56 时类型名下方留约 14px 空间、不再贴边；
  /// 仍远小于旧的 190。
  static const double _peekHeight = 56;

  /// 堆叠顶部偏移：第一张卡静止时顶在 y72（顶部按钮 y 8–64，下沿
  /// 64，卡顶 72，留 8px，打开首页不重叠）。这是 WalletStack 自身
  /// 的偏移、不是 Column 占位——堆叠盒子本身伸到 Stack 顶部，
  /// 卡片滑动时才能越过 72 上滑进按钮区、从按钮后面经过。
  static const double _stackTopOffset = 84;

  /// 搜索框顶边：顶部悬浮按钮下沿 y64 再留 8px = 72（第 1 条：
  /// 原先搜索框是 Column 的第一个孩子、顶在 y8，正好被 top 8、高 56
  /// 的悬浮按钮盖住，只露一小片；键盘能聚焦但框看不见）。
  static const double _searchBoxTop = 72.0;

  /// 搜索行高 44（输入框 36 + 上下各 4px）；搜索框底边再留 8px，
  /// 占位与点外收起的遮罩层从 72+44+8 = 124 开始。
  static const double _searchRowHeight = 44.0;
  static const double _searchBoxBottom =
      _searchBoxTop + _searchRowHeight + 8.0;

  /// 展开时其余卡片露出的边缘高度（刚好露出标题行）。
  static const double _edgeHeight = 48;

  /// 展开信息面板的高度（内容多时内部滚动；超出可用空间时堆叠会压矮它）。
  static const double _infoHeight = 340;

  /// 展开面板有照片时额外加高的高度（照片横滑区约 100 + 指示行与间距
  /// 约 34 = 134，以 390px 宽屏幕计；条带高按卡片比例随屏宽变，
  /// 面板内容多时内部滚动，差几像素不影响）。
  static const double _photoStripHeight = 134;
  static const double _stackGap = 12;

  final _repo = DocumentRepository.instance;
  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();

  /// 搜索框的 key：右滑退出时按落点排除搜索框内的拖动（移动光标/选词）。
  final _searchBoxKey = GlobalKey();

  /// 右滑退出的指针追踪（第 3 条）：Listener 只看原始指针事件、不进
  /// 手势竞技场，所以不抢卡片的左滑（隐藏/删除）与纵向滑动。
  int? _searchSwipePointer;
  double _searchSwipeDx = 0;
  double _searchSwipeDy = 0;
  bool _searchSwipeFired = false;

  /// 搜索框默认收起（右下角放大镜点一下才弹出并聚焦）；
  /// 顶部不常驻搜索框，入口只有底部两个悬浮按钮。
  bool _searchVisible = false;

  List<DocumentType> _types = [];
  List<DocumentRecord> _docs = [];
  List<DocumentRecord> _expiring = [];
  List<Member> _members = [];

  /// 各证件的照片张数（展开面板有照片时加高，供自适应面板高度用）。
  Map<String, int> _photoCounts = {};
  String _query = '';
  String? _selectedTypeId; // null = 全部
  /// 当前筛选的成员 id；null = “证件夹夹”（全部成员）。
  String? _selectedMemberId;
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
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// 右下角放大镜：弹出搜索框并聚焦；已弹出时只聚焦。
  void _showSearch() {
    if (_searchVisible) {
      _searchFocusNode.requestFocus();
      return;
    }
    setState(() => _searchVisible = true);
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _searchFocusNode.requestFocus(),
    );
  }

  /// 收起搜索：清空搜索词、恢复全部列表。
  void _hideSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    if (_query.isNotEmpty) {
      setState(() {
        _query = '';
        _searchVisible = false;
      });
      _load();
    } else {
      setState(() => _searchVisible = false);
    }
  }

  /// 搜索时右滑退出（第 3 条）：向右、横向为主的拖动超过 60px 就收起
  /// 搜索（走 _hideSearch：清空搜索词、恢复全部列表、收回搜索框）。
  /// Listener 不进手势竞技场：向左的拖动留给卡片左滑（隐藏/删除），
  /// 纵向的留给堆叠滑动；只有向右的拖动会触发。
  void _onSearchSwipePointerDown(PointerDownEvent event) {
    if (!_searchVisible) return;
    // 搜索框内的拖动（移动光标/选词）不触发退出。
    final renderBox =
        _searchBoxKey.currentContext?.findRenderObject() as RenderBox?;
    if (renderBox != null && renderBox.hasSize) {
      final rect = renderBox.localToGlobal(Offset.zero) & renderBox.size;
      if (rect.contains(event.position)) return;
    }
    _searchSwipePointer = event.pointer;
    _searchSwipeDx = 0;
    _searchSwipeDy = 0;
    _searchSwipeFired = false;
  }

  void _onSearchSwipePointerMove(PointerMoveEvent event) {
    if (_searchSwipePointer != event.pointer || _searchSwipeFired) return;
    _searchSwipeDx += event.delta.dx;
    _searchSwipeDy += event.delta.dy;
    if (_searchSwipeDx > 60 &&
        _searchSwipeDx > _searchSwipeDy.abs() * 1.5) {
      _searchSwipeFired = true;
      _hideSearch();
    }
  }

  void _onSearchSwipePointerUp(PointerUpEvent event) {
    if (_searchSwipePointer == event.pointer) _searchSwipePointer = null;
  }

  void _onSearchSwipePointerCancel(PointerCancelEvent event) {
    if (_searchSwipePointer == event.pointer) _searchSwipePointer = null;
  }

  /// 成员选择器：全部成员（证件夹夹）/ 某位成员 / 添加成员。
  /// 第一位创建的成员自动为主成员（创建时定，见仓库 createMember）。
  void _showMemberSheet() {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => _glassSheet(
        children: [
          _sheetOption(
            label: '证件夹夹',
            subtitle: '全部成员',
            selected: _selectedMemberId == null,
            onTap: () {
              Navigator.of(context).pop();
              setState(() => _selectedMemberId = null);
            },
          ),
          for (final m in _members)
            _sheetOption(
              label: m.name,
              badge: m.isPrimary ? '主成员' : null,
              selected: _selectedMemberId == m.id,
              onTap: () {
                Navigator.of(context).pop();
                setState(() => _selectedMemberId = m.id);
              },
            ),
          const Divider(height: 1),
          ListTile(
            leading: const Icon(Icons.add),
            title: const Text('添加成员'),
            onTap: () {
              Navigator.of(context).pop();
              _addMember();
            },
          ),
        ],
      ),
    );
  }

  /// 类型筛选器：全部 + 各证件类型（带张数）。第 5 条：只列出当前
  /// 成员筛选下有证件的类型（count > 0），0 张的类型不显示；
  /// 计数按成员筛选后的证件算（无成员筛选时与 _docs 一致）。
  void _showTypeSheet() {
    final memberDocs = _memberFilteredDocs;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => _glassSheet(
        children: [
          _sheetOption(
            label: '全部',
            subtitle: '${memberDocs.length} 张',
            selected: _selectedTypeId == null,
            onTap: () {
              Navigator.of(context).pop();
              setState(() {
                _selectedTypeId = null;
                _expiringOnly = false;
              });
            },
          ),
          for (final t in _types)
            if (memberDocs.any((d) => d.typeId == t.id))
              _sheetOption(
                label: t.name,
                subtitle:
                    '${memberDocs.where((d) => d.typeId == t.id).length} 张',
                selected: _selectedTypeId == t.id,
                onTap: () {
                  Navigator.of(context).pop();
                  setState(() {
                    _selectedTypeId = t.id;
                    _expiringOnly = false;
                  });
                },
              ),
        ],
      ),
    );
  }

  /// 底部弹层统一用顶部悬浮按键同一套玻璃质感（第 6 条）：
  /// GlassContainer（blur 16、半透明白、1px 高光边，与 _TopFloatingPill
  /// 相同参数）+ 拖动手柄（mobile-ui-design §8：40×4 居中圆角，
  /// 下滑可关闭）+ 底部安全区（§5）。第 12 条：框内铺不透明浅色底
  /// （surface 色），showModalBottomSheet 的暗色遮罩不再透进框内，
  /// 文字与数量恢复正常亮度；弹窗外的背景遮罩不动。拖动手柄在浅底
  /// 上改用深灰，否则白手柄在白底上看不见。
  /// 第 7 条 v1.0.20：毛玻璃要回来——去掉 baseColor（有底色时
  /// GlassContainer 跳过 BackdropFilter，弹窗变实色板），改传
  /// brightGlass：保留 blurSigma 16 的模糊、渐变改成更亮的白，
  /// 模糊透出来、框内仍明亮（v1.0.18 第 4 条修好的亮度不改回去）。
  Widget _glassSheet({required List<Widget> children}) {
    return GlassContainer(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      borderRadius: 28,
      blurSigma: 16,
      brightGlass: true,
      child: SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 10, bottom: 4),
                child: Container(
                  width: 40,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(999),
                  ),
                ),
              ),
              ...children,
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  /// 底部弹层里的一行选项：名字 + 可选副标题/主成员徽标 + 选中对勾。
  Widget _sheetOption({
    required String label,
    String? subtitle,
    String? badge,
    required bool selected,
    required VoidCallback onTap,
  }) {
    final theme = Theme.of(context);
    return ListTile(
      title: Row(
        children: [
          Text(
            label,
            style: theme.textTheme.titleMedium?.copyWith(
              fontWeight: selected ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
          if (badge != null) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                badge,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: theme.colorScheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      ),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: selected
          ? Icon(Icons.check, color: theme.colorScheme.primary)
          : null,
      onTap: onTap,
    );
  }

  /// 添加成员：输入名字后创建并立即切换到该成员（第一位自动为主成员）。
  Future<void> _addMember() async {
    final nameController = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('添加成员'),
        content: TextField(
          controller: nameController,
          autofocus: true,
          maxLength: 8,
          decoration: const InputDecoration(
            labelText: '成员名字',
            hintText: '如：宝宝、妈妈',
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
            child: const Text('添加'),
          ),
        ],
      ),
    );
    nameController.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    final member = await _repo.createMember(name);
    if (!mounted) return;
    setState(() => _selectedMemberId = member.id);
    _load();
  }

  Future<void> _load() async {
    final types = await _repo.getTypes();
    final members = await _repo.getMembers();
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
      _members = members;
      _docs = docs;
      _expiring = expiring;
      _photoCounts = counts;
      _loading = false;
      // 展开的证件被删掉或筛掉后，回到堆叠状态。
      if (_expandedDocId != null && !docs.any((d) => d.id == _expandedDocId)) {
        _expandedDocId = null;
      }
    });
  }

  /// 只按成员筛选后的证件（第 5 条）：类型筛选弹窗里的计数按它算。
  /// 成员筛选：null = “证件夹夹”，看全部成员的卡片；选了成员只看他的卡。
  /// 迁移前的老证件 memberId 为空，按主成员的卡算。
  List<DocumentRecord> get _memberFilteredDocs {
    if (_selectedMemberId == null) return _docs;
    final primaryId = _members.where((m) => m.isPrimary).firstOrNull?.id;
    return _docs
        .where(
          (d) =>
              d.memberId == _selectedMemberId ||
              (d.memberId == null && _selectedMemberId == primaryId),
        )
        .toList();
  }

  List<DocumentRecord> get _visibleDocs {
    var list = _memberFilteredDocs;
    if (_expiringOnly) {
      final ids = _expiring.map((d) => d.id).toSet();
      list = list.where((d) => ids.contains(d.id)).toList();
    }
    if (_selectedTypeId != null) {
      list = list.where((d) => d.typeId == _selectedTypeId).toList();
    }
    return list;
  }

  /// 顶部左边成员胶囊的名字：没筛选时显示“证件夹夹”（全部成员）。
  String get _memberLabel {
    if (_selectedMemberId == null) return '证件夹夹';
    final match = _members.where((m) => m.id == _selectedMemberId);
    return match.isEmpty ? '证件夹夹' : match.first.name;
  }

  /// 顶部类型筛选胶囊的名字：没筛选时显示“全部”。
  String get _typeLabel {
    if (_selectedTypeId == null) return '全部';
    final match = _types.where((t) => t.id == _selectedTypeId);
    return match.isEmpty ? '全部' : match.first.name;
  }

  String _typeName(String typeId) {
    final t = _types.where((t) => t.id == typeId);
    return t.isEmpty ? '其他' : t.first.name;
  }

  String _typeIcon(String typeId) {
    final t = _types.where((t) => t.id == typeId);
    return t.isEmpty ? 'custom' : t.first.icon;
  }

  void _toggleExpand(DocumentRecord doc) {
    setState(() {
      _expandedDocId = _expandedDocId == doc.id ? null : doc.id;
    });
  }

  void _collapse() {
    if (_expandedDocId == null) return;
    setState(() => _expandedDocId = null);
  }

  /// 首页的操作提示条（删除/隐藏后）：2 秒自动消失；浮在底部两个
  /// 悬浮按钮之上，不挡住它们——按钮在 SafeArea 内 bottom:16、高 56，
  /// 顶沿离屏底 72px；floating SnackBar 的底边已含安全区，
  /// margin bottom 88px 再留 16px 空隙。点一下内容立刻消失
  /// （floating 默认可滑动关闭，点按是额外入口）。
  void _showHomeSnackBar(String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => ScaffoldMessenger.of(context).hideCurrentSnackBar(),
          child: Text(message),
        ),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
        margin: const EdgeInsets.only(left: 16, right: 16, bottom: 88),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    );
  }

  /// 左滑删除确认后：放进“最近删除”（软删除，第 14 条），
  /// 30 天内可在设置－最近删除中恢复；删的是展开那张就先收起。
  Future<void> _deleteDoc(DocumentRecord doc) async {
    await _repo.delete(doc);
    if (!mounted) return;
    if (_expandedDocId == doc.id) _expandedDocId = null;
    _showHomeSnackBar('已移入最近删除，30 天内可在设置里恢复');
    _load();
  }

  /// 左滑隐藏后（第 13 条）：写库隐藏并刷新，提示去哪里恢复。
  Future<void> _hideDoc(DocumentRecord doc) async {
    await _repo.setHidden(doc, true);
    if (!mounted) return;
    if (_expandedDocId == doc.id) _expandedDocId = null;
    _showHomeSnackBar('已隐藏，可在设置－已隐藏中恢复');
    _load();
  }

  /// 长按拖动排序完成：把新顺序写库，下次打开仍是这个顺序。
  Future<void> _reorderDocs(List<String> orderedIds) async {
    await _repo.reorderDocuments(orderedIds);
    if (!mounted) return;
    _load();
  }

  Future<void> _openDetail(DocumentRecord doc) async {
    await Navigator.of(context)
        .push(ApplePageRoute(builder: (_) => DocumentDetailScreen(doc: doc)));
    _load();
  }

  Future<void> _openAdd() async {
    await Navigator.of(context)
        .push(ApplePageRoute(builder: (_) => const DocumentEditScreen()));
    _load();
  }

  Future<void> _openSettings() async {
    await Navigator.of(context)
        .push(ApplePageRoute(builder: (_) => const SettingsScreen()));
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
          child: SafeArea(
            child: Stack(
              children: [
                Column(
                  children: [
                    // 搜索框占位（第 1 条）：搜索框本身是 Stack 里的 Positioned 层
                    // （浮在堆叠之上，卡片上滑时从它后面经过、不盖住它），
                    // 这里只留出它从顶边到下沿的高度（72+44+8=124），把堆叠顶下去。
                    if (_searchVisible)
                      const SizedBox(height: _searchBoxBottom),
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
                                    horizontal: 14,
                                    vertical: 12,
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.warning_amber_rounded,
                                        color:
                                            theme.colorScheme.onErrorContainer,
                                        size: 20,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          _expiringOnly
                                              ? '正在只看即将到期的证件，点一下恢复全部'
                                              : '${_expiring.length} 张证件即将到期',
                                          style: theme.textTheme.bodyMedium
                                              ?.copyWith(
                                                color: theme
                                                    .colorScheme
                                                    .onErrorContainer,
                                                fontWeight: FontWeight.w600,
                                              ),
                                        ),
                                      ),
                                      Icon(
                                        _expiringOnly
                                            ? Icons.close
                                            : Icons.chevron_right,
                                        color:
                                            theme.colorScheme.onErrorContainer,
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
                                          : '点左下角 + 添加你的第一张证件',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          : Padding(
                              padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                              child: WalletStack(
                                docs: visible,
                                cardHeight: _cardHeight,
                                // 搜索打开时堆叠顶距改小（84 → 8）：搜索框底边 y124，
                                // 第一张卡顶在 y132、只留 8px，不留一大段空白；
                                // 只是布局移动，卡片位置由父级重排、不走位移补偿。
                                topOffset: _searchVisible
                                    ? 8.0
                                    : _stackTopOffset,
                                peekHeight: _peekHeight,
                                edgeHeight: _edgeHeight,
                                // 展开的证件有照片时，信息面板加高一截放照片横滑区。
                                infoHeight:
                                    _infoHeight +
                                    ((_photoCounts[_expandedDocId] ?? 0) > 0
                                        ? _photoStripHeight
                                        : 0),
                                gap: _stackGap,
                                expandedDocId: _expandedDocId,
                                typeName: _typeName,
                                typeIcon: _typeIcon,
                                onPhotosChanged: _load,
                                onTapCard: _toggleExpand,
                                onCollapse: _collapse,
                                onOpenDetail: _openDetail,
                                onDelete: _deleteDoc,
                                onHide: _hideDoc,
                                onReorder: _reorderDocs,
                              ),
                            ),
                    ),
                  ],
                ),
                // 搜索打开且还没输入时：点搜索框以外的任何区域都退出搜索、
                // 收回搜索框（第 2 条）。遮罩只盖搜索框下沿以下（从 y124 起），
                // 搜索框与顶部/底部悬浮按钮都在它上面、不被挡。translucent：
                // 只认点按，不抢纵向滑动与卡片左滑——手指滑动时下层的手势
                // 竞技场照常赢，遮罩的 onTap 不触发；点按时遮罩的 tap 先赢，
                // 卡片不展开。
                if (_searchVisible && _query.isEmpty)
                  Positioned(
                    top: _searchBoxBottom,
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: _hideSearch,
                      child: Container(color: Colors.transparent),
                    ),
                  ),
                // 搜索打开时：右滑退出搜索（第 3 条）。Listener 只看原始指针
                // 事件、不进手势竞技场，所以不抢卡片左滑与纵向滑动；搜索框
                // 内的拖动（移动光标/选词）按落点排除，见
                // _onSearchSwipePointerDown。
                if (_searchVisible)
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: _onSearchSwipePointerDown,
                      onPointerMove: _onSearchSwipePointerMove,
                      onPointerUp: _onSearchSwipePointerUp,
                      onPointerCancel: _onSearchSwipePointerCancel,
                      child: const SizedBox.expand(),
                    ),
                  ),
                // 搜索框（第 1 条）：Positioned 浮层，顶边 y72，完整露在顶部
                // 悬浮按钮（下沿 y64）之下；卡片上滑时从它后面经过，不盖住它。
                // 默认收起，右下角放大镜点一下才弹出并聚焦。
                if (_searchVisible)
                  Positioned(
                    top: _searchBoxTop,
                    left: 16,
                    right: 16,
                    child: SizedBox(
                      key: _searchBoxKey,
                      height: _searchRowHeight,
                      child: Row(
                        children: [
                          Expanded(
                            child: CupertinoSearchTextField(
                              controller: _searchController,
                              focusNode: _searchFocusNode,
                              placeholder: '搜索证件或号码',
                              onChanged: (value) {
                                setState(() => _query = value);
                                _load();
                              },
                            ),
                          ),
                          const SizedBox(width: 4),
                          TextButton(
                            onPressed: _hideSearch,
                            child: const Text('取消'),
                          ),
                        ],
                      ),
                    ),
                  ),
                // 顶部三个独立悬浮按钮（左成员选择、右设置、挨着设置的
                // 全部类型筛选）：各自用 Positioned 浮在卡片堆叠之上，
                // 不连成一条；卡片堆叠向上延伸到 Stack 顶部、整个卡片区
                // 域伸到按钮下方——静止时第一张卡顶在按钮下沿下方 8px
                // （y72），滑动时卡片越过卡顶上滑进按钮区、从按钮后面
                // 经过，按钮固定不动，和底部两个圆形悬浮按钮一样的真悬浮。
                // 质感与底部两个圆形悬浮按钮一致（磨砂玻璃 + 按压缩放）。
                Positioned(
                  top: 8,
                  left: 16,
                  child: _TopFloatingPill(
                    icon: Icons.person_outline,
                    label: _memberLabel,
                    maxWidth: 200,
                    tooltip: '选择成员',
                    onPressed: _showMemberSheet,
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 80,
                  child: _TopFloatingPill(
                    icon: Icons.category_outlined,
                    label: _typeLabel,
                    maxWidth: 160,
                    tooltip: '筛选类型',
                    onPressed: _showTypeSheet,
                  ),
                ),
                Positioned(
                  top: 8,
                  right: 16,
                  child: _FloatingHomeButton(
                    icon: Icons.settings_outlined,
                    tooltip: '设置',
                    onPressed: _openSettings,
                  ),
                ),
                // 底部悬浮按钮：左下角添加、右下角搜索，圆形磨砂，浮在卡面之上，
                // 不占布局位置、不把卡片顶上去。
                Positioned(
                  left: 24,
                  bottom: 16,
                  child: _FloatingHomeButton(
                    icon: Icons.add,
                    tooltip: '添加证件',
                    onPressed: _openAdd,
                  ),
                ),
                Positioned(
                  right: 24,
                  bottom: 16,
                  child: _FloatingHomeButton(
                    icon: Icons.search,
                    tooltip: '搜索',
                    onPressed: _showSearch,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 首页顶部悬浮按钮（胶囊形磨砂玻璃）：成员选择 / 类型筛选。
/// 与底部两个圆形悬浮按钮同一质感（磨砂玻璃 + 按压缩放、56 高），
/// 顶部三个按钮各自独立悬浮、不连成一条：成员选择在最左、设置
/// 齿轮在最右、类型筛选挨着设置。
class _TopFloatingPill extends StatelessWidget {
  const _TopFloatingPill({
    required this.icon,
    required this.label,
    required this.maxWidth,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String label;

  /// 胶囊最大宽度（名字太长时截断，避免与旁边的按钮重叠）。
  final double maxWidth;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: PressScale(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: SizedBox(
            height: 56,
            child: GlassContainer(
              borderRadius: 28,
              blurSigma: 16,
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  borderRadius: BorderRadius.circular(28),
                  onTap: onPressed,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          icon,
                          size: 20,
                          color: theme.colorScheme.onSurface,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            label,
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 2),
                        const Icon(Icons.keyboard_arrow_down, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 首页底部悬浮按钮：圆形磨砂玻璃（参考卡夹 app 的底部 + /搜索），
/// 浮在卡片堆叠之上，不占布局位置。
class _FloatingHomeButton extends StatelessWidget {
  const _FloatingHomeButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: tooltip,
      child: PressScale(
        child: SizedBox(
          width: 56,
          height: 56,
          child: GlassContainer(
            borderRadius: 28,
            blurSigma: 16,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                borderRadius: BorderRadius.circular(28),
                onTap: onPressed,
                child: Center(
                  child: Icon(
                    icon,
                    size: 26,
                    color: theme.colorScheme.onSurface,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

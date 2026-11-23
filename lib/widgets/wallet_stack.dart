import 'dart:io';
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/document.dart';
import '../services/document_repository.dart';
import '../services/ocr/field_dedup.dart';
import '../services/ocr/schemas.dart';
import '../utils/format.dart';
import 'apple_design.dart';
import 'document_card.dart';
import 'field_row.dart';
import 'glass.dart';

/// 苹果钱包式卡片堆叠（可直接测试的独立组件，HomeScreen 只负责供数据）。
///
/// 手感（apple-design Skill 第 2、5、6、9 节，对照用户给的两段 Wallet 视频）：
/// - 上下滑动切换卡片：手指 1:1 跟手（卡片位置直接由手势驱动，不经过弹簧），
///   松手时按释放速度做动量投射（Apple 指数衰减公式），就近吸附到整张卡，
///   吸附弹簧带上释放速度（阻尼比 0.8，响应 0.35s），中途可随时再抓起反向；
/// - 点一张卡展开：卡片滑到上方放大，下方展开信息面板，其余卡收到底部只露
///   标题边；再点或下滑收起；展开/收起用临界阻尼弹簧（阻尼比 1.0）；
/// - 卡片右滑超过阈值：弹出删除确认（防误删），取消则弹簧弹回；
/// - 长按拖动：卡片跟手上下移动，越过中线时其他卡让位（弹簧滑开），
///   松手后顺序写库，下次打开仍是这个顺序；
/// - 堆叠边界用橡皮筋：滑到头再拉，阻力渐增而不是硬停。
///
/// 布局模型：每张卡的 top 由三个连续量决定——轮播偏移 s（单位：张）、
/// 展开进度 e（0 轮播 → 1 展开）、长按拖动位移；展开切换、换卡展开、
/// 排序换位这类“目标突变”时，用每张卡自己的位移补偿弹簧从当前屏上
/// 位置起跳（不跳变），其余时间 top 就是 s/e 的纯函数。

/// 松手后吸附到哪张卡：按释放速度做动量投射，再就近取整、夹到 [0, count-1]。
/// [position]：当前位置（单位：张，可带小数）；
/// [velocityPxPerSecond]：释放速度（px/s，向下为正——与手势速度同号）；
/// [peekHeight]：两张卡之间的间距（px）。
/// 衰减率取 0.99（Skill 第 6 节：0.998 是长列表滚动手感，0.99 更收敛——
/// 卡片轮播一次只想走一两张，0.998 会让一次普通滑动多窜一张）。
int snapCarouselIndex({
  required double position,
  required double velocityPxPerSecond,
  required double peekHeight,
  required int count,
  double decelerationRate = 0.99,
}) {
  if (count <= 1) return 0;
  // 位置换算回 px，沿速度方向投射落点（Apple 指数衰减公式），再换算回“张”。
  final projectedPx = position * peekHeight +
      projectMomentum(-velocityPxPerSecond,
          decelerationRate: decelerationRate);
  final target = (projectedPx / peekHeight).round();
  return target.clamp(0, count - 1);
}

/// 右滑删除的触发阈值（px）。
const double kSwipeDeleteThreshold = 110;

/// 下滑收起的触发阈值（px，速度够快时放宽）。
const double kCollapseDragThreshold = 90;

class WalletStack extends StatefulWidget {
  const WalletStack({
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
    required this.onTapCard,
    required this.onCollapse,
    required this.onOpenDetail,
    required this.onDelete,
    required this.onReorder,
    this.photosLoader,
  });

  /// 按展示顺序排列的证件（父组件按 sort_order 排好传进来）。
  final List<DocumentRecord> docs;

  /// 卡片高度。
  final double cardHeight;

  /// 轮播时两张卡之间的间距（也是跟手拖动的换算单位）。
  final double peekHeight;

  /// 展开时其余卡片露出的边缘高度。
  final double edgeHeight;

  /// 展开信息面板的高度（内容多时内部滚动；超出可用空间时会被压矮）。
  final double infoHeight;

  final double gap;

  /// 当前展开的证件 id；null 表示轮播状态。
  final String? expandedDocId;

  final String Function(String) typeName;
  final String Function(String) typeIcon;
  final String Function(DocumentRecord) cardTitle;

  /// 点一张卡：展开它；已展开时点它：收起；展开时点别的卡：换到那张。
  final ValueChanged<DocumentRecord> onTapCard;

  /// 收起展开（返回键/下滑触发时父组件清 expandedDocId）。
  final VoidCallback onCollapse;

  /// 打开详情页。
  final ValueChanged<DocumentRecord> onOpenDetail;

  /// 用户在删除确认里点了“删除”。
  final ValueChanged<DocumentRecord> onDelete;

  /// 长按拖动排序完成后的新顺序（id 列表，父组件写库）。
  final ValueChanged<List<String>> onReorder;

  /// 展开面板加载照片（默认走仓库；测试注入空列表避免碰真库）。
  final Future<List<DocumentPhoto>> Function(String docId)? photosLoader;

  @override
  State<WalletStack> createState() => _WalletStackState();
}

class _WalletStackState extends State<WalletStack>
    with TickerProviderStateMixin {
  /// 轮播偏移（单位：张；0 = 第一张在最上）。拖动时直接赋值（1:1 跟手），
  /// 松手时用弹簧吸附到整张卡。
  late final AnimationController _offsetController;

  /// 展开进度（0 轮播 → 1 展开）：点卡切换时用临界阻尼弹簧过渡。
  late final AnimationController _expandController;

  /// 右滑删除的横向位移（px）：拖动时直接赋值，松手时弹簧回 0 或停在阈值。
  late final AnimationController _swipeController;
  String? _swipeDocId;
  bool _swipePastThreshold = false;

  /// 下滑收起的纵向位移（px）：拖动时直接赋值，松手时弹簧回 0 或触发收起。
  late final AnimationController _downController;

  /// 长按拖动排序的纵向位移（px）。
  late final AnimationController _reorderController;
  String? _reorderDocId;
  double _grabSlotTop = 0;
  bool _reorderSettling = false;

  /// 排序进行中的本地顺序（父组件的 docs 是快照，拖动时先在本地换位）。
  late List<DocumentRecord> _displayDocs;

  /// 每张卡的位移补偿弹簧：目标 top 突变时（换卡展开、排序换位、删卡），
  /// 先把补偿设成“旧屏上位置 − 新目标”，再弹簧回 0，视觉上从当前位置起跳。
  final Map<String, AnimationController> _topOffsets = {};

  /// 上一帧每张卡的屏上 top（补偿计算的基准）。
  final Map<String, double> _lastVisualTop = {};

  /// 轮播拖动进行中（区分“手指在拖”与“弹簧在跑”）。
  bool _carouselDragging = false;
  double _dragStartOffset = 0;

  /// 本次轮播拖动累计的 dy（px），下滑收起判断用。
  double _dragDy = 0;

  /// 展开信息面板按可用空间压矮后的实际高度（每帧 build 时算）。
  double _currentInfoHeight = 0;

  /// 布局代次：离散布局变化（换卡展开、排序换位、增删卡、面板高度变）
  /// 时 +1；build 里发现代次变了才做位移补偿，连续动画帧不触发。
  int _layoutGeneration = 0;
  int _lastCompensatedGeneration = -1;

  /// 触发布局重建的信号：位移补偿弹簧 tick 时自增。
  final _rebuildSignal = ValueNotifier<int>(0);

  bool get _expanded => widget.expandedDocId != null;

  @override
  void initState() {
    super.initState();
    _displayDocs = List.of(widget.docs);
    _offsetController = AnimationController.unbounded(vsync: this, value: 0);
    _expandController = AnimationController(
      vsync: this,
      lowerBound: 0,
      upperBound: 1,
      value: _expanded ? 1 : 0,
      duration: const Duration(milliseconds: 600),
    );
    _swipeController = AnimationController.unbounded(vsync: this, value: 0);
    _downController = AnimationController.unbounded(vsync: this, value: 0);
    _reorderController =
        AnimationController.unbounded(vsync: this, value: 0);
  }

  @override
  void didUpdateWidget(covariant WalletStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    var layoutChanged = false;
    // 展开状态变了：弹簧过渡展开进度。换卡展开（e 保持 1）时 top 突变，
    // 记一笔代次，build 里做位移补偿；单纯展开/收起是连续插值，不用补偿。
    if (widget.expandedDocId != oldWidget.expandedDocId) {
      if (widget.expandedDocId == null) {
        _expandController.springTo(0, dampingRatio: 1.0, response: 0.35);
      } else if (oldWidget.expandedDocId == null) {
        _expandController.springTo(1, dampingRatio: 1.0, response: 0.35);
      } else {
        layoutChanged = true;
      }
    }
    if (widget.infoHeight != oldWidget.infoHeight) layoutChanged = true;
    // 证件集合变了（增删/筛选/外部重排）：按父组件的新顺序重建本地顺序。
    final newIds = widget.docs.map((d) => d.id).toList();
    final oldIds = _displayDocs.map((d) => d.id).toList();
    if (!_sameOrder(newIds, oldIds)) {
      _displayDocs = List.of(widget.docs);
      layoutChanged = true;
      // 清掉已不存在的卡的补偿弹簧与位置记录。
      for (final id in _topOffsets.keys.toList()) {
        if (!newIds.contains(id)) {
          _topOffsets.remove(id)?.dispose();
          _lastVisualTop.remove(id);
        }
      }
    }
    if (layoutChanged) _layoutGeneration++;
    final maxOffset = (_displayDocs.length - 1).clamp(0, 1 << 30).toDouble();
    if (_offsetController.value > maxOffset) {
      _offsetController.value = maxOffset;
    }
    if (_displayDocs.isEmpty) {
      _offsetController.value = 0;
    }
  }

  bool _sameOrder(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  void dispose() {
    _offsetController.dispose();
    _expandController.dispose();
    _swipeController.dispose();
    _downController.dispose();
    _reorderController.dispose();
    for (final c in _topOffsets.values) {
      c.dispose();
    }
    _rebuildSignal.dispose();
    super.dispose();
  }

  AnimationController _topOffsetController(String id) {
    return _topOffsets.putIfAbsent(id, () {
      final c = AnimationController.unbounded(vsync: this, value: 0);
      c.addListener(() => _rebuildSignal.value++);
      return c;
    });
  }

  /// 目标 top 突变后调用：让受影响的卡从当前屏上位置弹簧过渡到新目标，
  /// 而不是跳变。连续变化（轮播拖动、展开进度动画）不走这里。
  void _compensateTops() {
    for (final doc in _displayDocs) {
      final id = doc.id;
      final newTop = _computeTop(id);
      final oldTop = _lastVisualTop[id];
      if (oldTop == null) {
        _lastVisualTop[id] = newTop;
        continue;
      }
      final delta = newTop - oldTop;
      if (delta.abs() > 0.5) {
        final ctrl = _topOffsetController(id);
        ctrl.value = -delta;
        ctrl.springTo(
          0,
          dampingRatio: 0.8,
          response: 0.3,
          instant: reduceMotion(context),
        );
      }
      _lastVisualTop[id] = newTop;
    }
  }

  /// 某张卡在当前状态下的目标 top（不含位移补偿）。
  double _computeTop(String id) {
    final index = _displayDocs.indexWhere((d) => d.id == id);
    if (index < 0) return 0;
    final s = _offsetController.value;
    final carouselTop = (index - s) * widget.peekHeight;
    double expandedTop;
    if (!_expanded) {
      expandedTop = carouselTop;
    } else if (id == widget.expandedDocId) {
      expandedTop = 0;
    } else {
      var k = 0;
      for (final d in _displayDocs) {
        if (d.id == widget.expandedDocId) continue;
        if (d.id == id) break;
        k++;
      }
      expandedTop = widget.cardHeight +
          widget.gap +
          _currentInfoHeight +
          widget.gap +
          k * widget.edgeHeight;
    }
    // 长按拖动中的卡：跟手指走（不参与展开插值，排序时本就是轮播态）。
    if (id == _reorderDocId) {
      if (_reorderSettling) {
        return carouselTop + _reorderController.value;
      }
      return _grabSlotTop + _reorderController.value;
    }
    return lerpDouble(carouselTop, expandedTop, _expandController.value)!;
  }

  /// 某张卡的屏上 top（含位移补偿）。
  double _visualTop(String id) =>
      _computeTop(id) + _topOffsetController(id).value;

  double _cardScale(String id) {
    if (id == _reorderDocId) return 1.05;
    final index = _displayDocs.indexWhere((d) => d.id == id);
    if (index < 0) return 1;
    final depth = (index - _offsetController.value).clamp(0.0, 3.0);
    final carouselScale = 1.0 - 0.04 * depth;
    return lerpDouble(carouselScale, 1.0, _expandController.value)!;
  }

  double _cardDim(String id) {
    final index = _displayDocs.indexWhere((d) => d.id == id);
    if (index < 0) return 0;
    final depth = (index - _offsetController.value).clamp(0.0, 3.0);
    final carouselDim = 0.09 * depth;
    return lerpDouble(carouselDim, 0.0, _expandController.value)!;
  }

  // ---------- 轮播拖动 / 下滑收起（整叠纵向手势） ----------

  void _onVerticalDragStart(DragStartDetails details) {
    if (_reorderDocId != null) return;
    if (_expanded) {
      _downController.value = 0;
      _dragDy = 0;
      return;
    }
    _carouselDragging = true;
    _dragStartOffset = _offsetController.value;
    _dragDy = 0;
    _offsetController.stop();
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    if (_reorderDocId != null) return;
    _dragDy += details.delta.dy;
    if (_expanded) {
      // 下滑收起：卡片跟手往下走（带阻力，最多 200px）。
      final dy = _dragDy.clamp(0.0, 200.0);
      _downController.value = dy > 0 ? dy : 0;
      return;
    }
    // 轮播：上滑（dy 为负）→ 下一张顶上来，s 增大；1:1 跟手。
    var next = _dragStartOffset - _dragDy / widget.peekHeight;
    final max = (_displayDocs.length - 1).toDouble();
    if (next < 0) {
      next = -rubberband(-next, 1.0);
    } else if (next > max) {
      next = max + rubberband(next - max, 1.0);
    }
    _offsetController.value = next;
  }

  void _onVerticalDragEnd(DragEndDetails details) {
    if (_reorderDocId != null) return;
    if (_expanded) {
      final dy = _downController.value;
      final velocity = details.velocity.pixelsPerSecond.dy;
      // 下滑够远或甩得够快 → 收起：位移与展开进度一起弹簧回 0，
      // 卡片从“被往下拉的位置”连续滑回轮播位，不跳变。
      if (dy > kCollapseDragThreshold || velocity > 600) {
        _downController.springTo(
          0,
          dampingRatio: 0.8,
          response: 0.3,
          instant: reduceMotion(context),
        );
        widget.onCollapse();
      } else {
        _downController.springTo(
          0,
          dampingRatio: 0.8,
          response: 0.3,
          instant: reduceMotion(context),
        );
      }
      return;
    }
    if (!_carouselDragging) return;
    _carouselDragging = false;
    final count = _displayDocs.length;
    final target = snapCarouselIndex(
      position: _offsetController.value,
      velocityPxPerSecond: details.velocity.pixelsPerSecond.dy,
      peekHeight: widget.peekHeight,
      count: count,
    );
    // 顶上换了张卡：给一次轻触反馈（换挡感）。
    if (target != _offsetController.value.round()) {
      HapticFeedback.selectionClick();
    }
    final velocityUnits =
        -details.velocity.pixelsPerSecond.dy / widget.peekHeight;
    _offsetController.springTo(
      target.toDouble(),
      dampingRatio: 0.8,
      response: 0.35,
      velocity: velocityUnits,
      instant: reduceMotion(context),
    );
  }

  void _onVerticalDragCancel() {
    _carouselDragging = false;
    if (_expanded) {
      _downController.springTo(
        0,
        dampingRatio: 0.8,
        response: 0.3,
        instant: reduceMotion(context),
      );
    }
  }

  // ---------- 右滑删除（单张卡横向手势） ----------

  void _onHorizontalDragStart(DragStartDetails details, DocumentRecord doc) {
    if (_expanded || _reorderDocId != null) return;
    _swipeDocId = doc.id;
    _swipeController.value = 0;
    _swipePastThreshold = false;
  }

  void _onHorizontalDragUpdate(
      DragUpdateDetails details, DocumentRecord doc) {
    if (_swipeDocId != doc.id) return;
    var dx = _swipeController.value + details.delta.dx;
    // 向左只允许一点点（橡皮筋），向右随便滑。
    if (dx < 0) dx = rubberband(dx, 200);
    _swipeController.value = dx;
    if (!_swipePastThreshold && dx > kSwipeDeleteThreshold) {
      _swipePastThreshold = true;
      HapticFeedback.lightImpact();
    } else if (_swipePastThreshold && dx <= kSwipeDeleteThreshold) {
      _swipePastThreshold = false;
    }
  }

  Future<void> _onHorizontalDragEnd(
      DragEndDetails details, DocumentRecord doc) async {
    if (_swipeDocId != doc.id) return;
    final dx = _swipeController.value;
    if (dx <= kSwipeDeleteThreshold) {
      _swipeController.springTo(
        0,
        dampingRatio: 0.8,
        response: 0.3,
        instant: reduceMotion(context),
      );
      _swipeDocId = null;
      return;
    }
    // 滑过阈值：停在阈值处，弹出确认；取消则弹回，确认才删。
    _swipeController.springTo(
      kSwipeDeleteThreshold,
      dampingRatio: 1.0,
      response: 0.3,
      instant: reduceMotion(context),
    );
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除「${doc.label}」？'),
        content: const Text('删除后证件信息和照片都会移除，此操作无法撤销。'),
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
    if (!mounted) return;
    _swipeController.value = 0;
    _swipeDocId = null;
    if (confirmed == true) widget.onDelete(doc);
  }

  void _onHorizontalDragCancel(DocumentRecord doc) {
    if (_swipeDocId != doc.id) return;
    _swipeController.springTo(
      0,
      dampingRatio: 0.8,
      response: 0.3,
      instant: reduceMotion(context),
    );
    _swipeDocId = null;
  }

  // ---------- 长按拖动排序 ----------

  void _onLongPressStart(LongPressStartDetails details, DocumentRecord doc) {
    if (_expanded) return;
    final index = _displayDocs.indexWhere((d) => d.id == doc.id);
    if (index < 0) return;
    _reorderDocId = doc.id;
    _grabSlotTop = (index - _offsetController.value) * widget.peekHeight;
    _reorderSettling = false;
    _reorderController.value = 0;
    HapticFeedback.mediumImpact();
    setState(() {});
  }

  void _onLongPressMoveUpdate(
      LongPressMoveUpdateDetails details, DocumentRecord doc) {
    if (_reorderDocId != doc.id) return;
    _reorderController.value = details.offsetFromOrigin.dy;
    // 越过中线就换位：被挤走的卡由位移补偿弹簧滑开。
    final draggedTop = _grabSlotTop + _reorderController.value;
    final s = _offsetController.value;
    final targetIndex = ((draggedTop / widget.peekHeight) + s)
        .round()
        .clamp(0, _displayDocs.length - 1);
    final currentIndex =
        _displayDocs.indexWhere((d) => d.id == doc.id);
    if (targetIndex != currentIndex) {
      setState(() {
        final moved = _displayDocs.removeAt(currentIndex);
        _displayDocs.insert(targetIndex, moved);
      });
      _layoutGeneration++;
      HapticFeedback.selectionClick();
    }
  }

  void _onLongPressEnd(LongPressEndDetails details, DocumentRecord doc) {
    if (_reorderDocId != doc.id) return;
    // 落点：从当前屏上位置滑进新槽位（先把位移换算成“新槽位 + 余量”，
    // 再弹簧把余量收到 0）。
    final index = _displayDocs.indexWhere((d) => d.id == doc.id);
    final slotTop =
        (index - _offsetController.value) * widget.peekHeight;
    final visualTop = _grabSlotTop + _reorderController.value;
    _reorderSettling = true;
    _reorderController.value = visualTop - slotTop;
    final velocity = details.velocity.pixelsPerSecond.dy;
    _reorderController
        .springTo(
      0,
      dampingRatio: 0.8,
      response: 0.3,
      velocity: velocity,
      instant: reduceMotion(context),
    )
        .then((_) {
      if (!mounted) return;
      final ids = _displayDocs.map((d) => d.id).toList();
      setState(() {
        _reorderDocId = null;
        _reorderSettling = false;
      });
      widget.onReorder(ids);
    });
  }

  void _onLongPressCancel(DocumentRecord doc) {
    if (_reorderDocId != doc.id) return;
    _reorderController.value = 0;
    setState(() {
      _reorderDocId = null;
      _reorderSettling = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 展开面板按可用空间压矮（内容多时内部滚动），不把底部的卡顶出屏幕。
        final others = (_displayDocs.length - 1).clamp(0, 1 << 30);
        final maxInfo = constraints.maxHeight -
            widget.cardHeight -
            widget.gap * 2 -
            others * widget.edgeHeight -
            16;
        final upper = maxInfo < 180.0 ? 180.0 : maxInfo;
        _currentInfoHeight =
            widget.infoHeight.clamp(180.0, upper).toDouble();

        return AnimatedBuilder(
          animation: Listenable.merge([
            _offsetController,
            _expandController,
            _swipeController,
            _downController,
            _reorderController,
            _rebuildSignal,
          ]),
          builder: (context, _) {
            // 离散布局变化：做位移补偿（卡片从当前屏上位置弹簧过渡）。
            if (_layoutGeneration != _lastCompensatedGeneration) {
              _lastCompensatedGeneration = _layoutGeneration;
              _compensateTops();
            }
            final expandedDoc = _expanded
                ? _displayDocs
                    .where((d) => d.id == widget.expandedDocId)
                    .firstOrNull
                : null;
            // 绘制顺序：top 大的（靠下/靠后）先画，top 小的（靠前）后画盖住它；
            // 长按拖动的卡永远在最上层。
            final drawOrder = List<DocumentRecord>.of(_displayDocs);
            drawOrder.sort(
                (a, b) => _visualTop(b.id).compareTo(_visualTop(a.id)));
            if (_reorderDocId != null) {
              final dragged = drawOrder
                  .where((d) => d.id == _reorderDocId)
                  .firstOrNull;
              if (dragged != null) {
                drawOrder.remove(dragged);
                drawOrder.add(dragged);
              }
            }
            final e = _expandController.value;
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragStart: _onVerticalDragStart,
              onVerticalDragUpdate: _onVerticalDragUpdate,
              onVerticalDragEnd: _onVerticalDragEnd,
              onVerticalDragCancel: _onVerticalDragCancel,
              child: Stack(
                clipBehavior: Clip.hardEdge,
                children: [
                  for (final doc in drawOrder)
                    _positionedCard(context, doc),
                  // 展开信息面板：跟展开进度淡入，收起时不接手势。
                  if (expandedDoc != null)
                    Positioned(
                      top: widget.cardHeight +
                          widget.gap +
                          _downController.value,
                      left: 0,
                      right: 0,
                      height: _currentInfoHeight,
                      child: IgnorePointer(
                        ignoring: e < 0.5,
                        child: Opacity(
                          opacity: e,
                          child: _ExpandedInfo(
                            key: ValueKey(expandedDoc.id),
                            doc: expandedDoc,
                            typeName: widget.typeName(expandedDoc.typeId),
                            photosLoader: widget.photosLoader,
                            onOpenDetail: () =>
                                widget.onOpenDetail(expandedDoc),
                            onCollapse: widget.onCollapse,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }

  Widget _positionedCard(BuildContext context, DocumentRecord doc) {
    final top = _visualTop(doc.id) +
        (doc.id == widget.expandedDocId ? _downController.value : 0);
    // 记录不含下滑位移的 top：位移补偿只比较“布局目标位置”，
    // 下滑位移是临时手势量，不参与补偿计算。
    _lastVisualTop[doc.id] = _visualTop(doc.id);
    final scale = _cardScale(doc.id);
    final dim = _cardDim(doc.id);
    final swipeDx =
        doc.id == _swipeDocId ? _swipeController.value : 0.0;
    final isReordering = doc.id == _reorderDocId;
    final card = PressScale(
      child: WalletCard(
        doc: doc,
        typeName: widget.typeName(doc.typeId),
        typeIcon: widget.typeIcon(doc.typeId),
        title: widget.cardTitle(doc),
        heroTag: 'card-${doc.id}',
        onTap: () => widget.onTapCard(doc),
      ),
    );
    final withGestures = GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (d) => _onHorizontalDragStart(d, doc),
      onHorizontalDragUpdate: (d) => _onHorizontalDragUpdate(d, doc),
      onHorizontalDragEnd: (d) => _onHorizontalDragEnd(d, doc),
      onHorizontalDragCancel: () => _onHorizontalDragCancel(doc),
      onLongPressStart: (d) => _onLongPressStart(d, doc),
      onLongPressMoveUpdate: (d) => _onLongPressMoveUpdate(d, doc),
      onLongPressEnd: (d) => _onLongPressEnd(d, doc),
      onLongPressCancel: () => _onLongPressCancel(doc),
      child: card,
    );
    return Positioned(
      top: top,
      left: 0,
      right: 0,
      height: widget.cardHeight,
      child: Stack(
        children: [
          // 右滑删除的红色底（卡片滑开后露出）。
          if (swipeDx > 0)
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  color: Theme.of(context).colorScheme.error,
                ),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.only(left: 24),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.delete_outline, color: Colors.white),
                    SizedBox(width: 6),
                    Text(
                      '删除',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Transform.translate(
            offset: Offset(swipeDx, 0),
            child: Transform.scale(
              scale: scale,
              alignment: Alignment.center,
              child: Stack(
                children: [
                  withGestures,
                  // 后方卡片压暗：越靠后越暗（Wallet 视频里后方卡片逐张缩小变暗）。
                  if (dim > 0.005)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            color:
                                Colors.black.withValues(alpha: dim),
                          ),
                        ),
                      ),
                    ),
                  // 长按拖动中的卡：提起来（更强的阴影 + 轻微放大已由 scale 处理）。
                  if (isReordering)
                    Positioned.fill(
                      child: IgnorePointer(
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(20),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.3),
                                blurRadius: 24,
                                offset: const Offset(0, 12),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 展开后显示在卡片下方的信息面板：字段列表（可单项复制）+ 操作按钮。
class _ExpandedInfo extends StatefulWidget {
  const _ExpandedInfo({
    super.key,
    required this.doc,
    required this.typeName,
    required this.onOpenDetail,
    required this.onCollapse,
    this.photosLoader,
  });

  final DocumentRecord doc;
  final String typeName;
  final VoidCallback onOpenDetail;
  final VoidCallback onCollapse;
  final Future<List<DocumentPhoto>> Function(String docId)? photosLoader;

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
    final load = widget.photosLoader ??
        DocumentRepository.instance.getPhotos;
    final photos = await load(widget.doc.id);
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

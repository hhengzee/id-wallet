import 'dart:math' show max, min;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../models/document.dart';
import '../screens/photo_crop_screen.dart';
import '../screens/photo_viewer.dart';
import '../services/document_repository.dart';
import '../services/ocr/field_dedup.dart';
import '../services/ocr/parser_base.dart';
import '../services/ocr/schemas.dart';
import '../utils/format.dart';
import 'apple_design.dart';
import 'document_card.dart';
import 'field_row.dart';
import 'glass.dart';
import 'photo_image.dart';

/// 苹果钱包式卡片堆叠（可直接测试的独立组件，HomeScreen 只负责供数据）。
///
/// 手感（apple-design Skill 第 2、5、6、9 节，对照用户给的两段 Wallet 视频）：
/// - 上下滑动切换卡片：手指 1:1 跟手（卡片位置直接由手势驱动，不经过弹簧），
///   松手时按释放速度做动量投射（Apple 指数衰减公式），就近吸附到整张卡，
///   吸附弹簧带上释放速度（阻尼比 0.8，响应 0.35s），中途可随时再抓起反向；
/// - 点一张卡展开：卡片滑到上方，下方展开信息面板，其余卡收到底部只露
///   标题边；再点或下滑收起；展开/收起用临界阻尼弹簧（阻尼比 1.0）；
/// - 堆叠里的卡片永远一样大：不随位置缩小、不压暗；滑动切换时卡堆
///   整体刚性平移、间距恒为 peekHeight（v1.0.26：之前切换途中
///   间距按 +15% 呼吸式拉开，远处卡片的屏上位置对 s 非单调、
///   每过一张卡就往回抖一次——就是用户说的滑动抖动，已删掉）；
/// - 卡片左滑超过阈值：停在操作区露出隐藏与删除（第 13 条），
///   点隐藏直接隐藏（设置－已隐藏里可恢复），点删除弹确认框
///   （防误删，确认后放进“最近删除”，第 14 条）；没过阈值弹簧弹回；
/// - 长按拖动：整张卡片被“拿起来”（阴影抬起、跟手指 1:1 走），
///   卡堆在落点张开一个整卡高的缺口跟着它走、离开的位置合拢，
///   松手后整卡弹簧落进缺口、缺口再合拢（v1.0.29；v1.0.28 曾把
///   被拖卡裁成 56px 的带子、只有条子在滑，用户说不对、要整张卡）；
///   顺序只在松手时定，写库后下次打开仍是这个顺序；
/// - 堆叠边界用橡皮筋：滑到头再拉，阻力渐增而不是硬停。
///
/// 布局模型：每张卡的 top 由三个连续量决定——轮播偏移 s（单位：张）、
/// 展开进度 e（0 轮播 → 1 展开）、长按拖动位移；展开切换、换卡展开、
/// 排序换位这类“目标突变”时，用每张卡自己的位移补偿弹簧从当前屏上
/// 位置起跳（不跳变），其余时间 top 就是 s/e 的纯函数；最后统一加
/// 上顶部的 [WalletStack.topOffset]（静止/展开时第一张卡的顶边位置，
/// 首页用它让出顶部悬浮按钮的区域）。内层 Stack 是 Clip.none：
/// 卡片滑动时顶边可以越过堆叠顶边、上滑进按钮区从按钮后面经过；
/// 用 hardEdge 会把卡片裁在堆叠顶边，顶部的悬浮就是假的。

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
  final projectedPx =
      position * peekHeight +
      projectMomentum(-velocityPxPerSecond, decelerationRate: decelerationRate);
  final target = (projectedPx / peekHeight).round();
  return target.clamp(0, count - 1);
}

/// 松手回弹的初速度（第 6 条 v1.0.20）：轮播偏移的视觉速度（单位：张/秒）。
/// 手指速度（px/s）先换算成轮播单位/秒；拖到堆叠边界之外时，
/// 视觉位移经过橡皮筋压缩——视觉速度只有手指速度的橡皮筋斜率
/// 倍（dr/dx = 0.55 / (1 + 0.55u)²，u 为越界量，单位：张；
/// 0.55 是 rubberband 的默认常数，见 apple_design.dart）。
/// 直接把手指速度传给弹簧（旧代码）会让回弹初速度大 4 倍多，
/// 弹簧从橡皮筋位一头扎到约 -1.1 张再弹回来（弹簧模拟实测），
/// 下拉越快扎得越深——用户说的“回弹不对”。
/// [preRubberband] 是橡皮筋前的偏移（单位：张），[maxIndex] 是末卡下标。
double carouselReleaseVelocity({
  required double velocityPxPerSecond,
  required double peekHeight,
  required double preRubberband,
  required double maxIndex,
}) {
  final raw = -velocityPxPerSecond / peekHeight;
  double overshoot = 0;
  if (preRubberband < 0) {
    overshoot = -preRubberband;
  } else if (preRubberband > maxIndex) {
    overshoot = preRubberband - maxIndex;
  }
  if (overshoot <= 0) return raw;
  final slope = 0.55 / ((1 + 0.55 * overshoot) * (1 + 0.55 * overshoot));
  return raw * slope;
}

/// 把松手速度限幅到弹簧能吸收的范围（第 2 条 v1.0.21，见 [kMaxSpringVelocity]）：
/// 速度方向与大小感保留，只剪掉超过弹簧刚度、只会造成多冲的那部分。
/// 轮播偏移（张/秒）与展开进度（e/秒）共用这一个限幅。
double clampSpringVelocity(double velocity) =>
    min(max(velocity, -kMaxSpringVelocity), kMaxSpringVelocity);

/// 左滑操作（第 13 条）的触发阈值（px）：向左滑过它就停在操作区，
/// 露出隐藏与删除两个按钮；没过则弹簧弹回。
const double kSwipeActionsThreshold = 110;

/// 左滑操作区的宽度（px）：隐藏 + 删除两个按钮各 80。
const double kSwipeActionsWidth = 160;

/// 下滑收起的触发阈值（px，速度够快时放宽）。
const double kCollapseDragThreshold = 90;

/// 上滑前进（第 6 条）松手判定的进度阈值：拖过一半就顺势完成，
/// 否则弹回展开态（与 iOS 交互式返回同一规则）。
const double kAdvanceProgressThreshold = 0.5;

/// 上滑前进松手判定的速度阈值（px/s，与下滑收起的 600 对称）：
/// 向上甩得够快时即使拖得不够远也顺势完成。
const double kAdvanceFlingVelocity = 600;

/// 上滑前进（第 6 条）的拖动幅度系数（第 5 条 v1.0.19）：手指拖动
/// 距离换算成前进进度的系数——1.0 时拖一个 peekHeight（56px）就走
/// 满一格，下一张卡要从面板下方 550px 外冲到顶部，视觉上卡堆被拉
/// 的幅度太大；0.5 时拖 112px 才走满一格，卡堆跟手变慢一半，
/// 松手判定（进度/速度阈值）与落点（下移一格）都不变。
const double kAdvanceDragScale = 0.5;

/// 弹簧初速度限幅（第 2 条 v1.0.21，单位：张/秒或 e/秒）：
/// 松手速度传给弹簧时，超过 ω×0.15 的部分只会让弹簧在落点外
/// 多冲、不会让落点更快——弹簧自身的恢复力已提供行程速度。
/// ω = 2π/0.35 ≈ 18，限幅 2.7 时探针实测：上滑前进超调 0.57 张→0.02 张，
/// 边界回弹扎深半张→0.02 张；多张快甩的行程不受影响。
/// 只限幅、不清零：速度方向与大小感保留，落位仍从手指速度平滑接续。
const double kMaxSpringVelocity = 2.7;

// v1.0.21 的两段式收起分段点（e=0.15）已在 v1.0.22 删除：
// 分段让面板与卡片先后接死，探针实测两段表观速度差 2.4 倍
// （面板峰速 3356px/s、卡片峰速 8022px/s），换手处卡片速度
// 一帧从 0 跳到 6801px/s、两者之间张开 444px 空带——用户说
// 的“两个动画拼在一起”就是它。收起改回与展开同一根弹簧、
// 同一条 e 曲线（见 _panelRevealFactor），分段点不再需要。

/// 展开进度视为“已收起”的误差（第 3、5 条）：弹簧模拟的终值只在容差
/// 内接近目标、不会精确等于 0（实测收起后 e≈0.00004），直接用 > 0
/// 判断会永远认为还展开着——面板一直留在树里、左滑也一直被禁。
/// e < 0.01 时面板透明度已不足 1%、视觉上完全收起，可以按收起算。
const double kExpandSettledEpsilon = 0.01;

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
    required this.onTapCard,
    required this.onCollapse,
    required this.onOpenDetail,
    required this.onDelete,
    required this.onHide,
    required this.onReorder,
    this.onPhotosChanged,
    this.photosLoader,
    this.topOffset = 0,
    this.maxVisibleOthers = 2,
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

  /// 展开面板里的照片被改标注/删除/裁剪后通知父级（首页重算照片数量，
  /// 照片删光时信息面板不再预留照片区高度）。
  final VoidCallback? onPhotosChanged;

  /// 点一张卡：展开它；已展开时点它：收起；展开时点别的卡：换到那张。
  final ValueChanged<DocumentRecord> onTapCard;

  /// 收起展开（返回键/下滑触发时父组件清 expandedDocId）。
  final VoidCallback onCollapse;

  /// 打开详情页。
  final ValueChanged<DocumentRecord> onOpenDetail;

  /// 用户在删除确认里点了“删除”。
  final ValueChanged<DocumentRecord> onDelete;

  /// 左滑操作区里点了“隐藏”（第 13 条）：父组件写库隐藏并刷新。
  final ValueChanged<DocumentRecord> onHide;

  /// 长按拖动排序完成后的新顺序（id 列表，父组件写库）。
  final ValueChanged<List<String>> onReorder;

  /// 展开面板加载照片（默认走仓库；测试注入空列表避免碰真库）。
  final Future<List<DocumentPhoto>> Function(String docId)? photosLoader;

  /// 堆叠顶部偏移（px）：第一张卡静止时顶在这个位置（首页用 72，
  /// 让出顶部三个悬浮按钮的区域：按钮 y 8–64，卡顶 72，留 8px）。
  /// 偏移只定静止/展开位置——卡片滑动时可以越过它上滑进按钮区
  /// （内层 Stack 是 Clip.none），从按钮后面经过。
  final double topOffset;

  /// 展开态下其余卡片最多露出几张的边（第 3 条）：默认 2 张——
  /// 展开卡 + 下面约两张，排在后面的收到屏幕下方不显示，
  /// 信息面板也不再为它们预留空间。
  final int maxVisibleOthers;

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

  /// 左滑操作的横向位移（px，第 13 条）：拖动时直接赋值（向左为负），
  /// 松手时弹簧回 0（没过阈值）或停在 −kSwipeActionsWidth（露出操作区）。
  late final AnimationController _swipeController;
  String? _swipeDocId;
  bool _swipePastThreshold = false;

  /// 左滑操作区是否正展开着（停在 −kSwipeActionsWidth）：展开时点卡片
  /// 本身、竖滑轮播、或在别的卡上开始左滑都会先把它收起。
  bool _swipeActionsOpen = false;

  /// 下滑收起的纵向位移（px）：拖动时直接赋值，松手时弹簧回 0 或触发收起。
  late final AnimationController _downController;

  /// 长按拖动排序的纵向位移（px）。
  late final AnimationController _reorderController;
  String? _reorderDocId;
  double _grabSlotTop = 0;
  bool _reorderSettling = false;

  /// 排序缺口的额外高度（px，0..卡高 − peek）：被拖卡从卡堆里“拿
  /// 起来”时，卡堆在落点张开一个整卡高的缺口（缺口高 = peek +
  /// _gapController.value，满 200 时正好放进一张整卡），邻卡让位；
  /// 松手落位后缺口弹簧合拢（→0），卡堆恢复折叠间距。
  /// v1.0.29（录屏 727d7746）：v1.0.28 把被拖卡裁成 56px 的带子，
  /// 只有条子在滑、卡身留在原地，看着像卡被撕成两截——用户要求
  /// 拖动时整张卡跟着手指走。所以被拖卡不再裁剪（全程 200 高、
  /// 浮在卡堆之上 + 阴影抬起），缺口跟着它走。
  late final AnimationController _gapController;

  /// 缺口合拢进行中（卡滑到槽位、缺口弹簧合拢中）：被拖卡不再
  /// 强制画在最上层，改按顶边自然顺序画——下面的卡一边上滑合拢、
  /// 一边盖住被拖卡的卡身，落位成“插进卡堆”的样子；合拢结束才
  /// 清 _reorderDocId。合拢开始那一帧，被拖卡正在槽位顶、下面那张
  /// 卡正在缺口底边（= 被拖卡底边），画序切换前后可见图像相同，
  /// 不会闪一下。
  bool _reorderClosing = false;

  /// 排序代次：长按开始时 +1；落位/取消的监听器回调只认
  /// 自己那一代——用户在落位还没跑完就又长按另一张卡时，旧回调
  /// 不得清掉新一轮的状态。
  int _reorderGeneration = 0;

  /// 拖动中被拖卡当前跨过的槽位（_reorderTop() 折算后四舍五入），
  /// 只用来在跨槽位时给一次触觉反馈；顺序本身不动，松手时才定。
  int _reorderSlot = -1;

  /// 排序拖动/落位时被拖卡的当前屏上顶边（相对量，不含 topOffset）：
  /// 拖动中 = 抓取槽位 + 手指位移；落位中 = 新槽位 + 弹簧余量。
  /// 间隙插值（[_gapTopFor]）以它为准，保证邻卡让位与被拖卡跟
  /// 同一根弹簧/同一只手指走。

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

  /// 上滑前进（第 6 条）：本次拖动是否从下方折叠区开始。
  bool _upSwipeFromCollapsed = false;

  /// 上滑前进的目标轮播偏移（展开卡的下一张到顶部）；null = 本次
  /// 不可前进（最后一张卡，或拖动不是从折叠区开始）。
  double? _advanceTarget;

  /// 上滑前进只折叠、不前进（第 6 条 v1.0.19）：已是最后一张卡时
  /// 上滑也要折叠回全览，只是没有下一张可下移、停在原地不再滚动。
  bool _advanceCollapseOnly = false;

  /// 上滑收起已起步的闩锁（2026-12-07 收起插卡 bug）：本次拖动一旦
  /// 进过上滑分支，整次拖动都走上滑分支，不再按累计位移 _dragDy
  /// 的符号切回下滑分支——手指中途回落、_dragDy 变正时切分支，
  /// 会把 e 瞬间重置回 1 再把展开卡往下推 _dragDy（上限 200，
  /// 只加在展开卡上），卡片下冲约一整张卡高、盖住下方卡片
  /// （录屏 4.57s 峰值）。闩住后回落只让进度 p 减小、e 平滑回升，
  /// _downController 保持 0；纯下滑拖动（从未上滑）不受影响。
  bool _advanceLatched = false;

  /// 上滑前进开始时的轮播偏移（松手取消时弹回这里）。
  double _advanceStartOffset = 0;

  /// 上滑前进开始时的展开进度（正常为 1；点开卡片的弹簧还没跑完就
  /// 上滑时小于 1——进度从它起算，不跳变）。
  double _advanceStartExpand = 1;

  /// 展开信息面板按可用空间压矮后的实际高度（每帧 build 时算）。
  double _currentInfoHeight = 0;

  /// 堆叠盒子的高度（每帧 build 时由 LayoutBuilder 填入；展开态
  /// 下排在后面的卡收到屏幕下方时用它定位，见 _computeTop）。
  double _stackHeight = 800;

  /// 布局代次：离散布局变化（换卡展开、排序换位、增删卡、面板高度变）
  /// 时 +1；build 里发现代次变了才做位移补偿，连续动画帧不触发。
  int _layoutGeneration = 0;
  int _lastCompensatedGeneration = -1;

  /// 触发布局重建的信号：位移补偿弹簧 tick 时自增。
  final _rebuildSignal = ValueNotifier<int>(0);

  bool get _expanded => widget.expandedDocId != null;

  /// 收起动画期间仍展开的那张卡（第 3、5 条）：expandedDocId 在收起
  /// 开始时就变 null，但卡片视觉上仍展开、直到展开进度 e 回到 0。
  /// 布局与手势守卫看“视觉展开态”而不是父组件的 flag，否则收起
  /// 动画进行中卡片会瞬间跳回轮播位、左滑也会趁虚而入。
  String? _lastExpandedDocId;

  /// 上滑前进松手时展开进度 e 的释放速度（第 6 条 v1.0.20，单位：e/秒）：
  /// 手势里直接给 _expandController springTo 会被 didUpdateWidget 的
  /// 收起弹簧覆盖（onCollapse 触发父组件重建、下一帧重跑 didUpdateWidget），
  /// 所以速度先存在这里、由 didUpdateWidget 的收起弹簧接走（用一次即清）。
  /// 点按/下滑收起时 e 本来就没速度，不设它、收起弹簧保持临界阻尼 1.0。
  double? _collapseVelocity;

  /// 视觉展开态：父组件已展开，或展开进度还没回到 0（展开中/收起中）。
  /// 用误差阈值而不用 > 0（弹簧终值不会精确等于 0，见
  /// [kExpandSettledEpsilon]）。
  bool get _visuallyExpanded =>
      widget.expandedDocId != null ||
      _expandController.value > kExpandSettledEpsilon;

  /// 布局用的展开卡 id：父组件的展开卡，或收起动画中仍在淡出的那张。
  String? get _layoutExpandedDocId =>
      widget.expandedDocId ?? _lastExpandedDocId;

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
    _reorderController = AnimationController.unbounded(vsync: this, value: 0);
    _gapController = AnimationController.unbounded(vsync: this, value: 0);
    // 展开进度回到 0：收起动画跑完，视觉展开态结束，忘掉上张展开卡。
    // 按值判断而不是等 status == dismissed——弹簧终值不会精确等于 0，
    // 结束时状态是 completed 而不是 dismissed（实测）。
    _expandController.addStatusListener((status) {
      if (_expandController.value < kExpandSettledEpsilon) {
        _lastExpandedDocId = null;
      }
    });
  }

  @override
  void didUpdateWidget(covariant WalletStack oldWidget) {
    super.didUpdateWidget(oldWidget);
    var layoutChanged = false;
    // 展开状态变了：弹簧过渡展开进度。换卡展开（e 保持 1）时 top 突变，
    // 记一笔代次，build 里做位移补偿；单纯展开/收起是连续插值，不用补偿。
    if (widget.expandedDocId != oldWidget.expandedDocId) {
      if (widget.expandedDocId == null) {
        // 第 6 条 v1.0.20：收起弹簧在这里统一跑——上滑前进松手时
        // e 带着速度（_collapseVelocity），欠阻尼 0.8 + 继承速度；
        // 点按/下滑收起时 e 没速度，临界阻尼 1.0（见字段注释）。
        final collapseVelocity = _collapseVelocity;
        _collapseVelocity = null;
        _expandController.springTo(
          0,
          dampingRatio: collapseVelocity == null ? 1.0 : 0.8,
          response: 0.35,
          velocity: collapseVelocity ?? 0,
        );
      } else if (oldWidget.expandedDocId == null) {
        _expandController.springTo(1, dampingRatio: 1.0, response: 0.35);
      } else {
        layoutChanged = true;
      }
      // 记下展开的那张卡：收起时 expandedDocId 先变 null，
      // 布局仍按这张卡展开、直到展开进度回到 0（第 3 条）。
      if (widget.expandedDocId != null) {
        _lastExpandedDocId = widget.expandedDocId;
        // v1.0.24：一次新的展开开始，之前上滑前进手势的残留标记清掉——
        // 松手取消后标记故意保留到回弹弹簧跑完（面板顺序见
        // [_panelUnderCards]），但新展开与它无关，必须清，否则面板
        // 会在展开中途沉到卡片之下。
        _advanceTarget = null;
        _advanceCollapseOnly = false;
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
    } else {
      // id 顺序没变、但内容变了（编辑页改了类型/名称/号码等）：
      // _displayDocs 是本地快照，只比 id 顺序会一直留着旧记录，
      // 卡片颜色与文案就停在旧类型上——改类型后回首页仍显示
      // 户口本、重启才变保险，就是这个原因。按 id 原地换成新记录，
      // 本地顺序不动（拖动排序进行中也不受影响）。
      final fresh = {for (final d in widget.docs) d.id: d};
      var contentChanged = false;
      for (var i = 0; i < _displayDocs.length; i++) {
        final updated = fresh[_displayDocs[i].id];
        if (updated != null && !_sameContent(_displayDocs[i], updated)) {
          _displayDocs[i] = updated;
          contentChanged = true;
        }
      }
      if (contentChanged) layoutChanged = true;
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

  /// 两条记录除 id/排序/时间戳外的内容是否一致（类型、名称、号码、
  /// 字段、备注等）。id 顺序不变但内容变了时，didUpdateWidget
  /// 靠它发现、把 _displayDocs 原地换新；updatedAt 不参与比较——
  /// 每次保存都会刷新它，算进去等于每次都判变。
  bool _sameContent(DocumentRecord a, DocumentRecord b) {
    return a.typeId == b.typeId &&
        a.label == b.label &&
        a.number == b.number &&
        a.issueDate == b.issueDate &&
        a.expiryDate == b.expiryDate &&
        a.notes == b.notes &&
        a.memberId == b.memberId &&
        a.hidden == b.hidden &&
        a.deletedAt == b.deletedAt &&
        a.sourcePdfPath == b.sourcePdfPath &&
        _mapEquals(a.fields, b.fields) &&
        _mapEquals(a.fieldConfidence, b.fieldConfidence);
  }

  /// 两个小 map 内容是否一致（键与值逐项比）。
  bool _mapEquals<K, V>(Map<K, V> a, Map<K, V> b) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) || b[entry.key] != entry.value) {
        return false;
      }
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
    _gapController.dispose();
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

  /// 轮播时两张卡之间的实际间距，恒等于 peekHeight。
  /// v1.0.26：之前这里按切换进度把间距拉开（最大 +15%），
  /// 卡片 top = (index - s) * pitch(s)——呼吸项被卡片离滚动
  /// 位置的距离放大：最底下那张卡的呼吸幅度可达 50px，与
  /// 每张 56px 的基础位移相当，于是它的屏上位置对 s 非单调：
  /// 探针实测慢速上滑时末卡顶边 5 次往回走、单步最多 16px，
  /// 快甩落位时也往回摆约 8px——就是用户说的“上下滑不丝滑、
  /// 多余的抖动”。吸附弹簧本身是干净的（s 单调落位、过冲
  /// 不到半个 px），位移补偿弹簧滑动时也不触发（只在布局
  /// 代际变化时跑），抖动只来自这个 pitch 呼吸。间距恒定后
  /// 卡堆整体刚性平移，每张卡的 top 对 s 严格单调、与卡数无关。
  double _carouselPitch() => widget.peekHeight;

  /// 排序拖动/落位时被拖卡的当前顶边（相对量，不含 topOffset）：
  /// 拖动中跟手指（抓取槽位 + 位移），落位中跟弹簧（新槽位 + 余量）。
  /// 仅在 [_reorderDocId] 非空时调用。
  double _reorderTop() {
    final index = _displayDocs.indexWhere((d) => d.id == _reorderDocId);
    if (index < 0) return _grabSlotTop;
    final s = _offsetController.value;
    return _reorderSettling
        ? (index - s) * _carouselPitch() + _reorderController.value
        : _grabSlotTop + _reorderController.value;
  }

  /// 排序拖动/落位/合拢时，非被拖卡的顶边（相对量，不含 topOffset）：
  /// “整卡缺口跟手指”插值——被拖卡是完整一张卡（200 高、浮在卡堆
  /// 之上），卡堆在它所在位置张开一个同样 200 高的缺口（缺口高 =
  /// peek + _gapController.value，缺口弹簧满格时正好放进一张整卡），
  /// 缺口之外的卡排成紧凑槽位；缺口跟着被拖卡顶边连续滑动。
  ///
  /// 根因（v1.0.28 录屏 727d7746）：v1.0.28 把被拖卡裁成 56px 的
  /// 带子、缺口也只有 56 高——拖动中途只有条子在滑、卡身留在原地，
  /// 看着像卡被撕成两截。用户要求拖动时整张卡跟着手指走。
  /// v1.0.27 的教训仍要守住：被拖卡全高浮在最上层时，它的边扫过
  /// 邻卡标题行会把标题拦腰切——所以缺口必须正好在被拖卡正下方
  /// （缺口顶边 = 被拖卡顶边、缺口底边 = 被拖卡底边），邻卡标题
  /// 要么在缺口之上、要么在缺口之下，永远不落在被拖卡的高度
  /// 范围里；正在被越过的那一张从缺口下方连续滑到缺口上方，
  /// 中途藏在被拖卡后面（全程跟手指 1:1，不经过位移补偿弹簧，
  /// 没有滞后、没有突然出现），只在越过尾声从被拖卡顶边后
  /// 连续露出——露出过程约 6px 手指行程（1 帧上下），不是
  /// 长时间拦腰切（v1.0.27 是 13/14 帧）。
  ///
  /// 算法：p = 被拖卡顶边 / peekHeight + s（槽位单位，可取小数），
  /// 夹到 [0, 最后一格]（拖过头时缺口停在端点，不把邻卡推出界）；
  /// g = floor(p)，frac = p − g；缺口高 G = peek + gapExtra。
  /// 去掉被拖卡后其余卡片排成紧凑槽位（下标 i，槽顶 i）：
  /// - 缺口上方的卡不动（槽顶 i）；
  /// - 缺口下方的卡整体下移一个缺口 G（槽顶 i 的屏上位置 + G）；
  /// - 正在被越过的那一张（下标 g），槽顶从 (g + G) 连续滑到 g
  ///   （frac = 0 时在缺口下方、frac = 1 时在缺口上方）。
  ///   它穿缺口时标题两边各短暂探出一次：钻进时从被拖卡底边下
  ///   （frac 0→0.11）、探出时从被拖卡顶边后（frac 0.78→0.89），
  ///   各约 6px 手指行程、1～2 帧，是连续揭示，不是长时间拦腰切。
  /// 缺口合拢时 G 从 200 收回 56：下面那张卡从被拖卡底边连续
  /// 上滑到最终槽位，落位成“插进卡堆”的样子（见 _startGapClose）。
  double _gapTopFor(String id) {
    var ci = -1;
    var k = 0;
    for (final d in _displayDocs) {
      if (d.id == _reorderDocId) continue;
      if (d.id == id) {
        ci = k;
        break;
      }
      k++;
    }
    if (ci < 0) return 0;
    final s = _offsetController.value;
    final last = _displayDocs.length - 1;
    final p =
        (_reorderTop() / widget.peekHeight + s).clamp(0.0, last.toDouble());
    final g = p.floor();
    final frac = p - g;
    // 弹簧过冲时缺口不超整卡高（超出的 2px 会让缺口底边与被拖卡
    // 底边错开、露出一条底色缝）。
    final gap =
        widget.peekHeight +
        _gapController.value.clamp(
          0.0,
          widget.cardHeight - widget.peekHeight,
        );
    double top;
    if (ci < g) {
      top = (ci - s) * widget.peekHeight;
    } else if (ci > g) {
      top = (ci - s) * widget.peekHeight + gap;
    } else {
      top = (g - s) * widget.peekHeight + gap * (1 - frac);
    }
    return top;
  }

  /// 某张卡在当前状态下的目标 top（不含位移补偿与左滑让位）。
  ///
  /// 顶部偏移只加在最终位置上：抓取槽位（_grabSlotTop）与换位计算
  /// 都是相对量，不含偏移，两边一致、不参与偏移。
  double _layoutTop(String id) {
    final index = _displayDocs.indexWhere((d) => d.id == id);
    if (index < 0) return widget.topOffset;
    final s = _offsetController.value;
    final carouselTop = (index - s) * _carouselPitch();
    // 第 3 条：布局按“视觉展开态”插值——收起动画进行中 expandedDocId
    // 已是 null，但展开进度 e 还没回到 0，仍按展开布局走、由 e 带回
    // 轮播位；否则收起瞬间所有卡跳回轮播位、面板也立刻消失（卡顿感的
    // 另一半来源）。展开卡 id 取布局用的那张（收起中是上张展开卡）。
    final layoutExpandedId = _layoutExpandedDocId;
    // v1.0.25：这里不用 kExpandSettledEpsilon 门限——e 直接进下面
    // 的 lerp，top 随 e 连续回到轮播位；用门限会在 e 跌破 0.01 的
    // 那一帧把 top 从 lerp 值瞬间切到轮播值（探针：点按收起收尾
    // f23→f24 全卡跳约 4~5px）。门限只留在 _visuallyExpanded
    // （手势守卫）与 build 的面板显隐里，那两处切的是布尔状态、
    // 不产生位置跳变。
    final visuallyExpanded = layoutExpandedId != null;
    double expandedTop;
    if (!visuallyExpanded) {
      expandedTop = carouselTop;
    } else if (id == layoutExpandedId) {
      expandedTop = 0;
    } else {
      var k = 0;
      for (final d in _displayDocs) {
        if (d.id == layoutExpandedId) continue;
        if (d.id == id) break;
        k++;
      }
      if (k >= widget.maxVisibleOthers) {
        // 第 3 条：展开态只留约两张在下面露边，排在后面的收到屏幕
        // 下方、不显示；收起/换卡时沿展开插值滑回轮播位，不跳变。
        expandedTop =
            _stackHeight + (k - widget.maxVisibleOthers) * widget.edgeHeight;
      } else {
        expandedTop =
            widget.cardHeight +
            widget.gap +
            _currentInfoHeight +
            widget.gap +
            k * widget.edgeHeight;
      }
    }
    // 长按拖动中的卡：跟手指走（不参与展开插值，排序时本就是轮播态）。
    // 插值系数用 [_cardLerpFactor]（= e）：收起时卡片随面板回收
    // 一起滑回槽位、做插入效果（第 4 条 v1.0.20），不是等面板
    // 收完才动——v1.0.21 的两段式（面板收完卡片才动）已在 v1.0.22
    // 删除，见 [_panelRevealFactor] 的探针结论。
    final double base;
    if (id == _reorderDocId) {
      base = _reorderTop();
    } else if (_reorderDocId != null) {
      // 排序进行中：非被拖卡按间隙插值让位（见 _gapTopFor），
      // 不走轮播槽位——槽位是离散的、手指是连续的，离散换位 +
      // 弹簧滞后就是邻卡标题先被盖住、后突然露出来的根因。
      base = _gapTopFor(id);
    } else {
      base = lerpDouble(carouselTop, expandedTop, _cardLerpFactor)!;
    }
    return widget.topOffset + base;
  }

  /// 左滑露出量（0..1，第 2 条 v1.0.19）：按左滑位移占操作区宽度
  /// 的比例算；操作区打开时为 1，手指拖动时跟手变化。
  double get _swipeReveal {
    if (_swipeDocId == null) return 0;
    return (-_swipeController.value / kSwipeActionsWidth).clamp(0.0, 1.0);
  }

  /// 左滑时下方卡片的让位下移量（第 2 条 v1.0.19）：被滑的卡留在原位，
  /// 它下方的卡整体往下移、让出位置露出这张卡和右侧的操作区——
  /// 不再像 v1.0.18 那样把被滑卡提到一堆卡片的最前面（用户说突兀）。
  /// 让出量 = 卡高 − 被滑卡与下一张卡在当前布局下的间距（轮播态是
  /// peekHeight，展开态折叠卡之间是 edgeHeight，展开卡本身与下一张
  /// 间距已大于卡高、让出量为 0）；按露出量插值，松手回弹或完成时
  /// 下方卡片跟随复位。只改位置，不改卡片顺序。
  double _swipeRevealOffset(String id) {
    final reveal = _swipeReveal;
    if (reveal <= 0) return 0;
    final swipedIndex = _displayDocs.indexWhere((d) => d.id == _swipeDocId);
    final index = _displayDocs.indexWhere((d) => d.id == id);
    if (swipedIndex < 0 || index <= swipedIndex) return 0;
    if (swipedIndex + 1 >= _displayDocs.length) return 0;
    final swipedTop = _layoutTop(_swipeDocId!);
    final nextTop = _layoutTop(_displayDocs[swipedIndex + 1].id);
    final amount = (widget.cardHeight - (nextTop - swipedTop)).clamp(
      0.0,
      widget.cardHeight,
    );
    return reveal * amount;
  }

  /// 某张卡在当前状态下的目标 top（不含位移补偿，含左滑让位）。
  double _computeTop(String id) => _layoutTop(id) + _swipeRevealOffset(id);

  /// 某张卡的屏上 top（含位移补偿）。
  double _visualTop(String id) =>
      _computeTop(id) + _topOffsetController(id).value;

  /// 下方折叠区的顶边（堆叠局部坐标）= 信息面板底边；展开态下从
  /// 这里往下是折叠收起的卡片。第 6 条的上滑手势只认从这里开始的拖动，
  /// 信息面板自身的纵向滚动不受影响。
  double get _collapsedAreaTop =>
      widget.topOffset + widget.cardHeight + widget.gap + _currentInfoHeight;

  /// 面板画在卡片之上还是之下（v1.0.24，收起白带 bug 的根因）：
  ///
  /// 面板顶边贴着展开卡底边、底边伸进卡堆——收起/展开中途，
  /// 面板矩形与下方正滑回槽位的卡片必然重叠（e≈0.5 时面板
  /// 240..372、下一张卡 244..444，重叠 128px）。静态顺序
  /// 两头只能保一头：面板恒在上，展开好看、收起时白底像纸片
  /// 盖在卡片上（v1.0.23 用户录屏 f_055）；面板恒在下，收起
  /// 干净、展开中途面板却被下方卡片盖掉大半、标题出现晚约 0.1s。
  /// 两者是同一组帧的时间反演，静态顺序无法同时满足——
  /// 所以顺序按“正在打开还是正在收起”分：
  /// - 打开（expandedDocId 非空、无收起手势）：面板在最上，
  ///   展开中途完整可见（与 v1.0.23 之前一致）；
  /// - 收起（expandedDocId 已空、e 还没回 0；或下滑/上滑收起
  ///   手势进行中）：面板沉到所有卡片之下，往上滑的卡片盖住
  ///   它、像被卡堆收进去一样消失，绝不出现白带子盖卡。
  /// 切换点都没有重叠：打开→收起的切换发生在 e=1（面板与下
  /// 方卡无重叠）；收起手势的切换发生在位移为 0（重叠从 12px
  /// 位移后才开始）；收起到位后 e→0、面板高度归零——切换
  /// 本身不可见，不会闪一下。
  /// 上滑前进手势的残留标记（_advanceTarget/_advanceCollapseOnly）
  /// 在松手取消后故意不清（见 _onVerticalDragEnd）：回弹回展开
  /// 态的弹簧进行中面板仍沉在下面、平滑露出；一次新的展开
  /// （didUpdateWidget）或下一次拖动开始时再清——残留标记
  /// 只影响面板顺序，不影响手势判定（手势只在拖动进行中读它，
  /// 拖动开始时一定先重设）。
  bool get _panelUnderCards {
    // 收起弹簧进行中：expandedDocId 已空、e 还没回 0。
    if (widget.expandedDocId == null) return _visuallyExpanded;
    // 下滑收起手势：卡片被往下拉、面板应沉进卡堆。
    if (_downController.value > 0) return true;
    // 上滑前进手势：下一张卡升起时面板沉在它之下。
    if (_advanceTarget != null || _advanceCollapseOnly) return true;
    return false;
  }

  /// 展开信息面板的揭示系数（0..1，第 1、4 条 v1.0.20）：
  /// 展开与收起都跟 e 走——面板与卡片共用同一根弹簧、同一条曲线，
  /// 是一个连续动作，不是两段先后接起来的。v1.0.21 的两段式
  /// （e 高于 0.15 只收面板、低于 0.15 只插卡片）已在 v1.0.22 删除：
  /// 探针实测两段表观速度差 2.4 倍（面板峰速 3356px/s、卡片峰速
  /// 8022px/s），换手处卡片速度一帧从 0 跳到 6801px/s，面板收完时
  /// 两者之间张开 444px 空带——这就是用户说的“两个动画拼在一起”。
  /// 同 e 驱动时峰速比只剩行程比 1.39（面板 2853、卡片 3962，
  /// 同时达到峰值、一起衰减），面板底边与折叠卡顶边的间隙从 -12
  /// 单调变到 +156、无反转、无速度跳变；展开与收起互为时间反演。
  /// 面板从第一帧起不透光、只用裁剪高度揭示（第 1 条 v1.0.20）。
  double get _panelRevealFactor => _expandController.value.clamp(0.0, 1.0);

  /// 卡片位置的展开插值系数（0 轮播 → 1 展开）：
  /// 与 [_panelRevealFactor] 同一条 e 曲线——收起时面板回收的
  /// 同时卡片就开始滑回槽位、做插入效果；展开时同样。展开与
  /// 收起互为时间反演，同一根弹簧、同一个动作。
  double get _cardLerpFactor => _expandController.value;

  /// 上滑前进的当前进度（0 = 还在展开态，1 = 已完全折叠 + 前进一格）：
  /// 手指上滑的距离按轮播单位（peekHeight）换算，再除以本次行程
  /// （目标偏移 − 起始偏移，一般为一格），最后乘拖动幅度系数
  /// （第 5 条 v1.0.19：0.5，拖动时卡堆跟手变慢一半；松手判定与
  /// 落点不变）。最后一张卡只折叠不前进时，行程就是折叠本身
  /// （进度只按拖动距离算）。
  double get _advanceProgress {
    final travel = _advanceTarget != null
        ? _advanceTarget! - _advanceStartOffset
        : (_advanceCollapseOnly ? 1.0 : 0.0);
    if (travel <= 0.01) return 0;
    return (((-_dragDy / widget.peekHeight) / travel) * kAdvanceDragScale)
        .clamp(0.0, 1.0);
  }

  // ---------- 轮播拖动 / 下滑收起（整叠纵向手势） ----------

  void _onVerticalDragStart(DragStartDetails details) {
    if (_reorderDocId != null) return;
    // 左滑操作区打开时开始竖滑：先收起操作区（第 13 条）。
    _closeSwipeActions();
    if (_expanded) {
      _downController.value = 0;
      _dragDy = 0;
      // 第 6 条：记下本次拖动是否从下方折叠区开始。
      // 2026-12-02 修法：从下方折叠区起手的上滑一律只折叠、不前进——
      // 收起后卡堆停在原位，回到卡堆视图（用户原话：“上滑下方卡片
      // 改成回到卡堆，不要再多一个滑动的效果了”）。旧行为是前进到
      // 下一张（_advanceTarget = index + 1），收起之外多了一段卡堆
      // 滑动；最后一张本来就是只折叠，现在推广到所有卡。
      _upSwipeFromCollapsed = details.localPosition.dy >= _collapsedAreaTop;
      if (_upSwipeFromCollapsed) {
        _advanceTarget = null;
        _advanceCollapseOnly = true;
      } else {
        _advanceTarget = null;
        _advanceCollapseOnly = false;
      }
      _advanceStartOffset = _offsetController.value;
      _advanceStartExpand = _expandController.value;
      _advanceLatched = false;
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
      if ((_dragDy <= 0 || _advanceLatched) &&
          (_advanceTarget != null || _advanceCollapseOnly)) {
        // 第 6 条：上滑前进——拖动实时驱动进度（跟手）：展开进度
        // 从起点向 0 走、轮播偏移从起点向目标走，两者都按手指位置
        // 直接给控制器赋值，AnimatedBuilder 每帧重建，60fps 不跳变。
        // 最后一张卡只折叠不前进（第 6 条 v1.0.19）：只驱动展开进度，
        // 轮播偏移不动、收起后停在全览原地。
        // 2026-12-07：起步后闩住（见 _advanceLatched），回落也不切
        // 回下滑分支，进度 p 按 _dragDy 钳在 [0,1] 平滑回落。
        _advanceLatched = true;
        final p = _advanceProgress;
        _expandController.value = _advanceStartExpand * (1 - p);
        if (_advanceTarget != null) {
          _offsetController.value =
              _advanceStartOffset + p * (_advanceTarget! - _advanceStartOffset);
        }
        _downController.value = 0;
        return;
      }
      // 下滑收起：先把上滑进度复位（若之前上滑过），再跟手往下拉
      // （带阻力，最多 200px）。
      if (_expandController.value < _advanceStartExpand) {
        _expandController.value = _advanceStartExpand;
        _offsetController.value = _advanceStartOffset;
      }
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
    _advanceLatched = false;
    if (_expanded) {
      final target = _advanceTarget;
      // 第 6 条：上滑前进的松手判定——本次上滑过（_dragDy < 0），且
      // 拖过一半（进度 ≥ 0.5）或向上甩得够快 → 顺势完成：展开进度与
      // 轮播偏移从当前跟手位置弹簧到终点、同时收起，不跳变；
      // 没过判定 → 两者一起弹簧回展开态起点。
      // 最后一张卡只折叠不前进（第 6 条 v1.0.19）：只判定展开进度，
      // 轮播偏移不动、收起后停在全览原地。
      if ((target != null || _advanceCollapseOnly) && _dragDy < 0) {
        final p = _advanceProgress;
        final velocity = details.velocity.pixelsPerSecond.dy;
        // 第 6 条 v1.0.20：展开进度与轮播偏移在拖动中由手指直接驱动，
        // 松手时它们有真实速度，必须继承给回弹弹簧——否则手指还在
        // 向上甩、动画却从 0 速度起步，先停顿再弹。
        // e = _advanceStartExpand * (1 - p)，
        // p = ((-dragDy / peekHeight) / travel) * kAdvanceDragScale，
        // 所以 de/dt = _advanceStartExpand * velocity.dy *
        // kAdvanceDragScale / (peekHeight * travel)；
        // s = _advanceStartOffset + p * travel，
        // 所以 ds/dt = -velocity.dy * kAdvanceDragScale / peekHeight。
        // 注意偏移速度是手指速度的 kAdvanceDragScale 倍（0.5），
        // 不是手指原速——直接传原速（旧代码）会让落位弹簧多冲半张卡。
        final travel = target != null
            ? target - _advanceStartOffset
            : (_advanceCollapseOnly ? 1.0 : 0.0);
        // 第 2 条 v1.0.21：上滑前进的松手速度限幅——快甩时换算出的
        // 展开/偏移速度可达 18 张/秒，弹簧会多冲半张卡才落位
        // （探针实测：v=17.9 时 s 冲到 1.36）；限幅到 2.7 后
        // 超调 ≤ 0.02 张，多张快甩的行程不受影响（落点由
        // snapCarouselIndex 的动量投射决定，与初速度无关）。
        final expandVelocity = clampSpringVelocity(
          travel > 0.01
              ? _advanceStartExpand *
                    velocity *
                    kAdvanceDragScale /
                    (widget.peekHeight * travel)
              : 0.0,
        );
        final offsetVelocity = clampSpringVelocity(
          -velocity * kAdvanceDragScale / widget.peekHeight,
        );
        if (p >= kAdvanceProgressThreshold ||
            velocity < -kAdvanceFlingVelocity) {
          HapticFeedback.selectionClick();
          // 第 6 条 v1.0.20：e 的回弹速度经 _collapseVelocity 递给
          // didUpdateWidget 的收起弹簧——这里直接 springTo 会被
          // onCollapse 触发的重建覆盖（见字段注释）。轮播偏移的
          // 弹簧不受影响（didUpdateWidget 不动它），直接起。
          _collapseVelocity = expandVelocity;
          if (target != null) {
            _offsetController.springTo(
              target,
              dampingRatio: 0.8,
              response: 0.35,
              velocity: offsetVelocity,
              instant: reduceMotion(context),
            );
          }
          widget.onCollapse();
        } else {
          _expandController.springTo(
            1,
            dampingRatio: 0.8,
            response: 0.35,
            velocity: expandVelocity,
            instant: reduceMotion(context),
          );
          if (target != null) {
            _offsetController.springTo(
              _advanceStartOffset,
              dampingRatio: 0.8,
              response: 0.35,
              velocity: offsetVelocity,
              instant: reduceMotion(context),
            );
          }
        }
        // v1.0.24：松手后 _advanceTarget/_advanceCollapseOnly 故意不清——
        // 没过判定的回弹（弹回展开态）进行中面板仍沉在卡片之下、
        // 平滑露出；清掉它面板会一帧跳到卡片之上（白面板闪现）。
        // 下一次拖动开始（_onVerticalDragStart）或一次新的展开
        // （didUpdateWidget）时再清；手势判定只在拖动进行中读它，
        // 残留不影响判定。
        return;
      }
      final dy = _downController.value;
      final velocity = details.velocity.pixelsPerSecond.dy;
      // 下滑够远或甩得够快 → 收起：位移与展开进度一起弹簧回 0，
      // 卡片从“被往下拉的位置”连续滑回轮播位，不跳变。
      // 第 6 条 v1.0.20：把松手时的手指速度继承给回弹弹簧——
      // 手指还在往下甩，卡片应先顺着手指继续往下、再弹回来；
      // 从 0 起步会先停顿一下再弹（弹簧模拟：无速度时 50ms 内
      // 位移从 120 掉到 83，有 2000px/s 时先升到 123 再回）。
      if (dy > kCollapseDragThreshold || velocity > 600) {
        _downController.springTo(
          0,
          dampingRatio: 0.8,
          response: 0.3,
          velocity: velocity,
          instant: reduceMotion(context),
        );
        widget.onCollapse();
      } else {
        _downController.springTo(
          0,
          dampingRatio: 0.8,
          response: 0.3,
          velocity: velocity,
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
    // 第 6 条 v1.0.20：回弹初速度用视觉速度（橡皮筋斜率衰减后），
    // 不是手指 raw 速度——否则快速下拉松手后弹簧一头扎下去再弹回。
    // 第 2 条 v1.0.21：再限幅——短距离快甩时越界量小、橡皮筋斜率
    // 衰减不够（探针实测：从 -0.14 以 -18.3 起步会扎到 -0.53），
    // 限幅后回弹只比松手位深约 0.02 张。
    final velocityUnits = clampSpringVelocity(
      carouselReleaseVelocity(
        velocityPxPerSecond: details.velocity.pixelsPerSecond.dy,
        peekHeight: widget.peekHeight,
        preRubberband: _dragStartOffset - _dragDy / widget.peekHeight,
        maxIndex: (count - 1).toDouble(),
      ),
    );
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
    _advanceLatched = false;
    if (_expanded) {
      // 第 6 条：上滑前进被打断时弹回展开态（最后一张卡只折叠时
      // 也一样：轮播偏移没动过，只弹回展开进度）。
      if ((_advanceTarget != null || _advanceCollapseOnly) && _dragDy < 0) {
        _expandController.springTo(
          1,
          dampingRatio: 1.0,
          response: 0.35,
          instant: reduceMotion(context),
        );
        if (_advanceTarget != null) {
          _offsetController.springTo(
            _advanceStartOffset,
            dampingRatio: 0.8,
            response: 0.35,
            instant: reduceMotion(context),
          );
        }
        // v1.0.24：同 _onVerticalDragEnd——取消后标记不清，
        // 回弹弹簧进行中面板仍沉在下面；下次拖动或新展开时再清。
      }
      _downController.springTo(
        0,
        dampingRatio: 0.8,
        response: 0.3,
        instant: reduceMotion(context),
      );
    }
  }

  // ---------- 左滑操作：隐藏 / 删除（第 13 条，单张卡横向手势） ----------
  //
  // 方向：向左滑（手指从右向左）。与第 9 条内页右滑返回是反方向，
  // 且返回手势只在详情/编辑等内页生效、首页卡片没有返回手势，
  // 两者互不冲突；长按拖动排序、竖滑轮播也不受影响。
  // 松手过阈值时不直接弹确认框，而是弹簧停在操作区宽度处，
  // 露出“隐藏 + 删除”两个按钮，点哪个走哪个：
  // - 隐藏：直接隐藏（无确认，设置－已隐藏里可取消隐藏）；
  // - 删除：弹确认框（防误删），确认后放进“最近删除”（第 14 条）。

  /// 收起已展开的左滑操作区（弹簧回 0）。操作区打开时竖滑轮播、
  /// 点卡片本身、或在别的卡上开始左滑都会先调它。
  /// 第 4 条 v1.0.21：左滑失败（没过阈值）的回弹走这条路——
  /// 响应放慢（0.45，比默认 0.3 慢一档）、阻尼比 0.8 的欠阻尼、
  /// 初速度继承松手时的手指速度（不要从 0 起步、也不要瞬间吸回）；
  /// 旧做法是 response 0.3 且无速度，回弹又快又生硬。
  /// 左滑成功（滑过阈值停在操作区）不走这里，用自己的弹簧（0.35）。
  ///
  /// 根因（第 4 条修时发现的既有 bug）：卡片位移是
  /// `doc.id == _swipeDocId ? _swipeController.value : 0.0`，
  /// 旧代码启动弹簧后立刻把 _swipeDocId 置空，弹簧跑着没人读、
  /// 卡片在松手瞬间直接跳回原位——用户说的“回弹太快生硬”
  /// 其实是没有回弹动画。所以 _swipeDocId 必须保持到弹簧跑完
  /// 再清（_swipeActionsOpen 同理），回弹期间卡片继续跟弹簧值走。
  /// 代数 [_swipeCloseGeneration] 防重入：收起中途又调一次收起
  /// （如竖滑轮播时）或别的卡开始左滑时，旧的完成回调不再清 id。
  int _swipeCloseGeneration = 0;

  void _closeSwipeActions({double velocity = 0, double response = 0.3}) {
    if (_swipeDocId == null) return;
    final docId = _swipeDocId;
    final generation = ++_swipeCloseGeneration;
    _swipeController
        .springTo(
          0,
          dampingRatio: 0.8,
          response: response,
          velocity: velocity,
          instant: reduceMotion(context),
        )
        .then((_) {
          if (!mounted) return;
          if (_swipeCloseGeneration != generation) return;
          if (_swipeDocId != docId) return;
          setState(() {
            _swipeDocId = null;
            _swipeActionsOpen = false;
          });
        });
  }

  /// 横滑位移瞬间归零（2026-12-02 返回晃动）：详情页推入时调用——
  /// 此时详情页正盖上来，卡片一帧归位看不见；若用弹簧回 0，
  /// 推入 400ms 里大残留未必归零，返回时仍晃。必须先 stop
  /// （停掉在跑的弹簧，否则下一帧模拟值会把归零顶回去），
  /// 再置 0、清 id，并递增 _swipeCloseGeneration 让挂起的
  /// 收起回调不再清状态。值变化会通知 AnimatedBuilder 重建，
  /// 卡片位置随之归零，不用另调 setState。
  void _resetSwipeInstant() {
    _swipeController.stop();
    _swipeController.value = 0;
    _swipeCloseGeneration++;
    _swipeDocId = null;
    _swipeActionsOpen = false;
  }

  void _onHorizontalDragStart(DragStartDetails details, DocumentRecord doc) {
    // 第 3 条 v1.0.19：展开态也不禁左滑——点开卡片后左滑隐藏/删除
    // 必须仍有效（v1.0.18 第 5 条的禁用已删掉）。横向与纵向手势
    // 的冲突交给手势竞技场：横向拖动归左滑、纵向归展开/收起，
    // 不再一禁了之。长按拖动排序进行中仍不开始左滑。
    if (_reorderDocId != null) return;
    // 在别的卡上开始左滑：已打开的操作区直接收起（不弹动画）。
    if (_swipeDocId != null && _swipeDocId != doc.id) {
      _swipeDocId = null;
      _swipeActionsOpen = false;
      _swipeController.value = 0;
    }
    // 同一张卡、操作区已打开（或正在收起/打开弹簧途中）：
    // 从当前值接着拖，不要置 0——置 0 会让 _swipeReveal 一帧归零，
    // 下方卡片的让位量和卡片自己的 dx 一起瞬间归零、没有过渡
    // （v1.0.22 录屏：右滑取消时下方卡片一帧弹上去约 130px）。
    // 只有全新左滑（操作区没打开）才从 0 起。
    // 和 v1.0.21 修过的 bug 同一类：收起时立刻清 _swipeDocId
    // 导致弹簧无人读；这次是拖动开始时清控制器值。
    final continuingOpen = _swipeDocId == doc.id && _swipeActionsOpen;
    _swipeDocId = doc.id;
    if (!continuingOpen) {
      _swipeController.value = 0;
      _swipeActionsOpen = false;
    }
    // 阈值状态按保留下来的初值初始化：已过阈值就从 true 开始，
    // 否则拖动中第一次过阈值时才震动提示（见 update）。
    _swipePastThreshold = _swipeController.value < -kSwipeActionsThreshold;
  }

  void _onHorizontalDragUpdate(DragUpdateDetails details, DocumentRecord doc) {
    if (_swipeDocId != doc.id) return;
    var dx = _swipeController.value + details.delta.dx;
    // 向右只允许一点点（橡皮筋），向左滑过操作区宽度后也橡皮筋收力
    // （第 7 条）：卡片不会无限左移、露出操作区之外的透明空洞。
    if (dx > 0) {
      dx = rubberband(dx, 200);
    } else if (dx < -kSwipeActionsWidth) {
      dx =
          -kSwipeActionsWidth -
          rubberband(-dx - kSwipeActionsWidth, kSwipeActionsWidth);
    }
    _swipeController.value = dx;
    if (!_swipePastThreshold && dx < -kSwipeActionsThreshold) {
      _swipePastThreshold = true;
      HapticFeedback.lightImpact();
    } else if (_swipePastThreshold && dx >= -kSwipeActionsThreshold) {
      _swipePastThreshold = false;
    }
  }

  void _onHorizontalDragEnd(DragEndDetails details, DocumentRecord doc) {
    if (_swipeDocId != doc.id) return;
    final dx = _swipeController.value;
    if (dx >= -kSwipeActionsThreshold) {
      // 没过阈值：柔和弹回（第 4 条 v1.0.21）——响应放慢、
      // 继承松手时的手指速度（_swipeController 单位是 px，
      // 速度直接传 px/s，不走张/秒的限幅）。
      _closeSwipeActions(
        velocity: details.velocity.pixelsPerSecond.dx,
        response: 0.45,
      );
      return;
    }
    // 滑过阈值：弹簧停在操作区宽度处，露出隐藏与删除，不弹确认框。
    // 第 7 条：归位弹簧带轻微超调（阻尼比 0.8，与轮播吸附一致），
    // 临界阻尼（1.0）手感发死。
    _swipeActionsOpen = true;
    _swipeController.springTo(
      -kSwipeActionsWidth,
      dampingRatio: 0.8,
      response: 0.35,
      instant: reduceMotion(context),
    );
  }

  void _onHorizontalDragCancel(DocumentRecord doc) {
    if (_swipeDocId != doc.id) return;
    _closeSwipeActions();
  }

  /// 操作区打开时点任意卡片：先收起操作区，不展开卡片
  /// （点一下收起，再点才是展开）。
  void _onCardTap(DocumentRecord doc) {
    if (_swipeActionsOpen) {
      _closeSwipeActions();
      return;
    }
    // 横滑残留清零（2026-12-02 返回晃动）：右滑橡皮筋（或左滑未过
    // 阈值）松手后弹簧还没跑完就点开卡片，残留位移会带进展开态、
    // 再带进详情页；点返回时它在视差回位上叠加一段横向回弹，卡片
    // 看起来晃一下。点卡展开时先弹簧回 0，展开动画 + 详情页推入
    // 的时间里它已归零，返回时不再多动。
    if (_swipeDocId != null) {
      _closeSwipeActions();
    }
    widget.onTapCard(doc);
  }

  /// 操作区里点“隐藏”：收起操作区，父组件写库隐藏并刷新。
  void _onHideTap(DocumentRecord doc) {
    _closeSwipeActions();
    widget.onHide(doc);
  }

  /// 操作区里点“删除”：弹确认框（防误删），确认后放进“最近删除”
  /// （第 14 条：30 天内可在设置－最近删除中恢复）。
  Future<void> _onDeleteTap(DocumentRecord doc) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('删除「${widget.typeName(doc.typeId)}」？'),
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
    if (!mounted) return;
    _closeSwipeActions();
    if (confirmed == true) widget.onDelete(doc);
  }

  /// 左滑操作区里的一个按钮（80px 宽、整卡高）：图标 + 文字，
  /// 点按区域就是整块，不用精确点文字。
  /// [borderRadius]：按钮自身的圆角——隐藏按钮右侧、删除按钮左侧
  /// 与卡片同圆角（2026-12-02：隐藏按钮右侧也应该有卡片弧线；
  /// 两按钮相邻边的圆角一起给，接缝处才看得出弧线：只给隐藏
  /// 按钮右侧圆角会被同色底色盖住、看不出变化）。
  Widget _swipeActionButton(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    Color? background,
    Color? foreground,
    BorderRadius borderRadius = BorderRadius.zero,
  }) {
    final theme = Theme.of(context);
    final bg = background ?? theme.colorScheme.surfaceContainerHigh;
    final fg = foreground ?? theme.colorScheme.onSurface;
    return ClipRRect(
      borderRadius: borderRadius,
      child: Material(
        color: bg,
        child: InkWell(
          onTap: onTap,
          child: SizedBox(
            width: kSwipeActionsWidth / 2,
            height: double.infinity,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: fg),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ---------- 长按拖动排序 ----------

  void _onLongPressStart(LongPressStartDetails details, DocumentRecord doc) {
    // 同第 5 条：收起动画进行中也禁长按排序（与左滑同一窗口）。
    if (_visuallyExpanded) return;
    final index = _displayDocs.indexWhere((d) => d.id == doc.id);
    if (index < 0) return;
    _reorderDocId = doc.id;
    _grabSlotTop = (index - _offsetController.value) * _carouselPitch();
    _reorderSlot = index;
    _reorderSettling = false;
    _reorderClosing = false;
    _reorderGeneration++;
    _reorderController.value = 0;
    // 缺口张开：卡堆在被拖卡位置让出整卡高的缺口（缺口弹簧约 0.2s，
    // 欠阻尼 0.8）。张开过程里下面的卡从被拖卡底边下滑出来——
    // 标题是连续露出来的，不是被切的；张开后缺口正好放进一张
    // 整卡，被拖卡再怎么跟手指走也不盖任何一行标题。
    _gapController.springTo(
      widget.cardHeight - widget.peekHeight,
      dampingRatio: 0.8,
      response: 0.2,
      instant: reduceMotion(context),
    );
    HapticFeedback.mediumImpact();
    setState(() {});
  }

  void _onLongPressMoveUpdate(
    LongPressMoveUpdateDetails details,
    DocumentRecord doc,
  ) {
    if (_reorderDocId != doc.id) return;
    _reorderController.value = details.offsetFromOrigin.dy;
    // 拖动中不换位：顺序只在松手时定（见 _onLongPressEnd）。
    // 间隙插值（_gapTopFor）让邻卡跟手指连续让位——越过中线就换位 +
    // 位移补偿弹簧的做法，会让被挤开的卡先被全高的被拖卡盖住、再靠
    // 弹簧追赶，探针实测标题被盖满 29px 长达 13/14 帧。
    // 只在跨过槽位中线时给一次触觉反馈（槽位感保留，顺序不动）。
    final p = _reorderTop() / _carouselPitch() + _offsetController.value;
    final slot = p
        .round()
        .clamp(0, _displayDocs.length - 1);
    if (slot != _reorderSlot) {
      _reorderSlot = slot;
      HapticFeedback.selectionClick();
    }
  }

  void _onLongPressEnd(LongPressEndDetails details, DocumentRecord doc) {
    if (_reorderDocId != doc.id) return;
    // 松手时才定顺序：按当前屏上位置四舍五入进槽位，换位后落位弹簧
    // 把余量收到 0。拖动中不换位（见 _onLongPressMoveUpdate）。
    // 换位瞬间间隙插值是连续的：被挤开卡的紧凑下标不变（见 _gapTopFor），
    // 换位前后同一张卡算出的槽顶相同，不会跳一帧。
    final visualTop = _grabSlotTop + _reorderController.value;
    final s = _offsetController.value;
    final targetIndex = ((visualTop / _carouselPitch()) + s).round().clamp(
      0,
      _displayDocs.length - 1,
    );
    final currentIndex = _displayDocs.indexWhere((d) => d.id == doc.id);
    if (targetIndex != currentIndex) {
      final moved = _displayDocs.removeAt(currentIndex);
      _displayDocs.insert(targetIndex, moved);
    }
    // 落点：从当前屏上位置滑进新槽位（先把位移换算成“新槽位 + 余量”，
    // 再弹簧把余量收到 0）。
    final index = _displayDocs.indexWhere((d) => d.id == doc.id);
    final slotTop = (index - _offsetController.value) * _carouselPitch();
    _reorderSettling = true;
    _reorderController.value = visualTop - slotTop;
    final velocity = details.velocity.pixelsPerSecond.dy;
    final generation = _reorderGeneration;
    final ids = _displayDocs.map((d) => d.id).toList();
    // 落位与合拢的衔接（v1.0.30，录屏 5b1e876a）：不等落位弹簧的
    // .then——SpringSimulation.isDone 要求 |x|<1e-3px 且 |v|<1e-3px/s，
    // 探针实测卡在 f13 已肉眼静止、缺口 f32 才开始合拢，中间 18 帧
    // （~290ms）全静止，就是用户说的“卡放进去顿一下”。改成卡一
    // 滑到槽位（余量首次 < 2px）就切画序、开始合拢：衔接点卡在槽
    // 位顶、缺口仍是整卡高、下面那张卡正好从卡底边开始，画序切换
    // 那一帧可见图像相同；合拢与落位弹簧的尾巴并行跑，速度不断。
    // 余量本来就 < 2px（松手时卡已在槽位上）时立即合拢，不等下一帧。
    // 落位弹簧自己的 .then 不再等——v1.0.29 的“残量 < 1px 强制
    // ±1px”只是为了保证 .then 走到，一并删掉。
    var gapStarted = false;
    void settleListener() {
      if (gapStarted) return;
      if (_reorderController.value.abs() > 2.0) return;
      gapStarted = true;
      _reorderController.removeListener(settleListener);
      _startGapClose(ids, notify: true, generation: generation);
    }

    _reorderController.addListener(settleListener);
    settleListener();
    _reorderController.springTo(
      0,
      dampingRatio: 0.8,
      response: 0.3,
      velocity: velocity,
      instant: reduceMotion(context),
    );
  }

  /// 落位/取消的第二段：合拢缺口。
  ///
  /// 调用时被拖卡已滑到目标槽位（余量 < 2px，落位弹簧的尾巴还在
  /// 跑——见 [_onLongPressEnd]），下面那张卡正在缺口底边（= 被拖卡
  /// 底边）。这时先把被拖卡改回自然画序（[_reorderClosing]，
  /// drawOrder 不再强制置顶），再用缺口弹簧把缺口从整卡高合拢回
  /// 一个 peek——下面的卡一边上滑、一边盖住被拖卡的卡身，落位成
  /// “插进卡堆”的样子。画序切换那一帧可见图像相同（下面那张卡
  /// 正好从被拖卡底边开始），合拢全程连续、没有一帧跳变。
  ///
  /// 收尾不等缺口弹簧的 .then：同落位弹簧一样，isDone 的 1e-3
  /// 容差会让回调在肉眼合拢完后还拖约 500ms（v1.0.30 探针：缺口
  /// 704ms 已合拢、onReorder 1248ms 才到），期间竖滑被
  /// [_reorderDocId] 挡住、顺序也迟迟不持久化。缺口余量首次
  /// ≤0.5px（肉眼已合拢）就清状态、回调新顺序；弹簧自己的尾巴
  /// 不再等。中途新拖动会加代号，监听器按代号直接返回并摘掉自己。
  void _startGapClose(
    List<String> ids, {
    required bool notify,
    required int generation,
  }) {
    if (!mounted || generation != _reorderGeneration) return;
    setState(() {
      _reorderClosing = true;
    });
    var done = false;
    void gapListener() {
      if (done) return;
      if (_gapController.value > 0.5) return;
      done = true;
      _gapController.removeListener(gapListener);
      if (!mounted || generation != _reorderGeneration) return;
      setState(() {
        _reorderDocId = null;
        _reorderSettling = false;
        _reorderClosing = false;
      });
      if (notify) widget.onReorder(ids);
    }

    _gapController.addListener(gapListener);
    _gapController.springTo(
      0,
      dampingRatio: 0.8,
      response: 0.3,
      instant: reduceMotion(context),
    );
  }

  void _onLongPressCancel(DocumentRecord doc) {
    if (_reorderDocId != doc.id) return;
    // 取消（手势被打断）：顺序没动过，弹簧把被拖卡送回原槽位，
    // 间隙插值让邻卡跟着连续归位——不要直接清掉（会跳一帧）。
    // 回到原槽位（余量 < 2px）再合拢缺口（与松手同一段
    // _startGapClose），顺序没变、不回调 onReorder。衔接口径与
    // 松手一致（见 _onLongPressEnd）：不等落位弹簧的 .then。
    _reorderSettling = true;
    final generation = _reorderGeneration;
    final ids = _displayDocs.map((d) => d.id).toList();
    var gapStarted = false;
    void settleListener() {
      if (gapStarted) return;
      if (_reorderController.value.abs() > 2.0) return;
      gapStarted = true;
      _reorderController.removeListener(settleListener);
      _startGapClose(ids, notify: false, generation: generation);
    }

    _reorderController.addListener(settleListener);
    settleListener();
    _reorderController.springTo(
      0,
      dampingRatio: 0.8,
      response: 0.3,
      instant: reduceMotion(context),
    );
  }

  // 展开信息面板（第 1 条 v1.0.20 注释见原处，已随方法移过来）。
  // v1.0.24：这里只负责面板的位置与揭示；它在 Stack 孩子中的
  // 绘制顺序（收起时在卡片之下、打开时在最上）由 build 里放它的
  // 位置决定，见 [_panelUnderCards]。key 供测试按 Stack 孩子顺序断言。
  Widget? _panelWidget({
    required _WalletStackStatic static,
    required DocumentRecord? expandedDoc,
    required double e,
  }) {
    // 展开信息面板（第 1 条 v1.0.20）：绝不用 Opacity 淡入淡出——
    // Opacity 每帧强制 saveLayer 离屏合成（见 skill
    // performance-expensive-operations 第 3 节，反模式），
    // 半透明面板盖在移动的卡堆上还会重影、看着就是“卡”。
    // 面板从第一帧起不透光（底色见 _ExpandedInfo 的 baseColor），
    // 只用裁剪高度揭示：展开时从展开卡片下方滑出，收起时
    // 滑回卡片下方再消失；Clip.hardEdge 直切、无 saveLayer。
    // 揭示系数 = e、与卡片同一根弹簧（v1.0.22）：面板回收的
    // 同时卡片就开始滑进槽位，插入全程看得见；v1.0.21 的
    // 两段式（面板先退场、卡片后动）已删，见 _panelRevealFactor。
    // 注意：高度约束（SizedBox）必须放在 Align 里面——
    // 放在 ClipRect 外面会给整条链紧约束，ClipRect 永远满高、
    // 根本裁不到内容。
    final layoutExpandedId = _layoutExpandedDocId;
    if (expandedDoc == null ||
        static.panel == null ||
        layoutExpandedId == null) {
      return null;
    }
    return Transform.translate(
      key: const ValueKey('expanded-panel'),
      offset: Offset(
        0,
        // v1.0.23：面板顶边锚到展开卡当前动画位置的下沿——
        // 卡片的屏上 top 就是 _visualTop(展开卡) +
        // _downController.value（见 _positionedCard），
        // 面板用同一份量：收起时面板全程贴着卡片走、
        // 一起插进槽位。v1.0.22 之前面板顶边写死在
        // topOffset + 卡高 + 间距、只靠 heightFactor
        // 原地缩：收起时卡片滑回槽位、面板却独自留在
        // 卡堆中间、像一张单独的纸片（用户录屏反馈）。
        // 下滑位移只加一次：_visualTop 不含
        // _downController，卡片那边也是 _visualTop +
        // _downController，不重复计；下滑拖动时 e 仍是 1、
        // 卡片与面板本来就贴着，改后数值与原来一致。
        _visualTop(layoutExpandedId) +
            _downController.value +
            widget.cardHeight +
            widget.gap,
      ),
      child: RepaintBoundary(
        child: IgnorePointer(
          ignoring: e < 0.5,
          child: ClipRect(
            clipBehavior: Clip.hardEdge,
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: _panelRevealFactor,
              child: SizedBox(
                width: double.infinity,
                height: _currentInfoHeight,
                child: static.panel!,
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        // 展开面板按可用空间压矮（内容多时内部滚动），不把底部的卡顶出屏幕。
        // 面板顶在 topOffset + 卡高 + 间距处，可用高度要把顶部偏移也扣掉。
        // 第 3 条：只给露边的约两张卡预留边高，收到屏幕下方的卡不占空间，
        // 面板因此能更高、信息展示空间更大。
        final others = (_displayDocs.length - 1).clamp(0, 1 << 30);
        final visibleOthers = others.clamp(0, widget.maxVisibleOthers);
        _stackHeight = constraints.maxHeight;
        final maxInfo =
            constraints.maxHeight -
            widget.topOffset -
            widget.cardHeight -
            widget.gap * 2 -
            visibleOthers * widget.edgeHeight -
            16;
        final upper = maxInfo < 180.0 ? 180.0 : maxInfo;
        _currentInfoHeight = widget.infoHeight.clamp(180.0, upper).toDouble();

        return AnimatedBuilder(
          animation: Listenable.merge([
            _offsetController,
            _expandController,
            _swipeController,
            _downController,
            _reorderController,
            _gapController,
            _rebuildSignal,
          ]),
          // 第 3 条：静态子树——卡片内容与信息面板只在外层 build 时建一次；
          // 拖动帧里 AnimatedBuilder 只重跑 builder（位置/透明度），
          // 不重建照片与模糊层。
          child: _buildStaticChildren(),
          builder: (context, staticChild) {
            // 离散布局变化：做位移补偿（卡片从当前屏上位置弹簧过渡）。
            if (_layoutGeneration != _lastCompensatedGeneration) {
              _lastCompensatedGeneration = _layoutGeneration;
              _compensateTops();
            }
            // 第 3 条：收起动画期间面板也保留、随 e 淡出（不用父组件 flag，
            // 否则收起瞬间面板立刻消失、卡片跳回轮播位）。
            final layoutExpandedId = _layoutExpandedDocId;
            final expandedDoc =
                layoutExpandedId != null &&
                    _expandController.value > kExpandSettledEpsilon
                ? _displayDocs
                      .where((d) => d.id == layoutExpandedId)
                      .firstOrNull
                : null;
            // 绘制顺序（对照用户给的卡夹参考图）：静止层叠时后一张卡盖
            // 在前一张之上——top 大的（靠下/靠后）后画，在上面；top 小
            // 的（靠前）先画，在下面；最底下那张完整露出来。展开的那张
            // 与长按拖动的卡永远在最上层。
            // v1.0.25：收起弹簧进行中（expandedDocId 已空、e 还没回 0）
            // 时绘制顺序冻结为槽位顺序（_displayDocs 的顺序），
            // 不按实时 top 重排——收起卡从展开位滑回槽位途中会
            // 越过上升卡片的顶边，按实时 top 排序会在越过瞬间
            // 互换两者上下关系：探针实测点按收起时 a-c 在 f11、
            // b-c 在 f14 各翻转一次，两次翻转之间一段卡面在约
            // 两帧内换了两次颜色——就是用户录屏里收起末尾那一下
            // 亮闪（行 370~400 亮度 89~99 → 152 → 106）。
            // 槽位顺序在收起起点与终点都与可见图像一致：
            // 起点收起卡不与其他卡重叠（展开位上下只有面板与折叠卡，
            // 互不重叠）；终点 top 按槽位单调、槽位顺序即 top 升序——
            // 中间连续、无翻转。
            // 展开/拖动收起手势进行中（expandedDocId 非空）仍走旧路：
            // 展开卡置顶、其余按 top 排。
            // 2026-12-07：上滑收起手势进行中也冻结为槽位顺序——
            // 拖动时 expandedDocId 非空、上面这条 collapsing 是 false，
            // 旧路把展开卡强制置顶：收起全程它全高盖在卡堆上面，
            // 把槽位下方两张卡整个盖住、再往下那张标题拦腰切
            // （录屏 7d8d0155：f020 返回卡已到槽位仍全高 200、
            // 下面两张卡不见、民生卡标题被切一半），松手一刻
            // 才突然被盖住、可见高度一帧从 200 跳到 56。
            // 槽位顺序下，下方卡一边上升一边盖住返回卡的下半，
            // 可见高度从 200 连续收到 56，上方卡标题从返回卡
            // 顶边后连续露出——就是“插进去”。与弹簧收起同一条
            // 规则（v1.0.25 的冻结理由同样适用：槽位顺序固定、
            // 无翻转）；下滑收起与展开时（_advanceTarget /
            // _advanceCollapseOnly 为空）不受影响。
            final drawOrder = List<DocumentRecord>.of(_displayDocs);
            final collapsing =
                widget.expandedDocId == null && _visuallyExpanded;
            final advanceCollapsing =
                _advanceTarget != null || _advanceCollapseOnly;
            if (!collapsing && !advanceCollapsing) {
              drawOrder.sort(
                (a, b) => _visualTop(a.id).compareTo(_visualTop(b.id)),
              );
              // 展开的卡：展开态它在最上方 top=0，升序会把它排到最底下，
              // 须显式置顶。只在真正展开时（expandedDocId 非空）置顶；
              // 收起时（第 4 条 v1.0.20）改回自然顺序：卡片从展开位连续
              // 滑回轮播槽位、插进上下两张卡之间，不再一直盖在卡堆上面、
              // 到落位瞬间才突然被盖住（跳变）。
              if (widget.expandedDocId != null) {
                final expanded = drawOrder
                    .where((d) => d.id == widget.expandedDocId)
                    .firstOrNull;
                if (expanded != null) {
                  drawOrder.remove(expanded);
                  drawOrder.add(expanded);
                }
              }
            }
            // 长按拖动的卡在拖动/落位时画在最上层（浮在卡堆之上）；
            // 缺口合拢阶段（_reorderClosing）改回自然顺序：下面的卡
            // 一边上滑合拢、一边盖住被拖卡的卡身，落位成插进卡堆的
            // 样子（见 _startGapClose）。
            if (_reorderDocId != null && !_reorderClosing) {
              final dragged = drawOrder
                  .where((d) => d.id == _reorderDocId)
                  .firstOrNull;
              if (dragged != null) {
                drawOrder.remove(dragged);
                drawOrder.add(dragged);
              }
            }
            // 第 2 条 v1.0.19：左滑的卡不再置顶——被滑卡留在原位、
            // 下方卡片往下让位（见 _swipeRevealOffset），操作区随
            // 着让位自然露出来；v1.0.18 把被滑卡提到最前面的做法
            // 用户说突兀，已删掉。绘制顺序只按 top 升序，
            // 被滑卡仍被下一张卡按重叠关系正常遮挡。
            final e = _expandController.value;
            final static = staticChild as _WalletStackStatic;
            final panelWidget = _panelWidget(
              static: static,
              expandedDoc: expandedDoc,
              e: e,
            );
            // 内层 Stack 不裁剪（Clip.none）：卡片上滑时可以越过堆叠顶边、
            // 进入顶部悬浮按钮的区域、从按钮后面经过；裁掉它就永远到不了
            // 按钮区，顶部的“悬浮”就是假的。超出顶边的部分由外层
            // SafeArea/Stack 拦住，不会画到状态栏里。
            return GestureDetector(
              behavior: HitTestBehavior.translucent,
              onVerticalDragStart: _onVerticalDragStart,
              onVerticalDragUpdate: _onVerticalDragUpdate,
              onVerticalDragEnd: _onVerticalDragEnd,
              onVerticalDragCancel: _onVerticalDragCancel,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  // v1.0.24：面板的绘制顺序见 [_panelUnderCards]——收起时
                  // 面板在所有卡片之下（沉进卡堆），打开时在最上。
                  if (_panelUnderCards && panelWidget != null) panelWidget,
                  for (final doc in drawOrder)
                    _positionedCard(doc, child: static.cardFor(doc.id)),
                  if (!_panelUnderCards && panelWidget != null) panelWidget,
                ],
              ),
            );
          },
        );
      },
    );
  }

  /// 拖动帧里不重建的静态子树（第 3 条）：卡片内容（手势 + 压感 + 卡面）
  /// 与信息面板只在外层 build 时建一次；位移、透明度等动画量都在
  /// builder 的壳里，帧里只复用、不重建。
  /// 面板按布局用的展开卡 id 建（不用 e 判断）：展开动画刚开始时
  /// e 还是 0，面板内容必须已经建好、等 e 起来才淡入。
  _WalletStackStatic _buildStaticChildren() {
    final layoutExpandedId = _layoutExpandedDocId;
    final expandedDoc = layoutExpandedId == null
        ? null
        : _displayDocs.where((d) => d.id == layoutExpandedId).firstOrNull;
    return _WalletStackStatic(
      cards: {for (final doc in _displayDocs) doc.id: _cardContent(doc)},
      panel: expandedDoc == null
          ? null
          : _ExpandedInfo(
              key: ValueKey(expandedDoc.id),
              doc: expandedDoc,
              typeName: widget.typeName(expandedDoc.typeId),
              photosLoader: widget.photosLoader,
              onPhotosChanged: widget.onPhotosChanged,
              onOpenDetail: () {
                // 横滑残留清零（2026-12-02 返回晃动）：展开卡上右滑
                // 残留若还没归零，详情页推入瞬间归零（见
                // _resetSwipeInstant：此时正被盖住、看不见；弹簧
                // 回 0 太慢，返回时仍晃）。与 _onCardTap 的弹簧
                // 清零互补：拖动发生在展开之后时，这里才拦得住。
                _resetSwipeInstant();
                widget.onOpenDetail(expandedDoc);
              },
              onCollapse: widget.onCollapse,
            ),
    );
  }

  /// 某张卡的内容（手势 + 压感 + 卡面）：不依赖任何动画值，
  /// 由 [_buildStaticChildren] 建一次、拖动帧里复用（第 3 条）。
  Widget _cardContent(DocumentRecord doc) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (d) => _onHorizontalDragStart(d, doc),
      onHorizontalDragUpdate: (d) => _onHorizontalDragUpdate(d, doc),
      onHorizontalDragEnd: (d) => _onHorizontalDragEnd(d, doc),
      onHorizontalDragCancel: () => _onHorizontalDragCancel(doc),
      onLongPressStart: (d) => _onLongPressStart(d, doc),
      onLongPressMoveUpdate: (d) => _onLongPressMoveUpdate(d, doc),
      onLongPressEnd: (d) => _onLongPressEnd(d, doc),
      onLongPressCancel: () => _onLongPressCancel(doc),
      child: PressScale(
        // 第 1 条 v1.0.19（根因）：按压缩放的 Transform 必须在
        // RepaintBoundary 之外。PressScale 的 scale 动画在手指按下
        // 后跑约 600ms（按下 0.18s + 松手回弹 0.35s），正好盖住整个
        // 展开/收起弹簧；原来 scale 藏在卡片 RepaintBoundary 内部，
        // 每帧 scale 一变就把整张卡（含两层渐变）的缓存光栅作废、重录
        // 重光栅——探针逐帧比对 PictureLayer id 证实：被点的那张卡
        // 每帧都在换新 picture，别的卡全程缓存。把它包进 PressScale
        // 内部的 RepaintBoundary 后，scale 只变换已缓存的光栅、
        // 不再重录；按压手感（0.97 缩放）完全保留。
        child: RepaintBoundary(
          child: WalletCard(
            doc: doc,
            typeName: widget.typeName(doc.typeId),
            typeIcon: widget.typeIcon(doc.typeId),
            // 第 4 条 v1.0.19：折叠露出态也显示副标题（用来分辨不同的卡），
            // 不再按展开态开关。
            showSubtitle: true,
            heroTag: 'card-${doc.id}',
            onTap: () => _onCardTap(doc),
          ),
        ),
      ),
    );
  }

  /// 某张卡的定位壳（第 3、7 条）：只负责位置与左滑操作区，
  /// 卡面内容是静态子树（[_cardContent]）传进来。
  ///
  /// - 位置：位移走 Transform 而不是 Positioned top——拖动时不再触发
  ///   全栈重新布局；Transform 是 Stack 的直接子节点（不用 Positioned
  ///   定盒子），RenderTransform 的命中测试只按变换后的位置测子节点，
  ///   手指点到的就是视觉上的卡片；RepaintBoundary 让每张卡自成一层，
  ///   移动时只合成、不重绘。
  /// - 操作区：整片铺不透光底色（与隐藏按钮同色），卡片滑过
  ///   操作区宽度后左侧也不留透明空洞；圆角由 ClipRRect 兜底，
  ///   与卡面圆角（20）一致。
  Widget _positionedCard(DocumentRecord doc, {required Widget child}) {
    final top =
        _visualTop(doc.id) +
        (doc.id == _layoutExpandedDocId ? _downController.value : 0);
    // 记录不含下滑位移的 top：位移补偿只比较“布局目标位置”，
    // 下滑位移是临时手势量，不参与补偿计算。
    _lastVisualTop[doc.id] = _visualTop(doc.id);
    final swipeDx = doc.id == _swipeDocId ? _swipeController.value : 0.0;
    // 排序拖动不裁剪（录屏 727d7746，v1.0.29）：v1.0.28 把被拖卡裁成
    // 56px 的带子、只有条子在滑、卡身留在原地，看着像卡被撕成两截
    // ——用户要求拖动时整张卡跟着手指走。所以被拖卡全程 200 高、
    // 不裁剪；缺口（_gapTopFor）正好在它正下方，邻卡标题永远不落
    // 在它的高度范围里（见 _gapTopFor 的算法注释）。
    // 注意：ClipRect + OverflowBox 结构必须常驻、不能只在拖动时
    // 才包上——拖动开始（长按触发、手指还按着）时插入/移走它会
    // 改变子树结构，卡片里的 PressScale 被卸载重建，松手时指针
    // 事件派发到已卸载的监听器上抛错（v1.0.28 回归测试实测）。
    // 常驻时裁剪高度恒为全高、等效于无裁剪；树结构全程不动。
    final isReorderDragged = doc.id == _reorderDocId;
    final body = Stack(
      children: [
        // 左滑操作区（第 13 条）：卡片向左滑开后在右侧露出
        // “隐藏 + 删除”两个按钮（各 80px，共 160px）；
        // 卡片盖住的部分看不见，圆角由 ClipRRect 兜底——
        // 与卡片同圆角（第 9 条 v1.0.21），滑开时底色边缘
        // 与卡片边缘对齐。
        if (swipeDx < 0)
          Positioned.fill(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(kWalletCardRadius),
              child: Container(
                color: Theme.of(context).colorScheme.surfaceContainerHigh,
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _swipeActionButton(
                      context,
                      icon: Icons.visibility_off_outlined,
                      label: '隐藏',
                      onTap: () => _onHideTap(doc),
                      borderRadius: BorderRadius.only(
                        topRight: Radius.circular(kWalletCardRadius),
                        bottomRight: Radius.circular(kWalletCardRadius),
                      ),
                    ),
                    _swipeActionButton(
                      context,
                      icon: Icons.delete_outline,
                      label: '删除',
                      background: Theme.of(context).colorScheme.error,
                      foreground: Colors.white,
                      onTap: () => _onDeleteTap(doc),
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(kWalletCardRadius),
                        bottomLeft: Radius.circular(kWalletCardRadius),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Transform.translate(offset: Offset(swipeDx, 0), child: child),
      ],
    );
    final cardBox = SizedBox(
      width: double.infinity,
      height: widget.cardHeight,
      child: RepaintBoundary(
        // ClipRect 常驻（见上文“注意”）：裁剪高度恒为全高、等效于
        // 无裁剪；拖动/落位/合拢都不动它，树结构全程不动。
        child: ClipRect(
          // OverflowBox：卡身按全高布局（内部 Column 拿满 200
          // 高约束、不溢出），只把绘制裁到盒子高度——直接把外层
          // 盒子压矮会让内容按裁剪高度重排、标题 Column 溢出
          // 8.2px 报错（v1.0.27 探针实测）。
          child: OverflowBox(
            maxHeight: widget.cardHeight,
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: widget.cardHeight,
              child: body,
            ),
          ),
        ),
      ),
    );
    // 被拖卡“拿起来”的抬起效果：阴影跟缺口张开进度走——缺口张满
    // 时阴影最重，合拢时阴影跟着淡掉、卡沉回卡堆。阴影画在卡盒
    // 外面（ClipRect 之外、Transform 之内），不受裁剪；内层 Stack
    // 是 Clip.none，阴影不会被堆叠盒子裁掉。
    // 注意：阴影 Container 必须常驻、不能只在拖动时才包上——
    // 拖动开始（长按触发、手指还按着）时插入/移走它会改变子树
    // 结构，卡片里的 PressScale 被卸载重建，松手时指针事件派发
    // 到已卸载的监听器上抛错（v1.0.29 回归测试实测：State 已
    // unmounted、RenderPointerListener DISPOSED；与 ClipRect 常驻
    // 是同一个坑）。常驻时不拖动透明度就是 0、等效于无阴影；
    // key 按卡片区分（供测试读阴影透明度）。
    final lift = isReorderDragged
        ? (_gapController.value /
                (widget.cardHeight - widget.peekHeight))
            .clamp(0.0, 1.0)
        : 0.0;
    final boxChild = Container(
      key: ValueKey('reorder-lift-shadow-${doc.id}'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(kWalletCardRadius),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.30 * lift),
            blurRadius: 18,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: cardBox,
    );
    return Transform.translate(
      key: ValueKey(doc.id),
      // Transform 是 Stack 的直接子节点（不用 Positioned 定盒子）：
      // RenderTransform 的命中测试不看自身盒子、只按变换后的位置
      // 测子节点，手指点到的就是视觉上的卡片；同时拖动时不再触发
      // 全栈重新布局，只合成、不重绘。
      offset: Offset(0, top),
      child: boxChild,
    );
  }
}

/// 拖动帧里不重建的静态子树（第 3 条）：卡片内容与信息面板只在外层
/// build 时建一次，AnimatedBuilder 的 builder 每帧只复用它们。
/// 本身不渲染（builder 只取它的字段），build 永远不会被调用。
class _WalletStackStatic extends StatelessWidget {
  const _WalletStackStatic({required this.cards, required this.panel});

  /// 每张卡的内容（手势 + 压感 + 卡面），按证件 id 索引。
  final Map<String, Widget> cards;

  /// 展开信息面板（展开态才有；收起动画期间也保留，淡出用）。
  final Widget? panel;

  Widget cardFor(String id) => cards[id] ?? const SizedBox.shrink();

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 展开后显示在卡片下方的信息面板：字段列表（可单项复制）+ 操作按钮。
class _ExpandedInfo extends StatefulWidget {
  const _ExpandedInfo({
    super.key,
    required this.doc,
    required this.typeName,
    required this.onOpenDetail,
    required this.onCollapse,
    this.onPhotosChanged,
    this.photosLoader,
  });

  final DocumentRecord doc;
  final String typeName;
  final VoidCallback onOpenDetail;
  final VoidCallback onCollapse;
  final VoidCallback? onPhotosChanged;
  final Future<List<DocumentPhoto>> Function(String docId)? photosLoader;

  @override
  State<_ExpandedInfo> createState() => _ExpandedInfoState();
}

class _ExpandedInfoState extends State<_ExpandedInfo> {
  bool _showNumber = false;

  /// 安全码默认打码（第 2 条）：与证件号码同款眼睛切换。
  bool _showSecurityCode = false;

  /// 本证件的照片（卡片封面下方横滑区用）。
  List<DocumentPhoto> _photos = [];

  /// 当前在第几页照片（第 2 条：一页放两张照片；只有一张照片时
  /// 那一页只有一张、居中显示）。
  int _photoPage = 0;

  /// 照片条带按卡片比例两张并排（第 5 条 + 第 2 条）：每页宽 = 整个条带
  /// 宽（viewportFraction 1.0，不再按 MediaQuery 估算分母——PageView
  /// 的 viewportFraction 会把页居中，首张贴不到左缘，实测两张时首张
  /// 居中、第二张被切掉一半；每页内用 Row 放两张，左对齐）。
  late PageController _photoController;

  /// 每页放两张照片，总页数。
  int get _photoPageCount => (_photos.length + 1) ~/ 2;

  @override
  void initState() {
    super.initState();
    _photoController = PageController();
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
    // 展开的证件换了：重新加载照片并回到第一页。
    if (oldWidget.doc.id != widget.doc.id) {
      _photoPage = 0;
      _photos = [];
      _photoController.jumpToPage(0);
      _loadPhotos();
    }
  }

  Future<void> _loadPhotos() async {
    final load = widget.photosLoader ?? DocumentRepository.instance.getPhotos;
    final photos = await load(widget.doc.id);
    if (!mounted) return;
    setState(() => _photos = photos);
    // 照片删少后页数变少：当前页超出时回到最后一页。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_photoController.hasClients) return;
      final pages = _photoPageCount;
      if (pages > 0 && _photoPage >= pages) {
        _photoPage = pages - 1;
        _photoController.jumpToPage(_photoPage);
      }
    });
  }

  /// 条带里的一张照片（第 2 条：每页两张的其中一张；点进全屏放大预览）。
  /// 按显示宽度解码（第 1 条 v1.0.19）：条带宽 × 屏幕像素比取整。
  Widget _photoItem(DocumentPhoto photo, int index, double width) {
    final cacheWidth = (width * MediaQuery.of(context).devicePixelRatio).ceil();
    return SizedBox(
      width: width,
      child: GestureDetector(
        onTap: () => _openPhotoViewer(index),
        child: PressScale(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                PhotoImage(
                  path: photo.path,
                  fit: BoxFit.cover,
                  cacheWidth: cacheWidth,
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    color: Colors.black54,
                    child: Text(
                      photo.label,
                      style: const TextStyle(color: Colors.white, fontSize: 12),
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
  }

  /// 当前页可见照片的编号（如“1–2 / 4”；一页只有一张时“3 / 4”）。
  String _photoRangeLabel() {
    final first = _photoPage * 2 + 1;
    final last = (_photoPage * 2 + 2).clamp(1, _photos.length);
    if (first >= last) return '$first / ${_photos.length}';
    return '$first–$last / ${_photos.length}';
  }

  /// 点照片进全屏放大预览（第 4、8 条）：查看器里可横滑、双指缩放，
  /// 改标注/删除后重载本面板照片并通知首页重算照片数量。
  Future<void> _openPhotoViewer(int index) async {
    await Navigator.of(context).push(
      ApplePageRoute<void>(
        builder: (context) => PhotoViewer(
          photos: _photos,
          initialIndex: index,
          onPhotosChanged: () {
            _loadPhotos();
            widget.onPhotosChanged?.call();
          },
        ),
      ),
    );
  }

  Future<void> _copy(String value) async {
    if (value.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: value));
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('已复制')));
  }

  /// 期限区段标题与期限字段文本（第 7 条）：有期限字段的类型用该字段
  /// 的标签（保险“保险期”，其余“有效期限”）；没有期限字段的类型
  /// 仍显示“有效期限”、取数为空（只按 issueDate/expiryDate 展示）。
  String _periodLabel(DocumentRecord doc) {
    final key = periodFieldKey(doc.typeId);
    if (key == null) return '有效期限';
    return defOf(doc.typeId, key).label;
  }

  String? _periodText(DocumentRecord doc) {
    final key = periodFieldKey(doc.typeId);
    if (key == null) return null;
    return doc.fields[key];
  }

  /// 去重后的 OCR 字段行：类型号码字段与核心号码重复时去掉，
  /// 号码类字段值相同时只留标签更具体的；核心行已展示的字段
  /// （号码、签发日期、有效期限）不再重复出现。
  List<DisplayFieldRow> _dedupedRows() {
    final doc = widget.doc;
    final schema = documentFieldSchemas[doc.typeId] ?? genericFieldSchema;
    final covered = coreCoveredFieldKeys(doc.typeId);
    final rows = <DisplayFieldRow>[];
    for (final def in schema) {
      if (covered.contains(def.key)) continue;
      final value = doc.fields[def.key];
      if (value == null || value.isEmpty) continue;
      rows.add((
        key: def.key,
        label: def.label,
        value: displayFieldValue(def.kind, value),
      ));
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

  /// “复制信息”（第 11 条）：只复制各类型最重要的 2–3 个字段
  /// （keyCopyFieldKeysByType），每行“字段名：值”，为空跳过该行；
  /// 不含证件类型（卡片上已有）、不含备注。详情页的“复制全部”不动，
  /// 仍复制全部字段。
  Future<void> _copyKeyInfo() async {
    final doc = widget.doc;
    final keys = keyCopyFieldKeysByType[doc.typeId] ?? keyCopyFieldKeysGeneric;
    final rows = _dedupedRows();
    final byKey = {for (final r in rows) r.key: r};
    final lines = <String>[];
    for (final key in keys) {
      String? label;
      String? value;
      if (key == numberFieldByType[doc.typeId]) {
        // 号码类字段：取核心记录号码（面板上“证件号码”行的值）。
        label = '证件号码';
        value = doc.number;
      } else if (key == periodFieldKey(doc.typeId)) {
        // 期限类字段：取格式化后的期限范围。
        label = _periodLabel(doc);
        value = formatPeriodRange(
          validityStartOf(
            issueDate: doc.issueDate,
            periodText: _periodText(doc),
          ),
          doc.expiryDate,
        );
      } else {
        final row = byKey[key];
        if (row != null) {
          label = row.label;
          value = row.value;
        } else if (numberFieldKeys.contains(key) && doc.number.isNotEmpty) {
          // 通用类型的号码字段：结构化行被核心号码去重掉时退到核心号码。
          label = defOf(doc.typeId, key).label;
          value = doc.number;
        }
      }
      if (label == null || value == null || value.trim().isEmpty) continue;
      lines.add('$label：$value');
    }
    if (lines.isEmpty) return;
    await _copy(lines.join('\n'));
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.doc;
    final theme = Theme.of(context);
    // 合并后的字段顺序（第 7 条 + 10:13/10:16 补充）：姓名最前，其次
    // 证件号码、有效期限，其余识别字段按 schema 顺序，备注最后。
    final ocrRows = _dedupedRows();
    final nameKey = primaryNameFieldByType[doc.typeId];
    final nameRow = nameKey == null
        ? null
        : ocrRows.where((r) => r.key == nameKey).firstOrNull;
    final restRows = ocrRows.where((r) => r.key != nameKey).toList();
    // 面板内容（静态子树）：字段列表 + 照片条带 + 操作按钮，
    // 只在外层 build / 照片加载时建一次；动画帧里由 AnimatedBuilder
    // 复用（第 3 条 v1.0.18 的 child 复用规则）。
    return GlassContainer(
      // 第 9 条 v1.0.21：面板圆角与卡片同圆角（24），上下两块视觉上
      // 是一套；面板是实色底（baseColor），圆角直接由容器裁剪。
      borderRadius: kWalletCardRadius,
      blurSigma: 16,
      // 第 1 条 v1.0.20：面板从第一帧起不透光——baseColor 让
      // GlassContainer 跳过模糊渐变、只画实色底（见 glass.dart），
      // 不再半透明盖在移动的卡堆上重影。滑动揭示走 ClipRect
      // （wallet_stack.dart），不在这里做透明。
      baseColor: theme.colorScheme.surface,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  widget.typeName,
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
          // 照片横滑区（第 5、8 条）：等比缩小、两张并排——
          // 每张宽 (条带宽 − 10) / 2、高按卡片比例 1.586 算，正反面
          // 同时看得到；上一轮的 76px 是把照片压扁，不再用。
          // 点照片进全屏放大预览，横滑仍可切换。条带放在字段列表里
          // 一起滚动：小屏下面板矮时条带可滚上去，不会把底部按钮顶溢出。
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                if (_photos.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final itemWidth = (constraints.maxWidth - 10) / 2;
                      final stripHeight = itemWidth / kId1CardAspectRatio;
                      return SizedBox(
                        height: stripHeight,
                        child: PageView.builder(
                          controller: _photoController,
                          itemCount: _photoPageCount,
                          onPageChanged: (i) => setState(() => _photoPage = i),
                          itemBuilder: (context, page) {
                            final first = page * 2;
                            final second = first + 1;
                            final items = [
                              _photoItem(_photos[first], first, itemWidth),
                              if (second < _photos.length) ...[
                                const SizedBox(width: 10),
                                _photoItem(_photos[second], second, itemWidth),
                              ],
                            ];
                            // 只有一张照片时居中；两张及以上时首张靠左、
                            // 前两张完整显示（第 2 条）。
                            return Row(
                              mainAxisAlignment: _photos.length == 1
                                  ? MainAxisAlignment.center
                                  : MainAxisAlignment.start,
                              children: items,
                            );
                          },
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      for (var i = 0; i < _photoPageCount; i++)
                        Container(
                          width: 6,
                          height: 6,
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(
                            color: i == _photoPage
                                ? theme.colorScheme.primary
                                : theme.colorScheme.outline.withValues(
                                    alpha: 0.4,
                                  ),
                            shape: BoxShape.circle,
                          ),
                        ),
                      const Spacer(),
                      Text(
                        _photoRangeLabel(),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                ],
                // 姓名最前（没有姓名字段的证件类型直接从号码开始）。
                if (nameRow != null)
                  FieldRow(
                    label: nameRow.label,
                    value: nameRow.value,
                    onCopy: () => _copy(nameRow.value),
                  ),
                FieldRow(
                  label: '证件号码',
                  value: doc.number.isEmpty
                      ? '未填写'
                      : (_showNumber ? doc.number : maskNumber(doc.number)),
                  onCopy: doc.number.isEmpty ? null : () => _copy(doc.number),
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
                // 期限是一个字段：[开始日期] — [结束日期]。
                // 标题与取数按类型走 periodFieldKey：保险叫“保险期”
                // （insurance_period），其余叫“有效期限”。
                FieldRow(
                  label: _periodLabel(doc),
                  value: formatPeriodRange(
                    validityStartOf(
                      issueDate: doc.issueDate,
                      periodText: _periodText(doc),
                    ),
                    doc.expiryDate,
                  ),
                  onCopy: (doc.issueDate == null && doc.expiryDate == null)
                      ? null
                      : () => _copy(
                          formatPeriodRange(
                            validityStartOf(
                              issueDate: doc.issueDate,
                              periodText: _periodText(doc),
                            ),
                            doc.expiryDate,
                          ),
                        ),
                ),
                for (final row in restRows)
                  if (row.key == 'security_code')
                    // 安全码（第 2 条）默认打码，点眼睛才显示明文。
                    FieldRow(
                      label: row.label,
                      value: _showSecurityCode
                          ? row.value
                          : '•' * row.value.length,
                      onCopy: () => _copy(row.value),
                      trailing: FieldRow.compactIconButton(
                        tooltip: _showSecurityCode ? '隐藏安全码' : '显示安全码',
                        icon: _showSecurityCode
                            ? Icons.visibility_off_outlined
                            : Icons.visibility_outlined,
                        onPressed: () => setState(
                          () => _showSecurityCode = !_showSecurityCode,
                        ),
                      ),
                    )
                  else
                    FieldRow(
                      label: row.label,
                      value: row.value,
                      onCopy: () => _copy(row.value),
                    ),
                // 备注最后。
                if (doc.notes.isNotEmpty)
                  FieldRow(
                    label: '备注',
                    value: doc.notes,
                    onCopy: () => _copy(doc.notes),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: GlassButton(
                  label: '复制信息',
                  icon: Icons.copy_outlined,
                  onPressed: _copyKeyInfo,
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

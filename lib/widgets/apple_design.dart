import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// apple-design Skill（Emil Kowalski，开源 MIT，源自 WWDC《Designing Fluid
/// Interfaces》等演讲）在 Flutter 里的落地。
///
/// 核心原则（Skill 第 1–6、9、12、14、15 节）：
/// - 动画用弹簧，不用固定时长曲线：弹簧天然可中断、感知速度，新的输入只改
///   目标值，动效从当前值起跳、带上当前速度；
/// - 默认阻尼比 1.0（临界阻尼，无回弹），响应 0.3–0.4s；只有动量手势
///   （甩动、拖拽释放）才用阻尼比约 0.8 带一点回弹；
/// - 按压即时反馈：按下那一刻就缩放约 0.97，不要等到松手；
/// - 减弱动效（系统“减弱动态效果”）时直接跳到目标值，不做位移/弹簧。

/// Apple 弹簧参数 → Flutter 的 [SpringDescription]。
///
/// SwiftUI 的 spring(response:dampingFraction:) 与 Flutter 的
/// SpringDescription(mass/stiffness/damping) 换算（mass 取 1）：
/// 角频率 ω = 2π / response；stiffness = ω²；damping = 2 · ζ · ω。
SpringDescription appleSpringDescription({
  double dampingRatio = 1.0,
  double response = 0.35,
}) {
  final omega = 2 * math.pi / response;
  return SpringDescription(
    mass: 1.0,
    stiffness: omega * omega,
    damping: 2 * dampingRatio * omega,
  );
}

/// 从 [from] 到 [to] 的 Apple 弹簧模拟；[velocity] 为起跳速度（值/秒）。
SpringSimulation appleSpring({
  required double from,
  required double to,
  double dampingRatio = 1.0,
  double response = 0.35,
  double velocity = 0.0,
}) {
  return SpringSimulation(
    appleSpringDescription(
      dampingRatio: dampingRatio,
      response: response,
    ),
    from,
    to,
    velocity,
  );
}

/// 控制器用弹簧跳到目标值：从当前值起跳、带上当前速度，中途改目标也不会跳变。
/// [instant] 为 true（系统减弱动效）时直接跳到目标值。
/// 返回 [TickerFuture]，调用方可在动画跑完后接后续动作（如排序落点后写库）。
extension SpringAnimation on AnimationController {
  TickerFuture springTo(
    double target, {
    double dampingRatio = 1.0,
    double response = 0.35,
    double velocity = 0.0,
    bool instant = false,
  }) {
    if (instant) {
      value = target;
      return TickerFuture.complete();
    }
    return animateWith(
      appleSpring(
        from: value,
        to: target,
        dampingRatio: dampingRatio,
        response: response,
        velocity: velocity,
      ),
    );
  }
}

/// 动量投射（Skill 第 6 节）：按释放速度推算手势的落点，再就近吸附。
/// Apple 的指数衰减公式，decelerationRate 0.998 为常规滚动手感。
double projectMomentum(
  double velocity, {
  double decelerationRate = 0.998,
}) {
  return (velocity / 1000) *
      decelerationRate /
      (1 - decelerationRate);
}

/// 橡皮筋回弹（Skill 第 9 节）：越过边界后阻力渐增，而不是硬停。
double rubberband(
  double overshoot,
  double dimension, {
  double constant = 0.55,
}) {
  return (overshoot * dimension * constant) /
      (dimension + constant * overshoot.abs());
}

/// 是否应减弱动效：跟随系统的“减弱动态效果”开关。
bool reduceMotion(BuildContext context) =>
    MediaQuery.of(context).disableAnimations;

/// 字距按字号定（Skill 第 15 节）：大字负字距，小字略正字距，body 近 0。
/// 返回逻辑像素（Flutter 的 letterSpacing 单位）。
double trackingForSize(double fontSize) {
  if (fontSize >= 28) return -0.5;
  if (fontSize >= 22) return -0.3;
  if (fontSize >= 17) return -0.1;
  if (fontSize >= 15) return 0.0;
  if (fontSize >= 13) return 0.2;
  return 0.3;
}

/// 行高按字号定：大标题收紧，正文放宽。
double leadingForSize(double fontSize) {
  if (fontSize >= 28) return 1.2;
  if (fontSize >= 22) return 1.25;
  if (fontSize >= 17) return 1.35;
  if (fontSize >= 15) return 1.4;
  return 1.45;
}

/// 按 Skill 第 15 节做的排版层级：字重 + 字号 + 行高 + 字距成套表达，
/// 以主题字号为底（跟随系统字体大小设置），只调整字重/字距/行高。
/// 证件上传区标题与右侧“添加”按钮的字号：两者对齐到同一大小
/// （labelLarge 尺寸 14），标题不再比按钮大。编辑页与详情页的
/// 证件上传区共用。
const double kPhotoSectionFontSize = 14;

class AppText {
  AppText._();

  static TextStyle _style(
    BuildContext context,
    TextStyle? base, [
    FontWeight? weight,
    double? trackingOverride,
  ]) {
    final size = base?.fontSize ?? 17;
    return (base ?? const TextStyle()).copyWith(
      fontWeight: weight,
      letterSpacing: trackingOverride ?? trackingForSize(size),
      height: leadingForSize(size),
    );
  }

  /// 大标题，如锁屏标题。
  static TextStyle display(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.headlineMedium,
        FontWeight.w700,
      );

  /// 22 号标题，如证件卡片上的证件名称。
  static TextStyle title(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.titleLarge,
        FontWeight.w700,
      );

  /// 段标题，如“识别信息”“证件照片”。
  static TextStyle headline(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.titleMedium,
        FontWeight.w600,
      );

  /// 小节标题，如编辑页“证件类型”“有效期限”。
  static TextStyle section(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.titleSmall,
        FontWeight.w600,
      );

  /// 正文。
  static TextStyle body(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.bodyLarge,
      );

  /// 次级正文。
  static TextStyle subhead(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.bodyMedium,
      );

  /// 脚注。
  static TextStyle footnote(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.bodySmall,
      );

  /// 说明小字。
  static TextStyle caption(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.labelSmall,
        FontWeight.w500,
      );

  /// 小字大写式眉标：卡片左上角“持有人姓名 + 证件类型”用，
  /// 字距放宽 1.0 以保证小字号下的可读性。
  static TextStyle eyebrow(BuildContext context) => _style(
        context,
        Theme.of(context).textTheme.labelMedium,
        FontWeight.w600,
        1.0,
      );
}

/// 按压即时反馈（Skill 第 1、10 节）：手指按下那一刻就缩放约 0.97，
/// 松手或取消时用弹簧弹回；中途改状态不跳变。
///
/// 只负责缩放与反馈，不处理点击语义：子组件自己的 onTap（如 InkWell）
/// 仍正常工作；需要点击时可传 [onTap]。
class PressScale extends StatefulWidget {
  const PressScale({
    super.key,
    required this.child,
    this.pressedScale = 0.97,
    this.enabled = true,
    this.onTap,
  });

  final Widget child;

  /// 按下时的缩放，默认 0.97。
  final double pressedScale;

  final bool enabled;
  final VoidCallback? onTap;

  @override
  State<PressScale> createState() => _PressScaleState();
}

class _PressScaleState extends State<PressScale>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: 1.0,
      duration: const Duration(milliseconds: 600),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _pressDown() {
    if (!widget.enabled) return;
    // 按下要快：响应 0.18s、临界阻尼，不回弹。
    _controller.springTo(
      widget.pressedScale,
      dampingRatio: 1.0,
      response: 0.18,
      instant: reduceMotion(context),
    );
  }

  void _release() {
    if (!widget.enabled) return;
    // 松手带一点动量感：阻尼比 0.8、响应 0.35s。
    _controller.springTo(
      1.0,
      dampingRatio: 0.8,
      response: 0.35,
      instant: reduceMotion(context),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 用 Listener 而不用 GestureDetector.onTapDown 做按下反馈：
    // onTapDown 要等手势竞技场裁决（最长 100ms）才触发，而 Listener
    // 的 onPointerDown 在手指触屏的同一帧就到（Skill 第 1 节：按下即反馈）。
    Widget child = AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.scale(
          scale: _controller.value,
          alignment: Alignment.center,
          child: child,
        );
      },
      child: widget.child,
    );
    // 只有调用方需要点击时才挂 GestureDetector，避免与子组件自己的
    // InkWell/GestureDetector 争抢同一手势。
    if (widget.onTap != null) {
      child = GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: widget.onTap,
        child: child,
      );
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _pressDown(),
      onPointerUp: (_) => _release(),
      onPointerCancel: (_) => _release(),
      child: child,
    );
  }
}

/// 出现动效（Skill 第 12 节“材质化，不只是淡入”）：从轻微缩小 + 透明
/// 用弹簧进场，减弱动效时直接出现。
class SpringAppear extends StatefulWidget {
  const SpringAppear({
    super.key,
    required this.child,
    this.fromScale = 0.96,
    this.delay = Duration.zero,
  });

  final Widget child;

  /// 起始缩放，默认 0.96。
  final double fromScale;

  /// 延迟进场（错峰出现时用）。
  final Duration delay;

  @override
  State<SpringAppear> createState() => _SpringAppearState();
}

class _SpringAppearState extends State<SpringAppear>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: 0.0,
      duration: const Duration(milliseconds: 600),
    );
    if (widget.delay == Duration.zero) {
      _start();
    } else {
      Future.delayed(widget.delay, () {
        if (mounted) _start();
      });
    }
  }

  void _start() {
    _controller.springTo(
      1.0,
      dampingRatio: 1.0,
      response: 0.4,
      instant: reduceMotion(context),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        return Opacity(
          opacity: t,
          child: Transform.scale(
            scale: widget.fromScale + (1 - widget.fromScale) * t,
            alignment: Alignment.center,
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// 触发式弹跳：[trigger] 由 false 变 true 时缩放弹一下再回到 1。
/// 用于 PIN 码圆点等小反馈；减弱动效时不弹。
class SpringPulse extends StatefulWidget {
  const SpringPulse({
    super.key,
    required this.trigger,
    required this.child,
    this.peakScale = 1.3,
  });

  /// false → true 时弹一次。
  final bool trigger;
  final Widget child;

  /// 弹跳峰值缩放，默认 1.3。
  final double peakScale;

  @override
  State<SpringPulse> createState() => _SpringPulseState();
}

class _SpringPulseState extends State<SpringPulse>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  int _generation = 0;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: 1.0,
      duration: const Duration(milliseconds: 600),
    );
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(SpringPulse oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.trigger && !oldWidget.trigger) _pulse();
  }

  void _pulse() {
    if (reduceMotion(context)) return;
    final generation = ++_generation;
    // 弹起：阻尼比 0.8 带一点回弹；落回：临界阻尼平稳收住。
    _controller
        .animateWith(
      appleSpring(
        from: _controller.value,
        to: widget.peakScale,
        dampingRatio: 0.8,
        response: 0.25,
        velocity: _controller.velocity,
      ),
    )
        .then((_) {
      if (!mounted || generation != _generation) return;
      _controller.animateWith(
        appleSpring(
          from: _controller.value,
          to: 1.0,
          dampingRatio: 1.0,
          response: 0.3,
          velocity: _controller.velocity,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Transform.scale(
          scale: _controller.value,
          alignment: Alignment.center,
          child: child,
        );
      },
      child: widget.child,
    );
  }
}

/// 弹簧版隐式数值动画：[value] 变化时用弹簧过渡（默认阻尼比 1.0、
/// 响应 0.35s），中途改目标从当前值起跳、带上当前速度，不跳变。
///
/// 替代 AnimatedPositioned/AnimatedContainer 里的固定时长 Curves：
/// 卡片堆叠的展开高度、各卡片的 top 位置都由它驱动——点另一张卡
/// 切换展开目标时，每张卡都从当前位置弹簧过渡到新位置。
class SpringValue extends StatefulWidget {
  const SpringValue({
    super.key,
    required this.value,
    required this.builder,
    this.child,
    this.dampingRatio = 1.0,
    this.response = 0.35,
  });

  /// 目标值。
  final double value;

  /// 每帧用当前值构建。
  final Widget Function(BuildContext context, double value, Widget? child)
      builder;

  final Widget? child;

  /// 阻尼比：1.0 临界阻尼（无回弹，默认）、动量手势约 0.8。
  final double dampingRatio;

  /// 响应时间（秒）：弹簧约在 3 倍响应时间内收敛，默认 0.35s。
  final double response;

  @override
  State<SpringValue> createState() => _SpringValueState();
}

class _SpringValueState extends State<SpringValue>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller =
        AnimationController.unbounded(vsync: this, value: widget.value);
  }

  @override
  void didUpdateWidget(covariant SpringValue oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.value != oldWidget.value) {
      _controller.springTo(
        widget.value,
        dampingRatio: widget.dampingRatio,
        response: widget.response,
        instant: reduceMotion(context),
      );
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) =>
          widget.builder(context, _controller.value, child),
      child: widget.child,
    );
  }
}

/// 弹簧曲线：把临界阻尼弹簧（阻尼比 1.0、响应 0.35s）的位置函数
/// 采样成 [Curve]，供 PageRoute 等只能接受 Curve 的地方使用。
/// 形状与 [appleSpring] 一致（起步快、收尾平滑、无回弹），
/// 时长由调用方定（建议 350–400ms，约等于一个响应时间）。
class AppleSpringCurve extends Curve {
  AppleSpringCurve({this.response = 0.35, this.dampingRatio = 1.0})
      : _sim = appleSpring(
          from: 0,
          to: 1,
          dampingRatio: dampingRatio,
          response: response,
        );

  final double response;
  final double dampingRatio;
  final SpringSimulation _sim;

  @override
  double transform(double t) {
    if (t <= 0) return 0;
    if (t >= 1) return 1;
    // 弹簧约在 3 倍响应时间内收敛；把这段时间映射到 [0, 1] 上。
    return _sim.x(t * response * 3).clamp(0.0, 1.0);
  }
}

/// 弹簧页面路由：进场用弹簧曲线轻微滑入（4% 宽度）+ 淡入；
/// 返回整页向右滑出、不淡出（见 [_AppleRouteTransition]，
/// 第 6 条修法：旧的“进出同一条淡入”让返回时两页文字重叠）。
/// 第 9 条：页面包一层 _SwipeBackPage——任何位置向右滑都可返回。
/// 第 6 条：右滑手势直接 scrub 路由动画控制器（见
/// [routeAnimationController]），上一页由 [SwipeBackUnderlay] 跟随
/// secondaryAnimation 做 30px 视差 + 变暗，与手指进度同步。
class ApplePageRoute<T> extends PageRouteBuilder<T> {
  ApplePageRoute({required WidgetBuilder builder, super.settings})
      : super(
          pageBuilder: (context, animation, secondaryAnimation) =>
              builder(context),
          transitionDuration: const Duration(milliseconds: 400),
          reverseTransitionDuration: const Duration(milliseconds: 400),
          transitionsBuilder:
              (context, animation, secondaryAnimation, child) =>
                  _AppleRouteTransition(animation: animation, child: child),
        );

  /// 驱动本路由进出过渡的动画控制器（[TransitionRoute.controller] 的
  /// 公开别名）：右滑返回手势进行中，[_SwipeBackPage] 直接给它赋值
  /// （controller.value = 1 - dx/屏宽），上一页的 secondaryAnimation
  /// 与它同源（见 routes.dart `_updateSecondaryAnimation`），所以上一页
  /// 的视差与亮度天然与手指进度同步；松手后再由它完成返回或回弹。
  AnimationController? get routeAnimationController => controller;

  /// 委托给上一页的过渡：只返回原内容，不做额外位移。
  ///
  /// 存在的意义是联动开关——[MaterialPageRoute.canTransitionTo] 只在
  /// 下一页是 MaterialRouteTransitionMixin 或带 delegatedTransition
  /// 时才放行（见 material/page.dart）；没有它，首页（MaterialApp.home
  /// 生成的 MaterialPageRoute）的 secondaryAnimation 永远是 dismissed，
  /// [SwipeBackUnderlay] 读不到进度。提供它之后，上一页的
  /// secondaryAnimation 与本路由动画同源，视差/变暗由
  /// [SwipeBackUnderlay] 直接跟随 secondaryAnimation 做；上一页原有
  /// 的 secondary 过渡则被框架以 dismissed 代理压住，不会双重位移。
  @override
  DelegatedTransitionBuilder? get delegatedTransition =>
      _swipeBackDelegatedTransition;

  static Widget? _swipeBackDelegatedTransition(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    bool allowSnapshotting,
    Widget? child,
  ) {
    return child;
  }

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return _SwipeBackPage(
      // 包一层底层视差：有页面盖到本页上面时，本页向左滑 60px 并变暗。
      child: SwipeBackUnderlay(
        child: super.buildPage(context, animation, secondaryAnimation),
      ),
    );
  }
}

/// 路由进出过渡（第 6 条修法：返回不再交叉淡化）。
///
/// 旧问题：进出共用同一条“4% 滑入 + 淡入”，返回时详情页只右移
/// 4% 屏宽、原地淡出；上一页只回 60px 视差，两页版式几乎重合，
/// 全程文字压文字（实测 1.60s 那帧两页 50/50 重叠）。
///
/// 现在按方向与阶段分三路：
///
/// - 进场（forward，未跑完过）：4% 滑入 + 淡入，旧行为不变；
/// - 进场跑完后（forward，已跑完过）：透明度恒 1、位移 0——拖动
///   跟手与弹簧归位/滑出的位置由 [_SwipeBackPage] 的 _dx 提供，
///   这里不再叠加淡出或位移。必须单独分这一路：拖动 scrub 的是
///   同一个控制器，但进场跑完后控制器的 _direction 仍是 forward，
///   所以拖动时 status 是 forward 不是 reverse，只按 status 分支
///   会漏掉拖动那条路（拖到 1/3 屏宽时透明度会掉到约 0.67）；
/// - 返回（reverse）：透明度恒 1，详情页向右整页滑出（线性，
///   400ms）；反转起点按进场映射取值，进场中途点返回也不跳变。
///
/// [SwipeBackUnderlay] 的 60px 视差 + 变暗不动。
class _AppleRouteTransition extends StatefulWidget {
  const _AppleRouteTransition({required this.animation, required this.child});

  final Animation<double> animation;
  final Widget child;

  @override
  State<_AppleRouteTransition> createState() => _AppleRouteTransitionState();
}

class _AppleRouteTransitionState extends State<_AppleRouteTransition> {
  /// 进场弹簧曲线（与旧 transitionsBuilder 同款，只用于进场映射）。
  final _springCurve = AppleSpringCurve();

  /// 进场动画是否跑完过一次（值到 1 且 status completed）。
  /// 跑完之前是进场阶段；跑完之后 forward 都是拖动 scrub/弹簧归位，
  /// 不再走进场的淡入/滑入。
  bool _entryDone = false;

  /// 反向开始时的控制器值（null = 当前不在反向）。
  double? _reverseFromValue;

  /// 反向开始时按进场映射算出的位移（屏宽分数）与透明度，
  /// 保证反转瞬间连续、不跳变。
  double _reverseFromSlide = 0;
  double _reverseFromFade = 1;

  @override
  Widget build(BuildContext context) {
    // 路由刚被 push 时 HeroController 会把它短暂 offstage 一帧
    // （让 hero 量最终位置），此时 proxy 动画恒为 1.0/completed——
    // 不能据此判定“进场跑完”，否则进场动画会被跳过、且之后拖动
    // 会错误地走淡入分支。
    final isOffstage = ModalRoute.of(context)?.offstage ?? false;
    final v = widget.animation.value.clamp(0.0, 1.0);
    final status = widget.animation.status;
    double slide; // 横向位移（屏宽分数），> 0 向右。
    double fade; // 透明度。
    if (status == AnimationStatus.reverse) {
      // 反向：第一次进入反向时按进场映射抓起点（连续、不跳变）。
      if (_reverseFromValue == null) {
        _reverseFromValue = v;
        final curved = _springCurve.transform(v);
        _reverseFromSlide = 0.04 * (1 - curved);
        _reverseFromFade = curved;
      }
      final from = _reverseFromValue!;
      // 线性滑出：从反转起点滑到整页宽；透明度从起点升到 1。
      final t = from > 0 ? ((from - v) / from).clamp(0.0, 1.0) : 1.0;
      slide = _reverseFromSlide + (1 - _reverseFromSlide) * t;
      fade = _reverseFromFade + (1 - _reverseFromFade) * t;
    } else {
      _reverseFromValue = null;
      if (!_entryDone) {
        // 进场：4% 滑入 + 淡入（旧行为）。
        final curved = _springCurve.transform(v);
        slide = 0.04 * (1 - curved);
        fade = curved;
        if (!isOffstage &&
            (status == AnimationStatus.completed || v >= 1.0)) {
          _entryDone = true;
        }
      } else {
        // 进场跑完后的 forward：拖动 scrub / 弹簧归位与滑出，
        // 位置由 _SwipeBackPage 的 _dx 提供，这里不叠加淡出或位移。
        slide = 0;
        fade = 1;
      }
    }
    return SlideTransition(
      key: const ValueKey('apple-route-slide'),
      position: AlwaysStoppedAnimation(Offset(slide, 0)),
      child: FadeTransition(
        key: const ValueKey('apple-route-fade'),
        opacity: AlwaysStoppedAnimation(fade),
        child: widget.child,
      ),
    );
  }
}

/// 上一页视差 + 变暗底层（第 6 条）：包在首页与每个经 [ApplePageRoute]
/// 打开的页面外层，跟随本路由的 [ModalRoute.secondaryAnimation]。
///
/// secondaryAnimation 在有页面盖上来时 0→1、顶页被划走（pop）时 1→0，
/// 而顶页右滑手势 scrub 的正是同一个 controller（见 [_SwipeBackPage]），
/// 所以视差与亮度与手指进度严格同步，不需要两边各自算进度：
///
/// - 偏移：被完全盖住时向左 [maxParallax]（默认 60px，第 5 条 v1.0.21），
///   回位时 0；
/// - 亮度：被完全盖住时叠一层黑色遮罩（不透明度 [maxDim]），回位时消失。
///
/// 没有页面盖在上面时 secondaryAnimation 恒为 0，不产生任何位移或遮罩；
/// 顶页自身（secondaryAnimation 为 0）也不受影响。
class SwipeBackUnderlay extends StatelessWidget {
  const SwipeBackUnderlay({
    super.key,
    required this.child,
    this.maxParallax = 60,
    this.maxDim = 0.2,
  });

  final Widget child;

  /// 被盖住时的最大左移量（px），默认 60（第 5 条 v1.0.21：30→60，
  /// 视差更明显、上一页的回位过程更可见）。
  final double maxParallax;

  /// 被盖住时的最大变暗程度（黑色遮罩不透明度），默认 0.2。
  final double maxDim;

  @override
  Widget build(BuildContext context) {
    final secondary =
        ModalRoute.of(context)?.secondaryAnimation ??
        kAlwaysDismissedAnimation;
    return AnimatedBuilder(
      animation: secondary,
      builder: (context, child) {
        // covered：0 = 完全露出（回位、正常亮度），1 = 被顶页完全盖住
        // （左移 60px、最暗）。
        final covered = secondary.value.clamp(0.0, 1.0);
        return Transform.translate(
          key: const ValueKey('swipe-back-parallax'),
          offset: Offset(-maxParallax * covered, 0),
          child: Stack(
            children: [
              child!,
              if (covered > 0)
                Positioned.fill(
                  child: IgnorePointer(
                    child: Container(
                      key: const ValueKey('swipe-back-dim'),
                      color: Colors.black.withValues(
                        alpha: maxDim * covered,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
      child: child,
    );
  }
}

/// 全页面右滑返回（第 9 条，第 6 条改手感）：所有经 ApplePageRoute 打开的页面
/// （详情页、编辑页、照片全屏查看器、设置页、裁剪页、改 PIN 页…），
/// 在页面任何位置向右滑都可以返回上一页；根页面（首页）不是
/// 经 ApplePageRoute 打开的，没有返回手势。
///
/// 手感（第 6 条，Cupertino 同款做法）：
/// - 当前页跟手横移（Transform 1:1），同时直接 scrub 路由动画控制器
///   （controller.value = 1 - dx/屏宽）：上一页的 secondaryAnimation
///   与它同源（[SwipeBackUnderlay]），上一页便带着 60px 视差从偏暗
///   逐渐回位、恢复正常亮度，与手指进度严格同步；
/// - 松手只按宽度判定（用户原话，第 5 条 v1.0.21：dx 超过屏宽 1/3
///   就返回，否则弹簧回弹）；不再看释放速度——轻甩但没过 1/3 屏宽
///   也会弹回；
/// - 手势期间通过 didStartUserGesture/didStopUserGesture 告诉 Navigator，
///   归位/滑出动画跑完才算手势结束。
///
/// 冲突归属（手势竞技场实测，见 test/probe_gesture_test.dart，
/// 已删除）：内层已有的横向手势优先——照片全屏查看器的左右翻页、
/// 裁剪页的拖动裁剪框、文本框的光标拖动等都会先认领手势，返回手势
/// 只在没有其他横向手势接管的区域生效；纵向滚动不受影响。
/// 进场动画没跑完时不认手势，避免与进场过渡打架。
class _SwipeBackPage extends StatefulWidget {
  const _SwipeBackPage({required this.child});

  final Widget child;

  @override
  State<_SwipeBackPage> createState() => _SwipeBackPageState();
}

class _SwipeBackPageState extends State<_SwipeBackPage>
    with SingleTickerProviderStateMixin {
  /// 当前跟手横移（px），≥ 0。
  double _dx = 0;

  /// 本次拖动是否在驱动返回（进场动画跑完且可返回时才认）。
  bool _dragging = false;

  /// 是否已向 Navigator 报过手势开始（需与 didStopUserGesture 严格配对）。
  bool _userGestureActive = false;

  /// 手势开始时抓到的 Navigator（dispose 时也可能要补一次 didStop）。
  NavigatorState? _navigatorState;

  /// 松手后的归位/滑出动画控制器：直接存横移量 _dx（unbounded，弹簧
  /// 可轻微超调），每帧把 _dx 同步回路由 controller（1 - _dx/屏宽），
  /// 上一页的视差/亮度便与归位动画同步。
  late final AnimationController _settleController;

  @override
  void initState() {
    super.initState();
    _settleController = AnimationController.unbounded(vsync: this, value: 0);
  }

  @override
  void dispose() {
    if (_userGestureActive) {
      _userGestureActive = false;
      _navigatorState?.didStopUserGesture();
    }
    _settleController.dispose();
    super.dispose();
  }

  double get _width => MediaQuery.sizeOf(context).width;

  /// 把当前横移量同步回路由动画控制器：controller.value = 1 - dx/屏宽。
  /// 上一页的 secondaryAnimation 与它同源，视差/亮度随之联动。
  /// 路由已不是当前页时不同步（避免对已 pop 的路由控制器赋值）。
  void _syncRouteController() {
    if (!mounted) return;
    final route = ModalRoute.of(context);
    if (route is! ApplePageRoute || !route.isCurrent) return;
    final controller = route.routeAnimationController;
    if (controller == null) return;
    controller.value = (1 - _dx / _width).clamp(0.0, 1.0);
  }

  void _stopUserGesture() {
    if (!_userGestureActive) return;
    _userGestureActive = false;
    _navigatorState?.didStopUserGesture();
  }

  /// 松手后把横移量用弹簧动画到目标（0 = 回弹，屏宽 = 滑出后返回）；
  /// 滑出完成后再 pop——页面已在屏外，pop 的反向过渡看不见，不跳变。
  /// pop 被拦截（PopScope canPop 为 false）时弹簧滑回原位。
  /// [velocity]：松手瞬间的横向速度（px/s，直接传手指速度——
  /// _dx 单位就是 px。第 6 条 v1.0.20：回弹必须从手指速度平滑接续，
  /// 不能从 0 起步；否则手指还在往右甩、页面却先停顿再弹）。
  Future<void> _settleTo(
    double target, {
    required bool thenPop,
    double dampingRatio = 0.8,
    double velocity = 0,
  }) async {
    final start = _dx;
    _syncRouteController();
    if ((target - start).abs() < 0.5) {
      setState(() {
        _dx = target;
        _syncRouteController();
      });
      if (thenPop) await _pop();
      return;
    }
    _settleController.stop();
    _settleController.value = start;
    void tick() {
      if (!mounted) return;
      setState(() {
        _dx = _settleController.value;
        _syncRouteController();
      });
    }

    _settleController.addListener(tick);
    try {
      await _settleController.springTo(
        target,
        dampingRatio: dampingRatio,
        response: 0.35,
        velocity: velocity,
        instant: reduceMotion(context),
      );
    } finally {
      _settleController.removeListener(tick);
    }
    if (!mounted) return;
    // 弹簧落点即目标（阻尼比 0.8 会轻微超调再收敛，收尾时补一次精确值）。
    setState(() {
      _dx = target;
      _syncRouteController();
    });
    if (thenPop) await _pop();
  }

  Future<void> _pop() async {
    final popped = await Navigator.of(context).maybePop();
    if (!popped && mounted) {
      // 被 PopScope 拦截：弹簧滑回原位，路由 controller 同步回 1。
      await _settleTo(0, thenPop: false, dampingRatio: 0.8);
    }
  }

  /// 松手收尾：滑出/回弹动画跑完才算手势结束；中途 dispose（如路由被
  /// 外部 pop）时抛出的异常无害，直接收尾即可。
  /// 第 6 条 v1.0.20：滑出与回弹都用欠阻尼弹簧（0.8）＋继承松手速度——
  /// 滑出是拖动的延续（手指往右甩、页面继续往右滑出），回弹同理。
  Future<void> _finishDrag(bool shouldPop, {double velocity = 0}) async {
    try {
      if (shouldPop) {
        await _settleTo(
          _width,
          thenPop: true,
          dampingRatio: 0.8,
          velocity: velocity,
        );
      } else {
        await _settleTo(0, thenPop: false, dampingRatio: 0.8, velocity: velocity);
      }
    } catch (_) {
      // 路由中途被 dispose 等情况：动画已无处落点，直接收尾。
    } finally {
      _stopUserGesture();
    }
  }

  void _onDragStart(DragStartDetails details) {
    // 根页面没有上一页；进场动画没跑完时不认（避免与进场过渡打架）。
    final route = ModalRoute.of(context);
    if (route == null ||
        !Navigator.of(context).canPop() ||
        route.animation?.status != AnimationStatus.completed) {
      _dragging = false;
      return;
    }
    if (route is! ApplePageRoute ||
        route.routeAnimationController == null) {
      _dragging = false;
      return;
    }
    // 认领：停掉可能还在跑的归位动画，横移量从当前位置连续接手，不重置；
    // 同时告诉 Navigator 手势开始，归位/滑出跑完才报结束。
    _navigatorState = Navigator.of(context);
    _navigatorState!.didStartUserGesture();
    _userGestureActive = true;
    _settleController.stop();
    _dx = (1 - route.routeAnimationController!.value).clamp(0.0, 1.0) *
        _width;
    _settleController.value = _dx;
    _dragging = true;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!_dragging) return;
    setState(() {
      _dx = (_dx + details.delta.dx).clamp(0.0, _width);
      _syncRouteController();
    });
  }

  void _onDragEnd(DragEndDetails details) {
    if (!_dragging) return;
    _dragging = false;
    // 只按宽度判定（用户原话，第 5 条 v1.0.21）：超过屏宽 1/3 就返回，
    // 否则弹簧回弹。不看释放速度：轻甩但没过 1/3 屏宽也会弹回。
    // 第 6 条 v1.0.20：判定不看速度，但回弹的初速度必须继承手指速度。
    unawaited(_finishDrag(
      _dx > _width / 3,
      velocity: details.velocity.pixelsPerSecond.dx,
    ));
  }

  void _onDragCancel() {
    if (!_dragging) return;
    _dragging = false;
    unawaited(_finishDrag(false));
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: _onDragStart,
      onHorizontalDragUpdate: _onDragUpdate,
      onHorizontalDragEnd: _onDragEnd,
      onHorizontalDragCancel: _onDragCancel,
      child: Transform.translate(
        offset: Offset(_dx, 0),
        child: widget.child,
      ),
    );
  }
}

/// 磨砂导航栏背景（Skill 第 12 节）：半透明底色 + 高斯模糊，
/// 内容在其下滚动时透出、但可读。用于 SliverAppBar/AppBar 的
/// flexibleSpace（同时把 AppBar 的 backgroundColor 设为透明）。
Widget frostedBarBackground(BuildContext context, {double blurSigma = 20}) {
  final surface = Theme.of(context).colorScheme.surface;
  return ClipRect(
    child: BackdropFilter(
      filter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
      child: Container(color: surface.withValues(alpha: 0.72)),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/widgets/document_card.dart';
import 'package:id_wallet/widgets/wallet_stack.dart';

/// 回归（v1.0.29，录屏 727d7746）：卡片排序拖动——用户反馈 v1.0.28
/// “只移了顶部部分，是不对的，要移动整张卡片”：v1.0.28 把被拖卡裁成
/// 56px 的带子，拖动中途只有条子在滑、卡身留在原地，像卡被撕成两截。
/// 修法（v1.0.29）：被拖卡全程 200 高、不裁剪，带阴影抬起、跟手指
/// 1:1 走；卡堆在落点张开一个整卡高的缺口跟着它走、离开的位置合拢；
/// 松手后整卡弹簧落进缺口、缺口再合拢。守住的两点：邻卡标题全程不
/// 被拦腰切（v1.0.27 的教训），邻卡跟手指连续让位、落位无跳变
/// （v1.0.28 修好的）。
///
/// 落位连续性（v1.0.30，录屏 5b1e876a）：用户反馈 v1.0.29“动画逻辑
/// 没毛病，就是卡放进去会停顿一下”——根因是落位与合拢两段串行、
/// 中间等落位弹簧的 .then：SpringSimulation.isDone 要求 |x|<1e-3px
/// 且 |v|<1e-3px/s，探针实测卡在 f13 已肉眼静止、缺口 f32 才开始合拢，
/// 中间 18 帧（~290ms）全静止；缺口合拢完到 onReorder 又拖 ~544ms。
/// 修法：卡一滑到槽位（余量首次 < 2px）就切画序、开始合拢；收尾也
/// 不等缺口弹簧的 .then，缺口余量 ≤0.5px 就清状态、回调。探针复测：
/// 缺口第 1 帧就开始合拢，总落位 208ms（原来 1248ms），无死帧。
/// 断言口径（见 _DragTrace.settleDeadRunMax / settleDoneFrame）：
/// - 落位全程无连续死帧（被拖卡顶边与缺口下方卡顶边同时 < 0.5px/帧、
///   且缺口还没合拢）：连续 ≤3 帧——余量刚过 2px 阈值时弹簧起步头
///   两帧是亚像素级移动（48ms，肉眼不可见）；旧设计的签名是 18 帧；
/// - 松手到 onReorder 总共 ≤800ms（新设计实测 ~208ms，旧设计 1248ms）。
///
/// 断言口径：
/// - 被拖卡全程完整可见：外框高度恒为 200（不是 56 的条子）；
/// - 被拖卡顶边跟手指 1:1（误差 ≤2px）；
/// - 长按后缺口已张开：缺口下方第一张卡的顶边 ≥ 被拖卡底边 − 1；
/// - 静止卡（顶边落在离散槽位上，误差 ≤0.5px）的标题行全程不被
///   被拖卡盖住（相交高度 0）；
/// - 标题部分遮盖分边统计：只在被拖卡确实画在最上层时才算（抬起
///   阴影透明度 > 0.29），且只算拖动/落位阶段（长按抬起的 ~200ms
///   过渡不采样——下面那张卡从被拖卡底边下连续滑出、标题是被
///   自己的滑动揭示的，不是被静止的裁剪边切的）；被越过的卡在穿
///   缺口时标题两边都会短暂探出——钻进时从被拖卡底边下（frac
///   0→0.11，约 6px 手指行程）、探出时从被拖卡顶边后（frac
///   0.78→0.89，同样约 6px）——每边 1～2 帧，是设计固有的连续揭示，
///   不是 v1.0.27 的签名（静止标题被裁剪边“扫”出来、连续 13/14
///   帧）。所以断言的是连续帧数（同一张卡连续被部分遮盖 ≤3 帧）
///   和总数（≤12），而不是某条边为 0；静止卡标题零遮挡另由
///   violations 兜底；
/// - 正在越过的卡（顶边在槽位之间）不判标题遮挡——它从被拖卡后方
///   滑过是标准换位动作，但它的顶边必须跟手指连续动（单帧 ≤40px），
///   不能滞后、不能突然出现；40px 而不是 v1.0.28 的 16px：缺口是
///   整卡高 200px，被越过的卡要在手指走一格（56px）的时间里穿过
///   整个缺口，速度是手指的 200/56 ≈ 3.57 倍（8px 步进时 28.6px/
///   帧）；合拢时缺口弹簧把下面卡上拉，峰值约 24px/帧——两者都是
///   连续的公式/弹簧驱动运动，不是跳变；真正的跳变（v1.0.27 的
///   一帧 144px）40px 仍能抓住；
/// - 被拖卡可见底边 V（抬起时 = 卡底；合拢时 = 下一张卡顶，两段在
///   切换点连续）单帧最大变化 < 40px；
/// - 落位后顺序与各卡顶边精确到位；取消时顺序不变、各卡回原槽位。

DocumentRecord _doc(String id, String typeId) => DocumentRecord(
  id: id,
  typeId: typeId,
  label: '测试证件',
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

class _GapHarness extends StatelessWidget {
  const _GapHarness({required this.docs, required this.onReorder});
  final List<DocumentRecord> docs;
  final void Function(List<String>)? onReorder;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 800,
          child: WalletStack(
            docs: docs,
            cardHeight: 200,
            peekHeight: 56,
            edgeHeight: 48,
            infoHeight: 340,
            gap: 12,
            topOffset: 0,
            expandedDocId: null,
            typeName: (typeId) => switch (typeId) {
              'bank_card' => '银行卡',
              'insurance' => '保险',
              _ => '身份证',
            },
            typeIcon: (_) => 'id_card',
            onTapCard: (_) {},
            onCollapse: () {},
            onOpenDetail: (_) {},
            onDelete: (_) {},
            onHide: (_) {},
            onReorder: (ids) => onReorder?.call(ids),
            photosLoader: (_) async => [],
          ),
        ),
      ),
    );
  }
}

/// 一次拖动全程的采样结果。
class _DragTrace {
  final List<String> violations = [];
  double maxVJump = 0;
  double draggedHeightMin = double.infinity;
  double topFollowMaxErr = 0;
  int topEdgePartials = 0;
  int bottomEdgePartials = 0;
  int maxPartialRun = 0;
  double shadowAlphaDrag = -1;
  bool gapOpenAtLongpress = false;
  List<String>? reordered;
  Map<String, double> finalTops = {};
  // 落位连续性（v1.0.30，录屏 5b1e876a）：松手后逐帧看被拖卡顶边与
  // 缺口下方卡顶边——“死帧” = 两者同时 < 0.5px/帧、且缺口还没合拢
  // （阴影 > 0.005）。旧设计等落位弹簧的 .then，卡静止后 18 帧全死
  // 才开始合拢；新设计卡一到槽位就合拢，死帧应为 0（余量刚过 2px
  // 阈值时弹簧起步头两帧是亚像素级，允许连续 ≤3 帧）。
  int settleDeadRunMax = 0;
  // 松手到 onReorder 的帧数（16ms/帧）；取消时为空，用 settleFrames 计。
  int? settleDoneFrame;
  int settleFrames = 0;
}

void main() {
  group('v1.0.29 排序整卡跟手', () {
    late Map<String, String> labels;
    late List<String> ids;

    Rect rectOf(WidgetTester tester, Finder f) {
      final tl = tester.getTopLeft(f);
      final sz = tester.getSize(f);
      return Rect.fromLTWH(tl.dx, tl.dy, sz.width, sz.height);
    }

    Rect cardRect(WidgetTester tester, String id) {
      final transform = find.byWidgetPredicate(
        (w) => w is Transform && w.key == ValueKey(id),
      );
      final boundary = find
          .descendant(of: transform, matching: find.byType(RepaintBoundary))
          .first;
      return rectOf(tester, boundary);
    }

    Rect titleRect(WidgetTester tester, String id, String label) {
      final card = find.byWidgetPredicate(
        (w) => w is WalletCard && w.doc.id == id,
      );
      final text = find
          .descendant(of: card, matching: find.text(label))
          .first;
      return rectOf(tester, text);
    }

    /// 抬起阴影的透明度（0 = 无阴影/不在拖动中）。阴影 Container
    /// 常驻（见 _positionedCard“注意”），key 按卡片区分。
    double shadowAlpha(WidgetTester tester, String dragId) {
      final shadow = find.byKey(
        ValueKey('reorder-lift-shadow-$dragId'),
      );
      if (shadow.evaluate().isEmpty) return 0;
      final container = tester.widget<Container>(shadow);
      final decoration = container.decoration as BoxDecoration?;
      final boxShadow = decoration?.boxShadow;
      if (boxShadow == null || boxShadow.isEmpty) return 0;
      return boxShadow.first.color.a;
    }

    bool shadowPresent(WidgetTester tester, String dragId) =>
        shadowAlpha(tester, dragId) > 0;

    double coverPx(Rect title, Rect over) {
      final inter = title.intersect(over);
      return inter.isEmpty ? 0 : inter.height;
    }

    bool isStationary(double top) {
      final slots = top / 56;
      return (slots - slots.round()).abs() * 56 <= 0.5;
    }

    Future<_DragTrace> runDrag(
      WidgetTester tester, {
      required List<DocumentRecord> docs,
      required Map<String, String> docLabels,
      required String dragId,
      required int steps,
      required double dyPerStep,
      bool cancel = false,
    }) async {
      labels = docLabels;
      ids = docs.map((d) => d.id).toList();
      final trace = _DragTrace();
      await tester.pumpWidget(
        _GapHarness(
          docs: docs,
          onReorder: (order) => trace.reordered = order,
        ),
      );
      await tester.pumpAndSettle();

      var prevTops = <String, double>{};
      double? prevV;
      double baseTop = 0;
      var dragStep = -1;
      String? partialRunCard;
      var partialRunLen = 0;
      // 落位速度统计的上一帧（只在 settle 阶段内连续）。
      double? prevSettleTop;
      double? prevSettleBelow;
      String? prevSettleBelowId;
      var settleDeadRun = 0;

      void sample(String phase) {
        final dRect = cardRect(tester, dragId);
        final alpha = shadowAlpha(tester, dragId);
        final reorderActive =
            trace.reordered == null &&
            (phase == 'longpress' ||
                phase.startsWith('drag') ||
                phase.startsWith('settle'));
        // 被拖卡是否确实画在最上层：合拢阶段（_reorderClosing）改回
        // 自然画序、下面的卡盖住被拖卡，几何重叠不再是遮挡。画序
        // 状态没有直接的 widget 可读，用阴影透明度当观测值：抬起/
        // 落位时阴影最重（≈0.30），合拢时跟着缺口淡掉。
        final draggedOnTop = reorderActive && alpha > 0.29;
        if (phase.startsWith('drag')) {
          trace.shadowAlphaDrag = alpha;
        }
        // 被拖卡外框高度：全程 200（不是 56 的条子）。
        if (phase == 'longpress' ||
            phase.startsWith('drag') ||
            phase.startsWith('settle')) {
          if (dRect.height < trace.draggedHeightMin) {
            trace.draggedHeightMin = dRect.height;
          }
        }
        // 跟手 1:1：顶边 = 长按时顶边 + 累计手指位移。
        if (phase.startsWith('drag')) {
          dragStep++;
          final expected = baseTop + (dragStep + 1) * dyPerStep;
          final err = (dRect.top - expected).abs();
          if (err > trace.topFollowMaxErr) trace.topFollowMaxErr = err;
        }
        // 长按时缺口已张开：缺口下方第一张卡的顶边 ≥ 被拖卡底边。
        if (phase == 'longpress') {
          final below = ids
              .where((id) => id != dragId)
              .map((id) => cardRect(tester, id).top)
              .where((t) => t > dRect.top + 1)
              .fold<double?>(null, (m, t) => m == null || t < m ? t : m);
          trace.gapOpenAtLongpress =
              below == null || below >= dRect.bottom - 1;
        }
        // 缺口下方第一张卡（顶边最小、且在被拖卡顶边之下）：可见底边
        // V 与落位速度统计共用。
        String? belowId;
        double? belowTop;
        for (final id in ids) {
          if (id == dragId) continue;
          final t = cardRect(tester, id).top;
          if (t > dRect.top + 1 && (belowTop == null || t < belowTop)) {
            belowTop = t;
            belowId = id;
          }
        }
        // 可见底边 V：抬起时 = 被拖卡底边；合拢/静止时 =
        // min(卡底, 下一张卡顶)——两段在切换点连续。
        final v = draggedOnTop
            ? dRect.bottom
            : (belowTop == null
                  ? dRect.bottom
                  : (dRect.bottom < belowTop ? dRect.bottom : belowTop));
        if (prevV != null) {
          final d = (v - prevV!).abs();
          if (d > trace.maxVJump) trace.maxVJump = d;
        }
        prevV = v;
        // 落位速度统计（v1.0.30）：松手后逐帧看被拖卡顶边与缺口下方
        // 卡顶边——“死帧” = 两者同时 < 0.5px/帧、且缺口还没合拢
        // （阴影 > 0.005）；旧设计等落位弹簧的 .then，卡静止后 18 帧
        // 全死才开始合拢。新设计卡一到槽位就合拢，死帧应为 0（余量
        // 刚过 2px 阈值时弹簧起步头两帧是亚像素级，允许连续 ≤3 帧）。
        if (phase.startsWith('settle')) {
          final si = int.parse(phase.substring(6));
          trace.settleFrames++;
          if (trace.reordered != null && trace.settleDoneFrame == null) {
            trace.settleDoneFrame = si;
          }
          final dTopS = prevSettleTop == null
              ? null
              : dRect.top - prevSettleTop!;
          final dBelowS =
              (prevSettleBelow == null || belowId != prevSettleBelowId)
              ? null
              : belowTop == null
              ? null
              : belowTop - prevSettleBelow!;
          if (dTopS != null && dBelowS != null) {
            final dead =
                dTopS.abs() < 0.5 && dBelowS.abs() < 0.5 && alpha > 0.005;
            if (dead) {
              settleDeadRun++;
              if (settleDeadRun > trace.settleDeadRunMax) {
                trace.settleDeadRunMax = settleDeadRun;
              }
            } else {
              settleDeadRun = 0;
            }
          }
          prevSettleTop = dRect.top;
          prevSettleBelow = belowTop;
          prevSettleBelowId = belowId;
        }
        // 各卡标题遮挡与顶边连续性。
        // 遮挡要按绘制顺序算：被拖卡画在最上层时几何重叠即被盖；
        // 合拢/静止时按顶边升序绘制，下面的卡画在被拖卡上面、
        // 几何重叠也不被盖。（不分这个，start/end 帧会把静止态下
        // 被拖卡 200 高的盒子与下方卡的几何重叠误判成遮挡。）
        final partialCards = <String>{};
        for (final id in ids) {
          final top = cardRect(tester, id).top;
          final prev = prevTops[id];
          if (prev != null && (top - prev).abs() > 40) {
            trace.violations.add(
              '$phase 卡 $id 顶边一帧跳 ${(top - prev).toStringAsFixed(1)}px'
              '（${prev.toStringAsFixed(1)} → ${top.toStringAsFixed(1)}）',
            );
          }
          prevTops[id] = top;
          if (id == dragId) continue;
          final title = titleRect(tester, id, labels[id]!);
          final cover = coverPx(title, dRect);
          final covered =
              cover > 0.5 && (draggedOnTop || top < dRect.top);
          if (isStationary(top) && covered) {
            trace.violations.add(
              '$phase 卡 $id 静止在槽位顶 ${top.toStringAsFixed(1)}，'
              '标题被盖 ${cover.toStringAsFixed(1)}px',
            );
          }
          // 标题部分遮盖分边统计（只在被拖卡画在最上层时算）：
          // 被越过的卡穿缺口时标题两边都会短暂探出——钻进时从
          // 被拖卡底边下、探出时从被拖卡顶边后，各 1～2 帧。
          if (draggedOnTop &&
              cover > 0.5 &&
              cover < title.height - 0.5) {
            if (dRect.top > title.top && dRect.top < title.bottom) {
              trace.topEdgePartials++;
              partialCards.add(id);
            } else if (dRect.bottom > title.top &&
                dRect.bottom < title.bottom) {
              trace.bottomEdgePartials++;
              partialCards.add(id);
            }
          }
        }
        // 部分遮盖连续帧：同一张卡连续多帧被部分遮盖 = v1.0.27
        // 的签名（标题被裁剪边“扫”出来、连续 13/14 帧）；新设计
        // 里被越过的卡每边只探出 1～2 帧。
        if (partialCards.length == 1 &&
            partialCards.first == partialRunCard) {
          partialRunLen++;
        } else if (partialCards.length == 1) {
          partialRunCard = partialCards.first;
          partialRunLen = 1;
        } else {
          partialRunCard = null;
          partialRunLen = 0;
        }
        if (partialRunLen > trace.maxPartialRun) {
          trace.maxPartialRun = partialRunLen;
        }
      }

      sample('start');
      final center = tester.getCenter(
        find
            .descendant(
              of: find.byWidgetPredicate(
                (w) => w is WalletCard && w.doc.id == dragId,
              ),
              matching: find.text(labels[dragId]!),
            )
            .first,
      );
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      // 长按抬起的 ~200ms 过渡不采样：缺口张开、下面那张卡从被拖卡
      // 底边下连续滑出。过渡跑完再开始断言——否则 start 帧到
      // longpress 帧之间下面那张卡顶边一共要滑 144px，会被误判成
      // “一帧跳变”。过渡本身是连续的（缺口弹簧），不采样不等于不验：
      // longpress 帧断言缺口已张开。
      for (var i = 0; i < 40; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
      prevTops = {};
      prevV = null;
      partialRunCard = null;
      partialRunLen = 0;
      prevSettleTop = null;
      prevSettleBelow = null;
      prevSettleBelowId = null;
      settleDeadRun = 0;
      sample('longpress');
      baseTop = cardRect(tester, dragId).top;
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(Offset(0, dyPerStep));
        await tester.pump(const Duration(milliseconds: 16));
        sample('drag$i');
      }
      if (cancel) {
        await gesture.cancel();
      } else {
        await gesture.up();
      }
      // 落位弹簧 + 缺口合拢逐帧：松手时 onReorder 回调，取消时阴影
      // 消失（缺口合拢完、_reorderDocId 清掉）；任一条件满足即结束。
      for (var i = 0;
          i < 200 &&
              (trace.reordered == null || cancel) &&
              shadowPresent(tester, dragId);
          i++) {
        await tester.pump(const Duration(milliseconds: 16));
        sample('settle$i');
      }
      await tester.pumpAndSettle();
      sample('end');
      for (final id in ids) {
        trace.finalTops[id] = cardRect(tester, id).top;
      }
      return trace;
    }

    testWidgets('上拖两格：静止卡标题不被盖、落位收尾无跳变', (tester) async {
      // 用户录屏场景：f（保险·商业）从最后一格上拖两个槽位。
      // 新录屏 5b1e876a 是同一几何：中行信用卡从最后一格上拖两格，
      // 落位停顿的回归断言也在这个测试里（见末尾 settle 断言）。
      final trace = await runDrag(
        tester,
        docs: [
          _doc('a', 'id_card'),
          _doc('b', 'insurance'),
          _doc('c', 'bank_card'),
          _doc('d', 'bank_card'),
          _doc('e', 'insurance'),
          _doc('f', 'insurance'),
        ],
        docLabels: {
          'a': '身份证',
          'b': '保险',
          'c': '银行卡',
          'd': '银行卡',
          'e': '保险',
          'f': '保险',
        },
        dragId: 'f',
        steps: 14,
        dyPerStep: -8,
      );
      expect(trace.violations, isEmpty, reason: trace.violations.join('\n'));
      expect(trace.reordered, ['a', 'b', 'c', 'f', 'd', 'e']);
      // 被拖卡全程整张：外框恒 200、跟手 1:1、缺口已张开、带阴影。
      expect(trace.draggedHeightMin, closeTo(200, 1));
      expect(trace.topFollowMaxErr, lessThanOrEqualTo(2));
      expect(trace.gapOpenAtLongpress, isTrue);
      expect(trace.shadowAlphaDrag, closeTo(0.30, 0.05));
      // 标题部分遮盖：同一张卡连续 ≤3 帧、总数 ≤12（见文件头口径）。
      // 标题部分遮盖：同一张卡连续 ≤3 帧（不是 v1.0.27 的 13 帧连扫），
      // 总数 ≤12。
      expect(trace.maxPartialRun, lessThanOrEqualTo(3));
      expect(
        trace.topEdgePartials + trace.bottomEdgePartials,
        lessThanOrEqualTo(12),
      );
      // 可见底边全程连续（v1.0.27 修复前一帧 144px）。
      expect(trace.maxVJump, lessThan(40));
      // 落位一气呵成（v1.0.30）：无连续死帧、松手到 onReorder ≤800ms。
      expect(trace.settleDeadRunMax, lessThanOrEqualTo(3));
      expect(trace.settleDoneFrame, isNotNull);
      expect(trace.settleDoneFrame! * 16, lessThanOrEqualTo(800));
      // 落位后各卡精确到位。
      expect(trace.finalTops['a'], closeTo(0, 2));
      expect(trace.finalTops['b'], closeTo(56, 2));
      expect(trace.finalTops['c'], closeTo(112, 2));
      expect(trace.finalTops['f'], closeTo(168, 2));
      expect(trace.finalTops['d'], closeTo(224, 2));
      expect(trace.finalTops['e'], closeTo(280, 2));
    });

    testWidgets('下拖一格：静止卡标题不被盖', (tester) async {
      final trace = await runDrag(
        tester,
        docs: [
          _doc('a', 'id_card'),
          _doc('b', 'bank_card'),
          _doc('c', 'insurance'),
        ],
        docLabels: {'a': '身份证', 'b': '银行卡', 'c': '保险'},
        dragId: 'a',
        steps: 10,
        dyPerStep: 8,
      );
      expect(trace.violations, isEmpty, reason: trace.violations.join('\n'));
      expect(trace.reordered, ['b', 'a', 'c']);
      expect(trace.draggedHeightMin, closeTo(200, 1));
      expect(trace.topFollowMaxErr, lessThanOrEqualTo(2));
      expect(trace.gapOpenAtLongpress, isTrue);
      expect(trace.shadowAlphaDrag, closeTo(0.30, 0.05));
      // 标题部分遮盖：同一张卡连续 ≤3 帧（不是 v1.0.27 的 13 帧连扫），
      // 总数 ≤12。
      expect(trace.maxPartialRun, lessThanOrEqualTo(3));
      expect(
        trace.topEdgePartials + trace.bottomEdgePartials,
        lessThanOrEqualTo(12),
      );
      expect(trace.maxVJump, lessThan(40));
      // 落位一气呵成（v1.0.30）：无连续死帧、松手到 onReorder ≤800ms。
      expect(trace.settleDeadRunMax, lessThanOrEqualTo(3));
      expect(trace.settleDoneFrame, isNotNull);
      expect(trace.settleDoneFrame! * 16, lessThanOrEqualTo(800));
      expect(trace.finalTops['b'], closeTo(0, 2));
      expect(trace.finalTops['a'], closeTo(56, 2));
      expect(trace.finalTops['c'], closeTo(112, 2));
    });

    testWidgets('拖到最后一格：整卡到底、不变坏', (tester) async {
      final trace = await runDrag(
        tester,
        docs: [
          _doc('a', 'id_card'),
          _doc('b', 'bank_card'),
          _doc('c', 'insurance'),
        ],
        docLabels: {'a': '身份证', 'b': '银行卡', 'c': '保险'},
        dragId: 'a',
        steps: 25,
        dyPerStep: 8,
      );
      expect(trace.violations, isEmpty, reason: trace.violations.join('\n'));
      expect(trace.reordered, ['b', 'c', 'a']);
      expect(trace.draggedHeightMin, closeTo(200, 1));
      expect(trace.topFollowMaxErr, lessThanOrEqualTo(2));
      expect(trace.gapOpenAtLongpress, isTrue);
      expect(trace.shadowAlphaDrag, closeTo(0.30, 0.05));
      // 标题部分遮盖：同一张卡连续 ≤3 帧（不是 v1.0.27 的 13 帧连扫），
      // 总数 ≤12。
      expect(trace.maxPartialRun, lessThanOrEqualTo(3));
      expect(
        trace.topEdgePartials + trace.bottomEdgePartials,
        lessThanOrEqualTo(12),
      );
      expect(trace.maxVJump, lessThan(40));
      // 落位一气呵成（v1.0.30）：无连续死帧、松手到 onReorder ≤800ms。
      expect(trace.settleDeadRunMax, lessThanOrEqualTo(3));
      expect(trace.settleDoneFrame, isNotNull);
      expect(trace.settleDoneFrame! * 16, lessThanOrEqualTo(800));
      expect(trace.finalTops['b'], closeTo(0, 2));
      expect(trace.finalTops['c'], closeTo(56, 2));
      expect(trace.finalTops['a'], closeTo(112, 2));
    });

    testWidgets('用户录屏场景：中行卡下拖一格，整张卡跟着手指走', (tester) async {
      // 录屏 727d7746：起始 身份证/工行储蓄/中行信用/机动车商业/
      // 交强险/浙商驾乘，结束 身份证/工行储蓄/机动车商业/中行信用/
      // 交强险/浙商驾乘。b、c 都是银行卡（工行储蓄/中行信用卡），
      // d、e、f 都是保险——标题按卡片定位，不按文本区分。
      final trace = await runDrag(
        tester,
        docs: [
          _doc('a', 'id_card'),
          _doc('b', 'bank_card'),
          _doc('c', 'bank_card'),
          _doc('d', 'insurance'),
          _doc('e', 'insurance'),
          _doc('f', 'insurance'),
        ],
        docLabels: {
          'a': '身份证',
          'b': '银行卡',
          'c': '银行卡',
          'd': '保险',
          'e': '保险',
          'f': '保险',
        },
        dragId: 'c',
        steps: 7,
        dyPerStep: 8,
      );
      expect(trace.violations, isEmpty, reason: trace.violations.join('\n'));
      expect(trace.reordered, ['a', 'b', 'd', 'c', 'e', 'f']);
      expect(trace.draggedHeightMin, closeTo(200, 1));
      expect(trace.topFollowMaxErr, lessThanOrEqualTo(2));
      expect(trace.gapOpenAtLongpress, isTrue);
      expect(trace.shadowAlphaDrag, closeTo(0.30, 0.05));
      // 标题部分遮盖：同一张卡连续 ≤3 帧（不是 v1.0.27 的 13 帧连扫），
      // 总数 ≤12。
      expect(trace.maxPartialRun, lessThanOrEqualTo(3));
      expect(
        trace.topEdgePartials + trace.bottomEdgePartials,
        lessThanOrEqualTo(12),
      );
      expect(trace.maxVJump, lessThan(40));
      // 落位一气呵成（v1.0.30）：无连续死帧、松手到 onReorder ≤800ms。
      expect(trace.settleDeadRunMax, lessThanOrEqualTo(3));
      expect(trace.settleDoneFrame, isNotNull);
      expect(trace.settleDoneFrame! * 16, lessThanOrEqualTo(800));
      expect(trace.finalTops['a'], closeTo(0, 2));
      expect(trace.finalTops['b'], closeTo(56, 2));
      expect(trace.finalTops['d'], closeTo(112, 2));
      expect(trace.finalTops['c'], closeTo(168, 2));
      expect(trace.finalTops['e'], closeTo(224, 2));
      expect(trace.finalTops['f'], closeTo(280, 2));
    });

    testWidgets('取消拖动：顺序不变、各卡回原槽位、不跳变', (tester) async {
      final trace = await runDrag(
        tester,
        docs: [
          _doc('a', 'id_card'),
          _doc('b', 'bank_card'),
          _doc('c', 'insurance'),
        ],
        docLabels: {'a': '身份证', 'b': '银行卡', 'c': '保险'},
        dragId: 'b',
        steps: 7,
        dyPerStep: 8,
        cancel: true,
      );
      expect(trace.violations, isEmpty, reason: trace.violations.join('\n'));
      expect(trace.reordered, isNull);
      expect(trace.draggedHeightMin, closeTo(200, 1));
      expect(trace.topFollowMaxErr, lessThanOrEqualTo(2));
      expect(trace.gapOpenAtLongpress, isTrue);
      // 标题部分遮盖：同一张卡连续 ≤3 帧（不是 v1.0.27 的 13 帧连扫），
      // 总数 ≤12。
      expect(trace.maxPartialRun, lessThanOrEqualTo(3));
      expect(
        trace.topEdgePartials + trace.bottomEdgePartials,
        lessThanOrEqualTo(12),
      );
      expect(trace.maxVJump, lessThan(40));
      // 落位一气呵成（v1.0.30）：无连续死帧、取消合拢总共 ≤800ms。
      expect(trace.settleDeadRunMax, lessThanOrEqualTo(3));
      expect(trace.settleFrames * 16, lessThanOrEqualTo(800));
      expect(trace.finalTops['a'], closeTo(0, 2));
      expect(trace.finalTops['b'], closeTo(56, 2));
      expect(trace.finalTops['c'], closeTo(112, 2));
    });

    testWidgets('从最后一格上拖一格：整卡跟手、顺序正确', (tester) async {
      final trace = await runDrag(
        tester,
        docs: [
          _doc('a', 'id_card'),
          _doc('b', 'bank_card'),
          _doc('c', 'insurance'),
        ],
        docLabels: {'a': '身份证', 'b': '银行卡', 'c': '保险'},
        dragId: 'c',
        steps: 7,
        dyPerStep: -8,
      );
      expect(trace.violations, isEmpty, reason: trace.violations.join('\n'));
      expect(trace.reordered, ['a', 'c', 'b']);
      expect(trace.draggedHeightMin, closeTo(200, 1));
      expect(trace.topFollowMaxErr, lessThanOrEqualTo(2));
      expect(trace.gapOpenAtLongpress, isTrue);
      expect(trace.shadowAlphaDrag, closeTo(0.30, 0.05));
      // 标题部分遮盖：同一张卡连续 ≤3 帧（不是 v1.0.27 的 13 帧连扫），
      // 总数 ≤12。
      expect(trace.maxPartialRun, lessThanOrEqualTo(3));
      expect(
        trace.topEdgePartials + trace.bottomEdgePartials,
        lessThanOrEqualTo(12),
      );
      expect(trace.maxVJump, lessThan(40));
      // 落位一气呵成（v1.0.30）：无连续死帧、松手到 onReorder ≤800ms。
      expect(trace.settleDeadRunMax, lessThanOrEqualTo(3));
      expect(trace.settleDoneFrame, isNotNull);
      expect(trace.settleDoneFrame! * 16, lessThanOrEqualTo(800));
      expect(trace.finalTops['a'], closeTo(0, 2));
      expect(trace.finalTops['c'], closeTo(56, 2));
      expect(trace.finalTops['b'], closeTo(112, 2));
    });
  });
}

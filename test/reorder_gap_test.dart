import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/widgets/document_card.dart';
import 'package:id_wallet/widgets/wallet_stack.dart';

/// 回归（v1.0.28，录屏 e06929ec）：卡片排序插入动画——
/// ① 松手落位还是生硬；② 边缘遮挡（标题被拦腰切）。
/// 根因（探针实测）：v1.0.27 只在落位期间裁剪，拖动中被拖卡全高画在
/// 最上层，被挤开的卡标题被盖满 29px 长达 13/14 帧；落位时顶边只动
/// 7px、裁剪边从 375 扫到 224，标题是被裁剪边“扫”出来的。
/// 修法：被拖卡在拖动和落位全程只露一个 peek（56），邻卡按间隙插值
/// 跟手指连续让位，不再离散换位加弹簧滞后。
///
/// 断言口径：
/// - 静止卡（顶边落在离散槽位上，误差 ≤0.5px）的标题行全程不被
///   被拖卡的可见带子盖住（相交高度 0）；
/// - 正在越过的卡（顶边在槽位之间）不判标题遮挡——它从带子下方
///   滑过是标准换位动作，但它的顶边必须跟手指连续动（单帧 ≤16px），
///   不能滞后、不能突然出现；
/// - 被拖卡可见底边 V（顶边 + 裁剪；裁剪消失后取下一张卡顶）单帧
///   最大变化 < 40px；
/// - 落位后顺序与各卡顶边精确到位。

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
  double lastClip = -1;
  bool sawClip = false;
  final List<double> clipSeries = [];
  List<String>? reordered;
  Map<String, double> finalTops = {};
}

void main() {
  group('v1.0.28 排序间隙跟手', () {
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

    double clipHeightOf(WidgetTester tester, String id) {
      final transform = find.byWidgetPredicate(
        (w) => w is Transform && w.key == ValueKey(id),
      );
      final clip = find.descendant(
        of: transform,
        matching: find.byType(ClipRect),
      );
      if (clip.evaluate().isEmpty) return -1;
      return tester.getSize(clip.first).height;
    }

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

      void sample(String phase) {
        final dRect = cardRect(tester, dragId);
        final clip = clipHeightOf(tester, dragId);
        // 裁剪是否生效：只在拖动/落位进行中（ClipRect 结构常驻，
        // 见 _positionedCard“注意 2”，不能靠有没有 ClipRect 判断）。
        // 长按瞬间排序已开始，也算生效期。
        final clipping =
            (phase == 'longpress' ||
                phase.startsWith('drag') ||
                phase.startsWith('settle')) &&
            trace.reordered == null;
        if (clipping) {
          trace.sawClip = true;
          trace.lastClip = clip;
          trace.clipSeries.add(clip);
        }
        // 可见底边 V：裁剪生效时 = 卡顶 + 裁剪；否则 =
        // min(卡底, 下一张卡顶)——与旧测试同一口径。
        double v;
        if (clipping) {
          v = dRect.top + clip;
        } else {
          final below = ids
              .where((id) => id != dragId)
              .map((id) => cardRect(tester, id).top)
              .where((t) => t > dRect.top + 1)
              .fold<double?>(null, (m, t) => m == null || t < m ? t : m);
          v = below == null
              ? dRect.top + 200
              : (dRect.top + 200 < below ? dRect.top + 200 : below);
        }
        if (prevV != null) {
          final d = (v - prevV!).abs();
          if (d > trace.maxVJump) trace.maxVJump = d;
        }
        prevV = v;
        // 各卡标题遮挡与顶边连续性。
        // 遮挡要按绘制顺序算：排序进行中（_reorderDocId 非空）被拖卡
        // 强制画在最上层，几何重叠即被盖；排序结束/未开始时按顶边
        // 升序绘制，下面的卡画在被拖卡上面、几何重叠也不被盖。
        // （不分这个，start/end 帧会把静止态下被拖卡 200 高的盒子
        // 与下方卡的几何重叠误判成遮挡。）
        final reorderActive =
            trace.reordered == null &&
            (phase == 'longpress' ||
                phase.startsWith('drag') ||
                phase.startsWith('settle'));
        for (final id in ids) {
          final top = cardRect(tester, id).top;
          final prev = prevTops[id];
          if (prev != null && (top - prev).abs() > 16) {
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
              cover > 0.5 && (reorderActive || top < dRect.top);
          if (isStationary(top) && covered) {
            trace.violations.add(
              '$phase 卡 $id 静止在槽位顶 ${top.toStringAsFixed(1)}，'
              '标题被盖 ${cover.toStringAsFixed(1)}px',
            );
          }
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
      sample('longpress');
      for (var i = 0; i < steps; i++) {
        await gesture.moveBy(Offset(0, dyPerStep));
        await tester.pump(const Duration(milliseconds: 16));
        sample('drag$i');
      }
      await gesture.up();
      for (var i = 0; i < 120 && trace.reordered == null; i++) {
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
      // 可见底边全程连续（v1.0.27 修复前一帧 144px）。
      expect(trace.maxVJump, lessThan(40));
      // 落位收尾时被拖卡已裁到一个 peek（56）。
      expect(trace.sawClip, isTrue);
      expect(trace.lastClip, closeTo(56, 2));
      // 拖出最后一格时裁剪从全高 200 连续收到 56（不跳变）。
      expect(trace.clipSeries.first, closeTo(200, 2));
      expect(trace.clipSeries.last, closeTo(56, 2));
      for (var i = 1; i < trace.clipSeries.length; i++) {
        expect(
          trace.clipSeries[i],
          lessThanOrEqualTo(trace.clipSeries[i - 1] + 1),
          reason: '裁剪第 $i 帧反向长回去了',
        );
      }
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
      expect(trace.maxVJump, lessThan(40));
      expect(trace.lastClip, closeTo(56, 2));
      expect(trace.finalTops['b'], closeTo(0, 2));
      expect(trace.finalTops['a'], closeTo(56, 2));
      expect(trace.finalTops['c'], closeTo(112, 2));
    });

    testWidgets('拖到最后一格：被拖卡连续长到全高', (tester) async {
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
      expect(trace.maxVJump, lessThan(40));
      // 滑进最后一格时裁剪从 peek 连续长到全高 200。
      expect(trace.clipSeries.first, closeTo(56, 2));
      expect(trace.lastClip, closeTo(200, 2));
      // 落位弹簧是欠阻尼（阻尼比 0.8），顶边过冲时裁剪会跟着回落
      // 一两 px——连续变化不是跳变，容差 5px；真跳变是几十 px。
      for (var i = 1; i < trace.clipSeries.length; i++) {
        expect(
          trace.clipSeries[i],
          greaterThanOrEqualTo(trace.clipSeries[i - 1] - 5),
          reason: '裁剪第 $i 帧反向缩回去了',
        );
      }
      expect(trace.finalTops['b'], closeTo(0, 2));
      expect(trace.finalTops['c'], closeTo(56, 2));
      expect(trace.finalTops['a'], closeTo(112, 2));
    });
  });
}

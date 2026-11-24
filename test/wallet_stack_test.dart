import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/screens/photo_crop_screen.dart';
import 'package:id_wallet/widgets/document_card.dart';
import 'package:id_wallet/widgets/wallet_stack.dart';
import 'package:image/image.dart' as img;

/// WalletStack 测试：吸附计算（纯函数）与四种手势
/// （上下滑动切换、点卡展开、右滑删除确认、长按拖动排序）。
///
/// 背景：上一轮首页是 CustomScrollView 里的静态堆叠，没有跟手滑动；
/// 这一轮按用户给的两段 Apple Wallet 视频重做（静止态卡片几乎全露、
/// 间距约一整张卡高；展开态卡片置顶 + 信息面板 + 其余卡收到底部）。
///
/// 本轮（卡片一样大）：后方卡不再缩小/压暗，所有卡片始终同样大小；
/// 滑动切换时卡片之间间距拉开（最大 +15%），距离感只用间距表达。

// 卡片标题恒为类型名（第 3 条修订）：三张测试卡用不同类型区分定位。
DocumentRecord fakeDoc(String id, String typeId) => DocumentRecord(
  id: id,
  typeId: typeId,
  label: '测试证件',
  createdAt: DateTime(2026, 1, 1),
  updatedAt: DateTime(2026, 1, 1),
);

class _Harness extends StatefulWidget {
  const _Harness({
    required this.docs,
    this.onDelete,
    this.onHide,
    this.onReorder,
    this.topOffset = 0,
    this.peekHeight = 190,
    this.photosLoader,
  });

  final List<DocumentRecord> docs;
  final void Function(DocumentRecord)? onDelete;
  final void Function(DocumentRecord)? onHide;
  final void Function(List<String>)? onReorder;

  /// 堆叠顶部偏移（首页传 72，让出顶部悬浮按钮区）。
  final double topOffset;

  /// 折叠露出高度（首页传 48；默认 190 是旧版测试用的大露出）。
  final double peekHeight;

  /// 展开面板的照片加载器（默认空；照片条带测试传两张假照片）。
  final Future<List<DocumentPhoto>> Function(String)? photosLoader;

  @override
  State<_Harness> createState() => _HarnessState();
}

class _HarnessState extends State<_Harness> {
  String? expandedId;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          height: 800,
          child: WalletStack(
            docs: widget.docs,
            cardHeight: 200,
            peekHeight: widget.peekHeight,
            edgeHeight: 48,
            infoHeight: 340,
            gap: 12,
            topOffset: widget.topOffset,
            expandedDocId: expandedId,
            typeName: (typeId) => switch (typeId) {
                  'bank_card' => '银行卡',
                  'passport' => '护照',
                  _ => '身份证',
                },
            typeIcon: (_) => 'id_card',
            onTapCard: (doc) => setState(
              () => expandedId = expandedId == doc.id ? null : doc.id,
            ),
            onCollapse: () => setState(() => expandedId = null),
            onOpenDetail: (_) {},
            onDelete: (doc) => widget.onDelete?.call(doc),
            onHide: (doc) => widget.onHide?.call(doc),
            onReorder: (ids) => widget.onReorder?.call(ids),
            photosLoader: widget.photosLoader ?? (_) async => [],
          ),
        ),
      ),
    );
  }
}

void main() {
  group('snapCarouselIndex', () {
    test('无速度时按位置就近吸附', () {
      expect(
        snapCarouselIndex(
          position: 0.4,
          velocityPxPerSecond: 0,
          peekHeight: 190,
          count: 3,
        ),
        0,
      );
      expect(
        snapCarouselIndex(
          position: 0.6,
          velocityPxPerSecond: 0,
          peekHeight: 190,
          count: 3,
        ),
        1,
      );
    });

    test('向上猛甩：动量投射前进一张', () {
      expect(
        snapCarouselIndex(
          position: 0,
          velocityPxPerSecond: -2000,
          peekHeight: 190,
          count: 3,
        ),
        1,
      );
    });

    test('向上狠甩：动量投射到最后一张', () {
      expect(
        snapCarouselIndex(
          position: 0,
          velocityPxPerSecond: -4000,
          peekHeight: 190,
          count: 3,
        ),
        2,
      );
    });

    test('向下猛甩：动量投射回退一张', () {
      expect(
        snapCarouselIndex(
          position: 2,
          velocityPxPerSecond: 2000,
          peekHeight: 190,
          count: 3,
        ),
        1,
      );
    });

    test('只有一张卡时永远是 0', () {
      expect(
        snapCarouselIndex(
          position: 0,
          velocityPxPerSecond: -2000,
          peekHeight: 190,
          count: 1,
        ),
        0,
      );
    });
  });

  group('WalletStack 手势', () {
    final docs = [
      fakeDoc('a', 'id_card'),
      fakeDoc('b', 'bank_card'),
      fakeDoc('c', 'passport'),
    ];

    Future<void> pumpStack(
      WidgetTester tester, {
      void Function(DocumentRecord)? onDelete,
      void Function(DocumentRecord)? onHide,
      void Function(List<String>)? onReorder,
      double topOffset = 0,
      double peekHeight = 190,
    }) async {
      await tester.pumpWidget(
        _Harness(
          docs: docs,
          onDelete: onDelete,
          onHide: onHide,
          onReorder: onReorder,
          topOffset: topOffset,
          peekHeight: peekHeight,
        ),
      );
      await tester.pumpAndSettle();
    }

    /// 某张卡标题行的纵坐标（越小越靠上，即越靠前）。
    double topOf(WidgetTester tester, String label) =>
        tester.getTopLeft(find.text(label).first).dy;

    testWidgets('初始：第一张在最上', (tester) async {
      await pumpStack(tester);
      expect(topOf(tester, '身份证'), lessThan(topOf(tester, '银行卡')));
      expect(topOf(tester, '银行卡'), lessThan(topOf(tester, '护照')));
    });

    testWidgets('静止态：后一张卡盖在前一张之上（重叠处点到后一张）', (tester) async {
      await pumpStack(tester);
      // 卡一在 0..200，卡二在 190..390，重叠带 190..200；
      // 点重叠带中间：应点中后一张卡二（展开它），而不是卡一。
      await tester.tapAt(const Offset(200, 195));
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      expect(topOf(tester, '银行卡'), closeTo(18, 2));
    });

    testWidgets('上滑 200px：第二张顶上来并吸附到位', (tester) async {
      await pumpStack(tester);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(0, -200),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      // 第二张卡吸附到顶（标题行在卡片内 18px 处），第一张滑到屏幕上方。
      expect(topOf(tester, '银行卡'), closeTo(18, 2));
      expect(topOf(tester, '身份证'), lessThan(0));
    });

    testWidgets('topOffset=72：静止与展开时卡顶都在 72', (tester) async {
      await pumpStack(tester, topOffset: 72);
      // 标题行在卡片内 18px 处。
      expect(topOf(tester, '身份证'), closeTo(72 + 18, 2));
      expect(topOf(tester, '银行卡'), closeTo(72 + 190 + 18, 2));
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      // 展开的卡顶在 72 不动，面板接在它下方。
      expect(topOf(tester, '身份证'), closeTo(72 + 18, 2));
    });

    testWidgets('上滑途中卡片越过 topOffset 进入按钮区、内层 Stack 不裁剪', (tester) async {
      await pumpStack(tester, topOffset: 72);
      // 内层 Stack 必须 Clip.none，否则卡片上滑到堆叠顶边就被裁掉、
      // 永远进不了按钮区（首页按钮区 y 8–64，即卡顶 < 64）。
      expect(
        find.descendant(
          of: find.byType(WalletStack),
          matching: find.byWidgetPredicate(
            (w) => w is Stack && w.clipBehavior == Clip.none,
          ),
        ),
        findsOneWidget,
      );
      final center = tester.getCenter(find.text('身份证').first);
      final gesture = await tester.startGesture(center);
      // 小步递增移动（模拟手指滑动），每次 pump。第一步被触摸
      // slop 吃掉、位移从第二步起算，5 步后 s≈0.42、卡顶已进按钮区。
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      // 切换途中：第一张卡顶已滑进按钮区（< 64），甚至滑出堆叠顶边
      // （< 0）也不被裁掉。
      expect(topOf(tester, '身份证'), lessThan(64));
      // 再滑 5 步（共约 -180px 有效位移）：s 过 0.5，松手吸附到下一张。
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      // 吸附到位后第二张卡顶到 72。
      expect(topOf(tester, '银行卡'), closeTo(72 + 18, 2));
    });

    testWidgets('顶部下滑：橡皮筋回弹，仍是第一张在最上', (tester) async {
      await pumpStack(tester);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(0, 100),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(topOf(tester, '身份证'), lessThan(topOf(tester, '银行卡')));
      expect(topOf(tester, '身份证'), closeTo(18, 2));
    });

    testWidgets('点第二张卡：展开，出现信息面板', (tester) async {
      await pumpStack(tester);
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      expect(topOf(tester, '银行卡'), closeTo(18, 2));
      // 其余卡收到底部（测试视口 600 高，面板被压矮到约 264，底卡约 507/555）。
      expect(topOf(tester, '身份证'), greaterThan(450));
      expect(topOf(tester, '护照'), greaterThan(450));
    });

    testWidgets('展开后下滑卡片：收起', (tester) async {
      await pumpStack(tester);
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(0, 150),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsNothing);
    });

    testWidgets('堆叠里的卡片一样大：后方卡不缩小、不压暗', (tester) async {
      await pumpStack(tester);
      final sizes = [
        for (var i = 0; i < 3; i++)
          tester.getSize(find.byType(WalletCard).at(i)),
      ];
      for (final size in sizes) {
        expect(size.width, sizes.first.width);
        expect(size.height, sizes.first.height);
      }
      // 卡面不压暗：没有黑色遮罩层。
      expect(
        find.byWidgetPredicate((w) {
          if (w is! Container) return false;
          final decoration = w.decoration;
          if (decoration is! BoxDecoration) return false;
          final color = decoration.color;
          return color != null && color.a > 0 && color.r == 0 && color.g == 0;
        }),
        findsNothing,
      );
    });

    testWidgets('滑动途中卡片间距拉开、卡片仍一样大', (tester) async {
      await pumpStack(tester);
      final center = tester.getCenter(find.text('身份证').first);
      final gesture = await tester.startGesture(center);
      // 小步递增移动（模拟手指滑动），每次 pump。
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      // 切换途中（s≈0.53）：间距从 190 拉开到约 218，卡片尺寸不变。
      final gap = topOf(tester, '银行卡') - topOf(tester, '身份证');
      expect(gap, greaterThan(200));
      expect(
        tester.getSize(find.byType(WalletCard).at(0)),
        tester.getSize(find.byType(WalletCard).at(1)),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      // 吸附到位后间距回到 190。
      final settledGap = topOf(tester, '银行卡') - topOf(tester, '身份证');
      expect(settledGap, closeTo(190, 2));
    });

    testWidgets('左滑超过阈值：露出隐藏与删除；点删除弹确认，取消不删', (tester) async {
      DocumentRecord? deleted;
      await pumpStack(tester, onDelete: (d) => deleted = d);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      // 操作区停住：隐藏与删除两个按钮都露出来，还没弹确认框。
      expect(find.text('隐藏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('删除「身份证」？'), findsNothing);
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      expect(find.text('删除「身份证」？'), findsOneWidget);
      expect(
        find.text('删除后不会立即销毁，可在 30 天内在设置－最近删除中恢复。'),
        findsOneWidget,
      );
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(find.text('删除「身份证」？'), findsNothing);
      expect(deleted, isNull);
      expect(find.text('身份证'), findsWidgets);
    });

    testWidgets('左滑超过阈值：点删除确认后回调 onDelete', (tester) async {
      DocumentRecord? deleted;
      await pumpStack(tester, onDelete: (d) => deleted = d);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('删除'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, '删除'));
      await tester.pumpAndSettle();
      expect(deleted?.id, 'a');
    });

    testWidgets('左滑超过阈值：点隐藏回调 onHide，操作区收起', (tester) async {
      DocumentRecord? hidden;
      await pumpStack(tester, onHide: (d) => hidden = d);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsOneWidget);
      await tester.tap(find.text('隐藏'));
      await tester.pumpAndSettle();
      expect(hidden?.id, 'a');
      expect(find.text('隐藏'), findsNothing);
      expect(find.text('删除'), findsNothing);
    });

    testWidgets('左滑没过阈值：弹回，不露出操作', (tester) async {
      await pumpStack(tester);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(-50, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsNothing);
      expect(find.text('删除'), findsNothing);
    });

    testWidgets('右滑：不露出操作、不弹确认框', (tester) async {
      await pumpStack(tester);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(120, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsNothing);
      expect(find.text('删除'), findsNothing);
      expect(find.text('删除「身份证」？'), findsNothing);
    });

    testWidgets('全览 peek 48：左滑中间卡，隐藏/删除可见且可点（第 2 条）', (tester) async {
      DocumentRecord? hidden;
      await pumpStack(tester, onHide: (d) => hidden = d, peekHeight: 48);
      await tester.timedDrag(
        find.text('银行卡').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      // 按钮必须可点中（不被下一张叠着的卡盖住）。
      expect(find.text('隐藏').hitTestable(), findsOneWidget);
      await tester.tap(find.text('隐藏'));
      await tester.pumpAndSettle();
      expect(hidden?.id, 'b');
    });

    testWidgets('展开态：左滑展开卡与下方折叠卡均不出现操作（第 5 条）', (tester) async {
      DocumentRecord? hidden;
      await pumpStack(tester, onHide: (d) => hidden = d);
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsNothing);
      expect(find.text('删除'), findsNothing);
      // 下方折叠卡（银行卡）在展开态收到底部，在它上面左滑也不出操作。
      await tester.timedDrag(
        find.text('银行卡').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsNothing);
      expect(find.text('删除'), findsNothing);
      expect(hidden, isNull);
    });

    testWidgets('收起动画进行中：左滑仍不出现操作（第 5 条）', (tester) async {
      DocumentRecord? hidden;
      await pumpStack(tester, onHide: (d) => hidden = d);
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      // 再点一次开始收起：expandedDocId 立即变 null，但卡片视觉上仍展开。
      await tester.tap(find.text('身份证').first);
      await tester.pump(const Duration(milliseconds: 100));
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsNothing);
      expect(find.text('删除'), findsNothing);
      expect(hidden, isNull);
      expect(find.text('复制信息'), findsNothing);
    });

    testWidgets('折叠态只显示大字、展开后副标题接在大字后面（第 9 条）',
        (tester) async {
      final docsWithNumber = [
        fakeDoc('a', 'id_card'),
        DocumentRecord(
          id: 'b',
          typeId: 'bank_card',
          label: '测试证件',
          number: '6225880123451002',
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
        fakeDoc('c', 'passport'),
      ];
      await tester.pumpWidget(_Harness(docs: docsWithNumber));
      await tester.pumpAndSettle();
      // 折叠态：只显示大字证件名，副标题（尾号1002）不显示。
      expect(find.text('尾号1002'), findsNothing);
      // 点开银行卡：副标题出现在大字后面、同一行。
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(find.text('尾号1002'), findsOneWidget);
      final titleTop = tester.getTopLeft(find.text('银行卡').first).dy;
      final titleBottom = tester.getBottomLeft(find.text('银行卡').first).dy;
      final subTop = tester.getTopLeft(find.text('尾号1002')).dy;
      final subBottom = tester.getBottomLeft(find.text('尾号1002')).dy;
      expect(subTop, greaterThan(titleTop));
      expect(subBottom, lessThan(titleBottom));
      // 再收起：副标题又藏起来，折叠态只剩大字。
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(find.text('尾号1002'), findsNothing);
    });

    testWidgets('收起动画：非首张卡从展开位连续滑回轮播位、不跳变（第 3 条）', (tester) async {
      await pumpStack(tester);
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(topOf(tester, '银行卡'), closeTo(18, 2));
      // 再点一次收起：分步 pump（弹簧按帧推进），150ms 时卡片应在
      // 展开位（18）与轮播位（208）之间，而不是瞬间跳回 208。
      await tester.tap(find.text('银行卡').first);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final mid = topOf(tester, '银行卡');
      expect(mid, greaterThan(40));
      expect(mid, lessThan(200));
      await tester.pumpAndSettle();
      expect(topOf(tester, '银行卡'), closeTo(208, 2));
    });

    testWidgets('左滑超限：橡皮筋收力，卡片不滑出操作区太远（第 7 条）', (tester) async {
      await pumpStack(tester);
      // 从卡片右侧开始拖（手指全程留在屏幕内），向左拖 300px。
      final cardA = find.byWidgetPredicate(
        (w) => w is WalletCard && w.doc.id == 'a',
      );
      final start = tester.getTopLeft(cardA) + const Offset(350, 100);
      final gesture = await tester.startGesture(start);
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(-50, 0));
        await tester.pump(const Duration(milliseconds: 50));
      }
      // 拖了 300px，卡片只滑到约 -207（操作区 160 + 橡皮筋约 47），
      // 不会跟着手指滑到 -300、露出操作区之外的空洞。
      final left = tester.getTopLeft(cardA).dx;
      expect(left, greaterThan(-250));
      expect(left, lessThan(-160));
      await gesture.up();
      await tester.pumpAndSettle();
      // 松手后弹簧停在操作区宽度处，隐藏/删除露出来。
      expect(find.text('隐藏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
    });

    testWidgets('卡片位移走 Transform、每张卡有独立重绘边界（第 3 条）', (tester) async {
      await pumpStack(tester);
      // 每张卡一个 RepaintBoundary（移动时只合成、不重绘整叠）。
      expect(
        find.descendant(
          of: find.byType(WalletStack),
          matching: find.byType(RepaintBoundary),
        ),
        findsNWidgets(3),
      );
      // 卡片由 Transform 直接挂在 Stack 下（不是 Positioned top 驱动）。
      expect(
        find.descendant(
          of: find.byType(WalletStack),
          matching: find.byWidgetPredicate(
            (w) => w is Transform && w.child is SizedBox,
          ),
        ),
        findsNWidgets(3),
      );
    });

    testWidgets('长按第一张往下拖过一张：换位并回调新顺序', (tester) async {
      List<String>? reordered;
      await pumpStack(tester, onReorder: (ids) => reordered = ids);
      final center = tester.getCenter(find.text('身份证').first);
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      await gesture.moveBy(const Offset(0, 220));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
      expect(reordered, ['b', 'a', 'c']);
      expect(topOf(tester, '银行卡'), lessThan(topOf(tester, '身份证')));
    });
  });

  group('展开面板照片与安全码（第 2、5 条）', () {
    /// 生成一张 width×height 的纯色 PNG，返回路径。
    String makePng(Directory dir, int width, int height, String name) {
      final image = img.Image(width: width, height: height);
      img.fill(image, color: img.ColorRgb8(30, 60, 200));
      final file = File('${dir.path}/$name');
      file.writeAsBytesSync(img.encodePng(image));
      return file.path;
    }

    testWidgets('两张照片同时显示、条带高按卡片比例', (tester) async {
      final dir = Directory.systemTemp.createTempSync('id_wallet_strip');
      addTearDown(() => dir.deleteSync(recursive: true));
      final photos = [
        DocumentPhoto(
          id: 'p1',
          documentId: 'b',
          path: makePng(dir, 400, 300, 'front.png'),
          label: '正面',
          createdAt: DateTime(2026, 1, 1),
        ),
        DocumentPhoto(
          id: 'p2',
          documentId: 'b',
          path: makePng(dir, 400, 300, 'back.png'),
          label: '反面',
          createdAt: DateTime(2026, 1, 1),
        ),
      ];
      final stripDocs = [
        fakeDoc('a', 'id_card'),
        fakeDoc('b', 'bank_card'),
        fakeDoc('c', 'passport'),
      ];
      await tester.pumpWidget(
        _Harness(
          docs: stripDocs,
          photosLoader: (_) async => photos,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      // 正反面标注同时可见（上一轮 76px 条带只露一张多一点）。
      expect(find.text('正面'), findsOneWidget);
      expect(find.text('反面'), findsOneWidget);
      // 条带高 = 每张宽 (400 − 玻璃内边距 32 − 间距 10) / 2 ÷ 卡片比例。
      final stripHeight = tester.getSize(find.byType(PageView)).height;
      expect(
        stripHeight,
        closeTo((400 - 32 - 10) / 2 / kId1CardAspectRatio, 1.0),
      );
    });

    testWidgets('安全码默认打码、点眼睛显示明文', (tester) async {
      final bankDoc = DocumentRecord(
        id: 'b',
        typeId: 'bank_card',
        label: '测试证件',
        fields: const {'security_code': '123'},
        createdAt: DateTime(2026, 1, 1),
        updatedAt: DateTime(2026, 1, 1),
      );
      await tester.pumpWidget(_Harness(docs: [bankDoc]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(find.text('•••'), findsOneWidget);
      expect(find.text('123'), findsNothing);
      await tester.tap(find.byIcon(Icons.visibility_outlined));
      await tester.pumpAndSettle();
      expect(find.text('123'), findsOneWidget);
      expect(find.text('•••'), findsNothing);
    });
  });
}

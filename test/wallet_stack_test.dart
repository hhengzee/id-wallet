import 'dart:io';
import 'dart:math' show max;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/screens/photo_crop_screen.dart';
import 'package:id_wallet/services/ocr/validators.dart';
import 'package:id_wallet/widgets/apple_design.dart';
import 'package:id_wallet/widgets/document_card.dart';
import 'package:id_wallet/widgets/photo_image.dart';
import 'package:id_wallet/widgets/wallet_stack.dart';
import 'package:image/image.dart' as img;

/// Luhn-valid test card number, generated at runtime (never a real number).
String _luhnValid16(String prefix15) {
  for (var d = 0; d <= 9; d++) {
    final candidate = '$prefix15$d';
    if (luhnCheck(candidate)) return candidate;
  }
  throw StateError('no Luhn check digit for $prefix15');
}

final _cmbCard = _luhnValid16('622588012345100');

/// WalletStack 测试：吸附计算（纯函数）与四种手势
/// （上下滑动切换、点卡展开、右滑删除确认、长按拖动排序）。
///
/// 背景：上一轮首页是 CustomScrollView 里的静态堆叠，没有跟手滑动；
/// 这一轮按用户给的两段 Apple Wallet 视频重做（静止态卡片几乎全露、
/// 间距约一整张卡高；展开态卡片置顶 + 信息面板 + 其余卡收到底部）。
///
/// 本轮（卡片一样大）：后方卡不再缩小/压暗，所有卡片始终同样大小；
/// 滑动切换时卡堆整体刚性平移、间距恒定（v1.0.26：间距呼吸已删，
/// 见 wallet_stack.dart 的 _carouselPitch 注释）。

// 卡片标题恒为类型名（第 3 条修订）：三张测试卡用不同类型区分定位。
DocumentRecord fakeDoc(
  String id,
  String typeId, {
  String number = '',
  Map<String, String> fields = const {},
}) => DocumentRecord(
  id: id,
  typeId: typeId,
  label: '测试证件',
  number: number,
  fields: fields,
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
              'household' => '户口本',
              'insurance' => '保险',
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

    test('橡皮筋区回弹速度按斜率衰减（第 6 条 v1.0.20）', () {
      // 堆顶下拉 300px、手指 2000px/s：橡皮筋前越过 5.36 张，
      // 视觉速度只有手指的约 0.035 倍——直接传手指速度会让弹簧
      // 从 -0.355 卡一头扎到 -1.1 卡再弹回来。
      expect(
        carouselReleaseVelocity(
          velocityPxPerSecond: 2000,
          peekHeight: 56,
          preRubberband: -5.36,
          maxIndex: 2,
        ),
        closeTo(-1.26, 0.1),
      );
      // 堆内正常甩动：没越界，不衰减。
      expect(
        carouselReleaseVelocity(
          velocityPxPerSecond: -2000,
          peekHeight: 56,
          preRubberband: 0.5,
          maxIndex: 2,
        ),
        closeTo(35.71, 0.1),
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

    /// 某张卡的标题行纵坐标（限定在卡片内）：面板标题与展开卡标题
    /// 是同一文本；收起时面板画在卡片之前（v1.0.24），
    /// find.text(label).first 会先命中面板标题，必须用 WalletCard 限定。
    /// 只在收起/展开中途量展开卡标题时用；平时用 topOf。
    double cardTitleTopOf(WidgetTester tester, String id, String label) {
      final card = find.byWidgetPredicate(
        (w) => w is WalletCard && w.doc.id == id,
      );
      return tester
          .getTopLeft(
            find.descendant(of: card, matching: find.text(label)).first,
          )
          .dy;
    }

    /// 某张卡的标题 Finder（限定在卡片内）：同 cardTitleTopOf，
    /// 手势起点要落在卡片标题上时用（收起时面板标题会抢 .first）。
    Finder cardTitle(String id, String label) => find.descendant(
      of: find.byWidgetPredicate((w) => w is WalletCard && w.doc.id == id),
      matching: find.text(label),
    );

    /// 某张卡的屏上顶边：
    /// 取 _positionedCard 的 Transform 子树里最外层 RepaintBoundary
    /// 的顶边——它在位移后的坐标系原点，等于卡片顶边。
    /// 不能直接量 Transform 本身：位移只作用于它的子树，量它自己
    /// 永远得 0；也不能用标题行：手指按着卡时标题会被 PressScale
    /// 往卡中心压约 2.4px。
    double cardTopOf(WidgetTester tester, String id) {
      final transform = find.byWidgetPredicate(
        (w) => w is Transform && w.key == ValueKey(id),
      );
      final boundary = find
          .descendant(of: transform, matching: find.byType(RepaintBoundary))
          .first;
      return tester.getTopLeft(boundary).dy;
    }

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

    testWidgets('滑动途中卡片间距不变、卡片仍一样大（v1.0.26）', (tester) async {
      await pumpStack(tester);
      final center = tester.getCenter(find.text('身份证').first);
      final gesture = await tester.startGesture(center);
      // 小步递增移动（模拟手指滑动），每次 pump。
      for (var i = 0; i < 5; i++) {
        await gesture.moveBy(const Offset(0, -20));
        await tester.pump(const Duration(milliseconds: 50));
      }
      // v1.0.26：间距恒为 peekHeight，不再途中拉开（拉开会让远处
      // 卡片的屏上位置对 s 非单调、滑动抖动）；卡片尺寸不变。
      // 用 cardTopOf 量：标题行会被按压缩放压约 2.4px。
      final gap = cardTopOf(tester, 'b') - cardTopOf(tester, 'a');
      expect(gap, closeTo(190, 2));
      expect(
        tester.getSize(find.byType(WalletCard).at(0)),
        tester.getSize(find.byType(WalletCard).at(1)),
      );
      await gesture.up();
      await tester.pumpAndSettle();
      // 吸附到位后间距仍是 190。
      final settledGap = cardTopOf(tester, 'b') - cardTopOf(tester, 'a');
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
      expect(find.text('删除后不会立即销毁，可在 30 天内在设置－最近删除中恢复。'), findsOneWidget);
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

    testWidgets('左滑操作区：隐藏按钮右侧、删除按钮左侧带卡片弧线', (tester) async {
      await pumpStack(tester);
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      // 隐藏按钮右侧（与删除相邻边）圆角 = 卡片圆角；删除按钮
      // 左侧（与隐藏相邻边）圆角 = 卡片圆角——接缝处才看得出
      // 弧线（只给隐藏右侧会被同色底色盖住）。取离文字最近的
      // ClipRRect 祖先（按钮自身那层，不是整片操作区的兜底层）。
      BorderRadius clipOf(String label) {
        final clip = tester.widget<ClipRRect>(
          find
              .ancestor(
                of: find.text(label),
                matching: find.byType(ClipRRect),
              )
              .first,
        );
        return clip.borderRadius.resolve(TextDirection.ltr);
      }

      final hide = clipOf('隐藏');
      expect(hide.topRight, Radius.circular(kWalletCardRadius));
      expect(hide.bottomRight, Radius.circular(kWalletCardRadius));
      final del = clipOf('删除');
      expect(del.topLeft, Radius.circular(kWalletCardRadius));
      expect(del.bottomLeft, Radius.circular(kWalletCardRadius));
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

    testWidgets('全览 peek 48：左滑中间卡，下方卡下移让位、隐藏/删除可点（第 2 条 v1.0.19）', (
      tester,
    ) async {
      DocumentRecord? hidden;
      await pumpStack(tester, onHide: (d) => hidden = d, peekHeight: 48);
      final beforeTop = topOf(tester, '护照');
      final swipedTopBefore = topOf(tester, '银行卡');
      await tester.timedDrag(
        find.text('银行卡').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      // 被滑的卡留在原位（不再提到一堆卡前面），下方卡整体下移让位：
      // 下移量 = 卡高 − 轮播间距 = 200 − 48 = 152。
      expect(topOf(tester, '银行卡'), closeTo(swipedTopBefore, 2));
      expect(topOf(tester, '护照'), closeTo(beforeTop + 152, 5));
      // 按钮必须可点中（不被下一张叠着的卡盖住）。
      expect(find.text('隐藏').hitTestable(), findsOneWidget);
      await tester.tap(find.text('隐藏'));
      await tester.pumpAndSettle();
      expect(hidden?.id, 'b');
    });

    testWidgets('展开态：左滑展开卡出现操作，点隐藏回调 onHide（第 3 条 v1.0.19）', (tester) async {
      DocumentRecord? hidden;
      await pumpStack(tester, onHide: (d) => hidden = d);
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      // 展开卡左滑：隐藏/删除出现（v1.0.18 第 5 条的禁用已删掉）。
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      expect(find.text('隐藏').hitTestable(), findsOneWidget);
      await tester.tap(find.text('隐藏'));
      await tester.pumpAndSettle();
      expect(hidden?.id, 'a');
      // 下方折叠卡（银行卡）在展开态左滑也出现操作。
      await tester.timedDrag(
        find.text('银行卡').first,
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
    });

    testWidgets('收起动画进行中：左滑仍出现操作（第 3 条 v1.0.19）', (tester) async {
      DocumentRecord? hidden;
      await pumpStack(tester, onHide: (d) => hidden = d);
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      // 再点一次开始收起：expandedDocId 立即变 null，但卡片视觉上仍展开。
      await tester.tap(find.text('身份证').first);
      await tester.pump(const Duration(milliseconds: 100));
      // 手势起点必须是卡片标题：收起时面板画在卡片之前（v1.0.24），
      // find.text('身份证').first 会先命中面板标题、拖动落到面板上。
      await tester.timedDrag(
        cardTitle('a', '身份证'),
        const Offset(-220, 0),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('隐藏'), findsOneWidget);
      expect(find.text('删除'), findsOneWidget);
      await tester.tap(find.text('隐藏'));
      await tester.pumpAndSettle();
      expect(hidden?.id, 'a');
      expect(find.text('复制信息'), findsNothing);
    });

    testWidgets('折叠态也显示副标题、展开后仍在同一行（第 4 条 v1.0.19）', (tester) async {
      final docsWithNumber = [
        fakeDoc('a', 'id_card'),
        DocumentRecord(
          id: 'b',
          typeId: 'bank_card',
          label: '测试证件',
          number: _cmbCard,
          createdAt: DateTime(2026, 1, 1),
          updatedAt: DateTime(2026, 1, 1),
        ),
        fakeDoc('c', 'passport'),
      ];
      await tester.pumpWidget(_Harness(docs: docsWithNumber));
      await tester.pumpAndSettle();
      // 折叠态：副标题（尾号）也显示，用来分辨不同的卡。
      expect(find.text('尾号${_cmbCard.substring(12)}'), findsOneWidget);
      // 点开银行卡：副标题仍在，大字后面、同一行。
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(find.text('尾号${_cmbCard.substring(12)}'), findsOneWidget);
      final titleTop = tester.getTopLeft(find.text('银行卡').first).dy;
      final titleBottom = tester.getBottomLeft(find.text('银行卡').first).dy;
      final subTop = tester.getTopLeft(find.text('尾号${_cmbCard.substring(12)}')).dy;
      final subBottom = tester.getBottomLeft(find.text('尾号${_cmbCard.substring(12)}')).dy;
      expect(subTop, greaterThan(titleTop));
      expect(subBottom, lessThan(titleBottom));
      // 再收起：副标题仍显示，折叠态不再只剩大字。
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(find.text('尾号${_cmbCard.substring(12)}'), findsOneWidget);
    });

    testWidgets('第 1 条：按压缩放在 RepaintBoundary 之外（卡片光栅可缓存）', (tester) async {
      await pumpStack(tester);
      final cardB = find.byWidgetPredicate(
        (w) => w is WalletCard && w.doc.id == 'b',
      );
      expect(cardB, findsOneWidget);
      // WalletCard 外有一层 RepaintBoundary（卡片内容独立缓存）。
      final boundary = find.ancestor(
        of: cardB,
        matching: find.byType(RepaintBoundary),
      );
      expect(boundary, findsWidgets);
      // 该 RepaintBoundary 在 PressScale 内部：PressScale 的 scale
      // Transform 在边界之外，按压缩放只变换缓存、不重录卡片。
      final pressScale = find.ancestor(
        of: boundary.first,
        matching: find.byType(PressScale),
      );
      expect(pressScale, findsWidgets);
    });

    testWidgets('第 1 条：展开面板照片按显示尺寸解码（cacheWidth）', (tester) async {
      final dir = Directory.systemTemp.createTempSync('id_wallet_cachew');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/big.png');
      final image = img.Image(width: 1600, height: 1200);
      img.fill(image, color: img.ColorRgb8(30, 60, 200));
      file.writeAsBytesSync(img.encodePng(image));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PhotoImage(path: file.path, cacheWidth: 537)),
        ),
      );
      await tester.pumpAndSettle();
      // cacheWidth 经 ResizeImage 传给解码器：按 537px 解码，不按原图解码。
      final imageWidget = tester.widget<Image>(find.byType(Image));
      final resizeImage = imageWidget.image as ResizeImage;
      expect(resizeImage.width, 537);
      // 不传 cacheWidth 时保持全分辨率（全屏查看器要缩放）。
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: PhotoImage(path: file.path)),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<Image>(find.byType(Image)).image, isA<FileImage>());
    });

    testWidgets('第 5 条：展开态上滑 28px 松手仍展开（拖动幅度收小）', (tester) async {
      await pumpStack(tester, peekHeight: 56);
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      // 从下方折叠区（面板底边以下，测试里约 y476）起手上滑 28px：
      // 进度 = (28/56) × 0.5 = 0.25 < 0.5，松手弹回、仍展开。
      await tester.timedDragFrom(
        const Offset(200, 550),
        const Offset(0, -28),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
    });

    testWidgets('第 5 条：展开态上滑 100px 松手只折叠、不前进（回到卡堆）', (tester) async {
      await pumpStack(tester, peekHeight: 56);
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      expect(topOf(tester, '身份证'), lessThan(topOf(tester, '银行卡')));
      // 从下方折叠区起手上滑 100px：前约 20px 被手势阈值吃掉，
      // 累计约 80px，进度 = (80/56) × 0.5 ≈ 0.71 ≥ 0.5，
      // 松手只折叠、不前进（2026-12-02 修法）：卡堆停在原位，
      // 回到卡堆视图，顶部仍是身份证。
      await tester.timedDragFrom(
        const Offset(200, 550),
        const Offset(0, -100),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsNothing);
      // 不前进：身份证仍在顶部，银行卡仍在它下方一格。
      expect(topOf(tester, '身份证'), closeTo(19, 3));
      expect(topOf(tester, '银行卡'), closeTo(75, 3));
    });

    /// 内层 Stack 里卡片的绘制顺序（Transform key 的 children 顺序，
    /// 先画的在下、后画的在上；面板 Transform 不计）。
    List<String> paintOrder(WidgetTester tester) {
      final stack = find.byWidgetPredicate(
        (w) =>
            w is Stack &&
            w.clipBehavior == Clip.none &&
            w.children.any(
              (c) => c is Transform && c.key == const ValueKey('a'),
            ),
      );
      final children = tester.widget<Stack>(stack.first).children;
      return [
        for (final c in children)
          if (c is Transform &&
              c.key is ValueKey<String> &&
              (c.key as ValueKey<String>).value != 'expanded-panel')
            (c.key as ValueKey<String>).value,
      ];
    }

    /// 某张卡的可见高度：被后画的卡盖住的部分不算。
    double visibleHeightOf(
      WidgetTester tester,
      String id,
      List<String> order,
    ) {
      final top = cardTopOf(tester, id);
      var bottom = top + 200;
      final idx = order.indexOf(id);
      if (idx < 0) return bottom - top;
      for (var i = idx + 1; i < order.length; i++) {
        final t = cardTopOf(tester, order[i]);
        if (t > top && t < bottom) bottom = t;
      }
      return bottom - top;
    }

    testWidgets('收起插卡 bug：展开非首卡后上滑再回落，展开卡不下冲（2026-12-07）', (tester) async {
      // 2026-12-07 录屏：展开建行卡后从下方卡堆上滑收起，手指中途回落，
      // 展开卡下冲约一整张卡高、盖住下方卡片。根因是 _onVerticalDragUpdate
      // 按累计位移 _dragDy 的符号切分支：上滑把 e 压下去后回落变正，
      // 切进下滑分支会把 e 瞬间重置回 1 再把展开卡往下推 _dragDy
      // （上限 200，只加在展开卡上）。修法：上滑分支起步后闩住整次
      // 拖动（_advanceLatched），回落只让进度回落、e 平滑回升，
      // _downController 保持 0。
      // 真机高度：视口设 800 高，infoHeight 340 不被夹住，
      // 折叠区从 552 起，折叠卡 a=564、c=612（与录屏同构）。
      await tester.binding.setSurfaceSize(const Size(800, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpStack(tester, peekHeight: 56);
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      // 展开态：银行卡在顶（0），身份证 564、护照 612 在下方折叠区。
      expect(cardTopOf(tester, 'b'), closeTo(0, 1));
      expect(cardTopOf(tester, 'a'), closeTo(564, 1));
      expect(cardTopOf(tester, 'c'), closeTo(612, 1));
      // 从折叠卡上起手：先上滑 150px（收起向槽位），再下滑 350px
      // （净 +200，手指回落到底）。全程量展开卡顶边：它最多到槽位
      // 56，绝不能冲到槽位之下（旧 bug 会冲到 200）。
      var maxB = 0.0;
      final gesture = await tester.startGesture(const Offset(200, 650));
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(0, -25));
        await tester.pump(const Duration(milliseconds: 16));
        maxB = max(maxB, cardTopOf(tester, 'b'));
      }
      for (var i = 0; i < 14; i++) {
        await gesture.moveBy(const Offset(0, 25));
        await tester.pump(const Duration(milliseconds: 16));
        maxB = max(maxB, cardTopOf(tester, 'b'));
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(maxB, lessThanOrEqualTo(58));
      // 手指回落到底、慢速松手：卡片回到展开态（用户改主意了），
      // 不收起、顺序不变。
      expect(find.text('复制信息'), findsOneWidget);
      expect(cardTopOf(tester, 'b'), closeTo(0, 1));
      expect(cardTopOf(tester, 'a'), closeTo(564, 1));
      expect(cardTopOf(tester, 'c'), closeTo(612, 1));
    });

    testWidgets('收起插卡 bug：上滑收起全程返回卡不盖在卡堆之上（2026-12-07）', (tester) async {
      // 2026-12-07 录屏 7d8d0155：展开一张银行卡后上滑收起，
      // 返回卡全程全高盖在卡堆上面——到槽位时仍全高 200、
      // 把槽位下方两张卡整个盖住、再往下那张标题拦腰切，
      // 松手一刻可见高度才一帧从 200 跳到 56，看着是“盖上去”
      // 不是“插进去”。根因是拖动收起时 expandedDocId 非空、
      // 绘制顺序走旧路把展开卡强制置顶；弹簧收起（v1.0.25）
      // 早已冻结为槽位顺序、拖动收起却没跟上。
      // 修法：上滑收起手势进行中（_advanceTarget /
      // _advanceCollapseOnly）也冻结为槽位顺序，与弹簧收起
      // 同一条规则。槽位顺序下，下方卡一边上升一边盖住返回卡
      // 的下半、可见高度从 200 连续收到 56，松手时顺序已是
      // 槽位顺序、没有一帧跳变。
      await tester.binding.setSurfaceSize(const Size(800, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await pumpStack(tester, peekHeight: 56);
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      // 展开态：银行卡在顶（0），身份证 564、护照 612 在下方折叠区。
      expect(cardTopOf(tester, 'b'), closeTo(0, 1));
      // 从折叠卡上起手上滑：3 步后 e 约 0.45，6 步后 e 到 0、
      // 手指仍按着。收起中途与收起到底、手指未松时，
      // 绘制顺序就已是槽位顺序（旧 bug 是 [a, c, b]、b 置顶）。
      final gesture = await tester.startGesture(const Offset(200, 650));
      for (var i = 0; i < 3; i++) {
        await gesture.moveBy(const Offset(0, -25));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(paintOrder(tester), ['a', 'b', 'c']);
      for (var i = 0; i < 3; i++) {
        await gesture.moveBy(const Offset(0, -25));
        await tester.pump(const Duration(milliseconds: 16));
      }
      // 手指未松、e 已到 0：b 已落到槽位 56，下方卡 c（槽位 112）
      // 已盖住 b 的下半——b 可见高度就是一个 peek（旧 bug 是 200，
      // c 整张被盖在 b 下面）；c 的标题在 b 底边之下、露着。
      expect(cardTopOf(tester, 'b'), closeTo(56, 1));
      expect(cardTopOf(tester, 'c'), closeTo(112, 1));
      expect(paintOrder(tester), ['a', 'b', 'c']);
      expect(visibleHeightOf(tester, 'b', paintOrder(tester)), closeTo(56, 2));
      // 松手：顺序与可见高度都不再变（旧 bug 在松手一刻
      // 可见高度从 200 跳到 56）。
      await gesture.up();
      await tester.pump(const Duration(milliseconds: 16));
      expect(paintOrder(tester), ['a', 'b', 'c']);
      expect(visibleHeightOf(tester, 'b', paintOrder(tester)), closeTo(56, 2));
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsNothing);
      expect(cardTopOf(tester, 'a'), closeTo(0, 1));
      expect(cardTopOf(tester, 'b'), closeTo(56, 1));
      expect(cardTopOf(tester, 'c'), closeTo(112, 1));
    });

    testWidgets('第 6 条：最后一张卡上滑也折叠回全览、停在原地', (tester) async {
      await pumpStack(tester, peekHeight: 56);
      // 先把轮播滑到最后一张（-200px 一划到顶，peek 56 下约 3.5 格、
      // 夹到最后一张），再点开它。
      await tester.timedDrag(
        find.text('身份证').first,
        const Offset(0, -200),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      // 轮播已到最后一张：护照在顶部，身份证被顶到顶部之上。
      expect(topOf(tester, '护照'), closeTo(19, 3));
      expect(topOf(tester, '身份证'), lessThan(0));
      await tester.tap(find.text('护照').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      // 最后一张上滑 100px（同上，阈值吃掉约 20px 后进度约 0.71）：
      // 折叠回全览，没有下一张可下移、停在原地（顶部仍是护照，不滚动）。
      await tester.timedDragFrom(
        const Offset(200, 550),
        const Offset(0, -100),
        const Duration(milliseconds: 300),
      );
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsNothing);
      // 停在原地：护照仍在顶部（轮播偏移没变），身份证仍在顶部之上。
      expect(topOf(tester, '护照'), closeTo(19, 3));
      expect(topOf(tester, '身份证'), lessThan(0));
    });

    testWidgets('收起动画：非首张卡从展开位连续滑回轮播位、不跳变（第 3 条）', (tester) async {
      await pumpStack(tester);
      await tester.tap(find.text('银行卡').first);
      await tester.pumpAndSettle();
      expect(topOf(tester, '银行卡'), closeTo(18, 2));
      // 再点一次收起：单弹簧（v1.0.22）——面板与卡片同一根弹簧、
      // 150ms 时卡片已经滑到半路（标题约 160），不是停在 18 等面板。
      await tester.tap(find.text('银行卡').first);
      for (var i = 0; i < 3; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      // 量卡片标题：收起时面板画在卡片之前（v1.0.24），
      // topOf 会先命中面板标题（约 335），不是卡片标题。
      final early = cardTitleTopOf(tester, 'b', '银行卡');
      expect(early, greaterThan(120));
      expect(early, lessThan(190));
      // 再过 100ms（共 250ms）：卡片在展开位（18）与
      // 轮播位（208）之间连续滑动，而不是瞬间跳回 208。
      for (var i = 0; i < 2; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }
      final mid = cardTitleTopOf(tester, 'b', '银行卡');
      expect(mid, greaterThan(170));
      expect(mid, lessThan(205));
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
      // 每张卡两个 RepaintBoundary：外层（_positionedCard，移动时只合成）
      // ＋内层（PressScale 内，v1.0.19 第 1 条，按压缩放只变换缓存）。
      expect(
        find.descendant(
          of: find.byType(WalletStack),
          matching: find.byType(RepaintBoundary),
        ),
        findsNWidgets(6),
      );
      // 卡片由 Transform 直接挂在 Stack 下（不是 Positioned top 驱动）；
      // Transform 的直接子节点是常驻的抬起阴影 Container（v1.0.29，
      // 见 _positionedCard“注意”），其子节点才是卡片 SizedBox。
      expect(
        find.descendant(
          of: find.byType(WalletStack),
          matching: find.byWidgetPredicate(
            (w) =>
                w is Transform &&
                w.child is Container &&
                (w.child as Container).child is SizedBox,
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

    testWidgets('长按排序落位：被拖卡整张跟落位弹簧收进槽位、缺口合拢、不跳变', (tester) async {
      // 根因（录屏 727d7746，v1.0.29）：v1.0.28 把被拖卡裁成 56px
      // 的“带子”拖动和落位——拖动中途只有条子在滑、卡身留在原地，
      // 看着像卡被撕成两截，用户说不对、要整张卡。修法：被拖卡全
      // 程 200 高、不裁剪（带阴影抬起），卡堆在落点张开一个整卡
      // 高的缺口跟着它走；松手后整卡弹簧落进缺口、缺口再合拢，
      // 邻卡标题全程不被拦腰切。几何与真实首页一致（peekHeight 56）。
      List<String>? reordered;
      await pumpStack(
        tester,
        onReorder: (ids) => reordered = ids,
        peekHeight: 56,
      );

      /// 抬起阴影的透明度（0 = 无阴影/不在拖动中）。阴影 Container
      /// 常驻（见 _positionedCard“注意”），key 按卡片区分。
      double shadowAlpha() {
        final shadow = find.byKey(const ValueKey('reorder-lift-shadow-a'));
        if (shadow.evaluate().isEmpty) return 0;
        final container = tester.widget<Container>(shadow);
        final decoration = container.decoration as BoxDecoration?;
        final boxShadow = decoration?.boxShadow;
        if (boxShadow == null || boxShadow.isEmpty) return 0;
        return boxShadow.first.color.a;
      }

      // 小步跟手往下拖 80px：跨过 28px 中线换到 1 号槽（槽顶 56）。
      final center = tester.getCenter(find.text('身份证').first);
      final gesture = await tester.startGesture(center);
      await tester.pump(const Duration(milliseconds: 600));
      for (var i = 0; i < 10; i++) {
        await gesture.moveBy(const Offset(0, 8));
        await tester.pump(const Duration(milliseconds: 16));
      }
      // 拖动跟手：卡顶基本在手指位置。
      expect(cardTopOf(tester, 'a'), closeTo(80, 6));
      // 拖动中被拖卡是整张（200 高、不裁剪），且带抬起阴影
      // （缺口已张开、阴影最重，透明度约 0.30）。
      expect(shadowAlpha(), closeTo(0.30, 0.05));
      await gesture.up();

      // 落位弹簧 + 缺口合拢逐帧：可见底边 V = min(被拖卡底边,
      // 下一张卡顶)——落位时被拖卡浮在最上层、V 是卡底；合拢时
      // 下一张卡上滑盖住卡身、V 是它的顶边；两段在切换点连续。
      // 注意：ClipRect 结构常驻（v1.0.28，见 _positionedCard“注意”），
      // 裁剪高度恒为全高、不再裁被拖卡；落位/合拢是否结束只看
      // onReorder 有没有回调。
      double? prevV;
      var maxJump = 0.0;
      for (var i = 0; i < 200 && reordered == null; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        final topA = cardTopOf(tester, 'a');
        final topC = cardTopOf(tester, 'c');
        final v = topA + 200 < topC ? topA + 200 : topC;
        if (prevV != null) {
          final d = (v - prevV).abs();
          if (d > maxJump) maxJump = d;
        }
        prevV = v;
      }
      expect(reordered, ['b', 'a', 'c']);
      // 可见底边全程连续：单帧最大变化远小于修复前的一帧 144px。
      expect(maxJump, lessThan(40));
      await tester.pumpAndSettle();
      expect(cardTopOf(tester, 'a'), closeTo(56, 2));
      expect(cardTopOf(tester, 'c'), closeTo(112, 2));
      // 落位结束：阴影已随缺口合拢淡掉。
      expect(shadowAlpha(), 0);
    });

    testWidgets('返回不晃：点查看详情时横滑残留瞬间归零，pop 时卡片不横移', (tester) async {
      await pumpStack(tester, peekHeight: 56);
      await tester.tap(find.text('身份证').first);
      await tester.pumpAndSettle();
      expect(find.text('复制信息'), findsOneWidget);
      final cardFinder = find.byWidgetPredicate(
        (w) => w is WalletCard && w.doc.id == 'a',
      );
      // 量卡片中心 x：横滑位移（Transform）会动中心，按压缩放
      // （PressScale 绕中心缩放）不影响中心——左缘会被按压
      // 回弹干扰，不能用来量横滑。
      final atRestCx = tester.getCenter(cardFinder).dx;
      // 在展开卡上右滑 120px（橡皮筋，位移为正）：卡片被顶向右。
      // 分步拖 + pump（既有左滑测试同款写法）：单步大跳在测试里
      // 赢不了手势竞技场、卡片根本不动。
      final center = tester.getCenter(find.text('身份证').first);
      final gesture = await tester.startGesture(center);
      for (var i = 0; i < 6; i++) {
        await gesture.moveBy(const Offset(20, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(
        tester.getCenter(cardFinder).dx,
        greaterThan(atRestCx + 10),
        reason: '右滑后卡片应被顶向右',
      );
      await gesture.up();
      // 点查看详情：残留瞬间归零（不等弹簧跑完），否则残留会带进
      // 详情页、返回时在视差回位上叠加一段横向回弹，卡片晃一下。
      await tester.tap(find.text('查看详情'));
      await tester.pump();
      expect(tester.getCenter(cardFinder).dx, closeTo(atRestCx, 1));
      // 推一个详情页、立刻返回：pop 全程卡片横向不动。
      // 时间线故意收紧（推入只跑 50ms 就返回）：不修时回弹弹簧
      // 还没跑完，卡片会在 pop 里向左滑回原位、晃一下。
      final homeCtx = tester.element(find.text('身份证').first);
      Navigator.of(homeCtx).push(
        ApplePageRoute(
          builder: (_) => const Scaffold(
            body: Center(child: Text('detail-body')),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      Navigator.of(homeCtx).pop();
      await tester.pump();
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 16));
        expect(
          tester.getCenter(cardFinder).dx,
          closeTo(atRestCx, 2),
          reason: 'pop 第 $i 帧卡片横移',
        );
      }
      await tester.pumpAndSettle();
      expect(find.text('detail-body'), findsNothing);
    });

    group('v1.0.20 面板不透光 / 插入 / 回弹', () {
      /// 展开面板的 ClipRect（面板内容的上级裁剪框）。
      Finder panelClip(WidgetTester tester) =>
          find.ancestor(of: find.text('复制信息'), matching: find.byType(ClipRect));

      testWidgets('第 1 条：展开中途面板不透光、从卡片下方滑出揭示', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        // 展开弹簧跑 6 帧（约 96ms）：e ≈ 0.5。
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        // 面板全程不透光：展开动画里卡堆子树没有任何 Opacity。
        expect(
          find.descendant(
            of: find.byType(WalletStack),
            matching: find.byType(Opacity),
          ),
          findsNothing,
        );
        // 面板由 ClipRect 从卡片下方滑出揭示：顶边贴着展开卡底边
        // （卡顶 + 卡高 200 + 间距 12；展开中途卡顶约 28、面板顶约 240），
        // 高度约为全高（测试面 600 高时 infoHeight 被压到 264）的一半。
        // v1.0.23：面板顶边锚到展开卡当前动画位置，不再是写死的 212。
        // 卡顶用 cardTopOf 量（Transform 位移）：展开刚点下时按压缩放
        // 还没回弹，标题行会被往卡中心压约 2px，不能用 topOf。
        final clip = panelClip(tester);
        expect(clip, findsOneWidget);
        expect(
          tester.getTopLeft(clip).dy,
          closeTo(cardTopOf(tester, 'b') + 200 + 12, 2),
        );
        final height = tester.getSize(clip).height;
        expect(height, greaterThan(80));
        expect(height, lessThan(220));
        await tester.pumpAndSettle();
        expect(tester.getSize(panelClip(tester)).height, closeTo(264, 2));
        expect(find.text('复制信息'), findsOneWidget);
      });

      testWidgets('v1.0.22：收起是单弹簧连续动作——面板与卡片同帧都在动', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        await tester.pumpAndSettle();
        // 展开态：面板全高 264，银行卡顶 18；面板下第一张折叠卡
        // （身份证）顶 488（标题 506）。
        expect(tester.getSize(panelClip(tester)).height, closeTo(264, 2));
        expect(topOf(tester, '银行卡'), closeTo(18, 2));
        expect(topOf(tester, '身份证'), closeTo(506, 2));
        // 点收起：收起弹簧临界阻尼、response 0.35；每 16ms 采一帧。
        await tester.tap(find.text('银行卡').first);
        final panelHeights = <double>[];
        final panelTops = <double>[];
        final idTops = <double>[];
        for (var i = 0; i < 18; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          panelHeights.add(tester.getSize(panelClip(tester)).height);
          panelTops.add(tester.getTopLeft(panelClip(tester)).dy);
          idTops.add(topOf(tester, '身份证'));
        }
        // (1) 重叠：约 96ms 时面板已收掉一半左右（80..180），
        // 身份证已经上滑了 100px 以上（标题 < 406）——
        // 两段式这时卡片还停在 506、一动不动。
        expect(panelHeights[5], greaterThan(80));
        expect(panelHeights[5], lessThan(180));
        expect(idTops[5], lessThan(406));
        // (2) 表观速度匹配：同帧里面板底边速度与卡片速度之比
        // 应接近行程比 488/264 ≈ 1.85（允差 1.2..2.2）；且至少
        // 5 帧两者速度都 > 300px/s（两段式里没有一帧同时满足）。
        var overlapFrames = 0;
        for (var i = 1; i < panelHeights.length; i++) {
          final panelV = (panelHeights[i - 1] - panelHeights[i]) / 0.016;
          final cardV = (idTops[i - 1] - idTops[i]) / 0.016;
          if (panelV > 300 && cardV > 300) {
            overlapFrames++;
            expect(cardV / panelV, greaterThan(1.2));
            expect(cardV / panelV, lessThan(2.2));
          }
        }
        expect(overlapFrames, greaterThanOrEqualTo(5));
        // (3) 无换手空带：面板底边（面板顶 + 高）与身份证顶边
        // （标题 − 18）的间隙单调增大，帧间回落不超过 4px——
        // 两段式里它先掉 264px 再涨回来。
        // v1.0.23：面板顶边不再是写死的 212，改用实测的面板顶。
        for (var i = 1; i < panelHeights.length; i++) {
          final prevGap =
              panelTops[i - 1] + panelHeights[i - 1] - (idTops[i - 1] - 18);
          final gap = panelTops[i] + panelHeights[i] - (idTops[i] - 18);
          expect(gap, greaterThan(prevGap - 4));
        }
        await tester.pumpAndSettle();
        expect(topOf(tester, '银行卡'), closeTo(74, 2));
        expect(find.text('复制信息'), findsNothing);
      });

      testWidgets('第 1 条 v1.0.21：收起时卡片插进槽位——重叠处点到下面的卡', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        await tester.pumpAndSettle();
        await tester.tap(find.text('银行卡').first);
        // 收起弹簧跑 20 帧（约 320ms，e≈0.02）：面板已基本收完，
        // 收起卡（银行卡）顶边约 55、下边约 255，下面的护照顶边
        // 约 121——两张卡在 121..255 重叠，点 (200, 230) 应点中护照
        // （新顺序：护照盖在银行卡下面边缘之上）；旧顺序（收起卡
        // 一直置顶）会点中银行卡、重新展开它。
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        await tester.tapAt(const Offset(200, 230));
        await tester.pumpAndSettle();
        // 点中的是护照（它展开到顶部）；银行卡是展开布局里
        // 第一张折叠卡（k=1），收到面板下方 536 处。
        expect(topOf(tester, '护照'), closeTo(18, 2));
        expect(topOf(tester, '银行卡'), closeTo(555, 3));
      });

      testWidgets('第 6 条：快速下拉松手回弹不猛冲', (tester) async {
        await pumpStack(tester, peekHeight: 56, topOffset: 72);
        // 从顶部卡向下快拖 300px（约 100ms，速度约 3000px/s）：
        // 橡皮筋把偏移压到约 -0.75 张，松手回弹不得冲得更深。
        await tester.timedDragFrom(
          const Offset(200, 90),
          const Offset(0, 300),
          const Duration(milliseconds: 100),
        );
        double minTop = double.infinity;
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final t = topOf(tester, '身份证');
          if (t < minTop) minTop = t;
        }
        // 修好后最低点约 42（只比拖动位置深约 0.1 张）；
        // 旧代码把手指原速传给弹簧，最低点约 -117（冲出屏外）。
        expect(minTop, greaterThan(0));
        await tester.pumpAndSettle();
        expect(topOf(tester, '身份证'), closeTo(90, 2));
      });

      testWidgets('第 6 条：下滑收起松手后卡片先顺着手指继续往下', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        await tester.pumpAndSettle();
        // 从展开卡上向下快拖 150px（约 75ms，速度约 2000px/s）。
        await tester.timedDragFrom(
          const Offset(200, 100),
          const Offset(0, 150),
          const Duration(milliseconds: 75),
        );
        final atRelease = topOf(tester, '银行卡');
        // 松手时卡片已被往下拉了一截（手势阈值吃掉一部分，实测约 133）。
        expect(atRelease, greaterThan(100));
        // 松手后 16ms：卡片仍顺着手指往下（top 增大），
        // 不是立刻回弹——回弹初速度继承了松手速度。
        await tester.pump(const Duration(milliseconds: 16));
        expect(topOf(tester, '银行卡'), greaterThan(atRelease));
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsNothing);
        expect(topOf(tester, '银行卡'), closeTo(74, 2));
      });

      testWidgets('第 6 条：上滑只折叠松手后面板加速缩小', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('身份证').first);
        await tester.pumpAndSettle();
        // 从下方折叠区快上滑 100px（约 50ms，速度约 2000px/s）：
        // 阈值吃掉约 20px 后进度约 0.71，松手完成只折叠（不前进）。
        await tester.timedDragFrom(
          const Offset(200, 550),
          const Offset(0, -100),
          const Duration(milliseconds: 50),
        );
        // 松手后 16ms：展开进度因继承的速度已冲到约 0.16，
        // 面板揭示高度约 87，远小于从静止起步时的约 155。
        await tester.pump(const Duration(milliseconds: 16));
        expect(tester.getSize(panelClip(tester)).height, lessThan(110));
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsNothing);
        expect(topOf(tester, '身份证'), closeTo(19, 3));
        expect(topOf(tester, '银行卡'), closeTo(75, 3));
      });
    });

    group('v1.0.22 收起单弹簧 / 速度限幅 / 左滑回弹', () {
      /// 弹簧模拟在 tMax 秒内的最小/最大值（步长 1ms，测超调/下扎用）。
      double minX(SpringSimulation sim, [double tMax = 2.0]) {
        var m = double.infinity;
        for (var t = 0.0; t <= tMax; t += 0.001) {
          final x = sim.x(t);
          if (x < m) m = x;
        }
        return m;
      }

      double maxX(SpringSimulation sim, [double tMax = 2.0]) {
        var m = double.negativeInfinity;
        for (var t = 0.0; t <= tMax; t += 0.001) {
          final x = sim.x(t);
          if (x > m) m = x;
        }
        return m;
      }

      test('第 2 条：松手速度限幅到 2.7（张/秒或 e/秒），方向保留', () {
        expect(clampSpringVelocity(17.9), 2.7);
        expect(clampSpringVelocity(-44.6), -2.7);
        expect(clampSpringVelocity(1.5), 1.5);
        expect(clampSpringVelocity(-1.5), -1.5);
        expect(clampSpringVelocity(0), 0);
      });

      test('第 2 条：弹簧仿真——限幅后快甩超调 ≤ 0.02 张', () {
        // 上滑前进：从 s=0.9 到 1.0，2000px/s 甩（v=17.9）。
        final unclamped = appleSpring(
          from: 0.9,
          to: 1.0,
          dampingRatio: 0.8,
          response: 0.35,
          velocity: 17.9,
        );
        expect(maxX(unclamped), greaterThan(1.3));
        final clamped = appleSpring(
          from: 0.9,
          to: 1.0,
          dampingRatio: 0.8,
          response: 0.35,
          velocity: clampSpringVelocity(17.9),
        );
        expect(maxX(clamped), lessThan(1.02));
        // 边界回弹：从 -0.14 以 -18.3 起步（短距离快拉后的松手）。
        final unclampedEdge = appleSpring(
          from: -0.14,
          to: 0.0,
          dampingRatio: 0.8,
          response: 0.35,
          velocity: -18.3,
        );
        expect(minX(unclampedEdge), lessThan(-0.5));
        final clampedEdge = appleSpring(
          from: -0.14,
          to: 0.0,
          dampingRatio: 0.8,
          response: 0.35,
          velocity: clampSpringVelocity(-18.3),
        );
        // 限幅后只比松手位深约 0.04 张（实测 -0.177），不是半张。
        expect(minX(clampedEdge), greaterThan(-0.20));
      });

      testWidgets('第 2 条：上滑只折叠快甩不冲过头——下方卡顶不越过落位', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('身份证').first);
        await tester.pumpAndSettle();
        // 从下方折叠区快上滑 100px（约 50ms，速度约 2000px/s）：
        // 只折叠不前进，下方银行卡随面板收起升回落位（标题 75）。
        await tester.timedDragFrom(
          const Offset(200, 550),
          const Offset(0, -100),
          const Duration(milliseconds: 50),
        );
        // 落位弹簧跑 30 帧：银行卡升回 75 附近，超调不得让它冲过
        // 落位太多（旧前进逻辑里不限幅时下一张卡会冲到屏顶之上）。
        double minTop = double.infinity;
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final t = topOf(tester, '银行卡');
          if (t < minTop) minTop = t;
        }
        // 限幅后最低约 73；落位 75，允约 9px 超调（与旧版同阈）。
        expect(minTop, greaterThan(66));
        await tester.pumpAndSettle();
        expect(topOf(tester, '身份证'), closeTo(19, 3));
        expect(topOf(tester, '银行卡'), closeTo(75, 3));
      });

      testWidgets('第 2 条：轮播到下一张后紧接快速下拉，落位一次到位', (tester) async {
        await pumpStack(tester, peekHeight: 56, topOffset: 72);
        // 轮播上滑到下一张（银行卡到顶；展开态上滑不再前进，
        // 到下一张改走轮播上滑）。60px/500ms：投影约 0.96 张，
        // 吸附到 1（70px/300ms 会冲到 1.66 张、取整到 2）。
        await tester.timedDragFrom(
          const Offset(200, 400),
          const Offset(0, -60),
          const Duration(milliseconds: 500),
        );
        await tester.pumpAndSettle();
        expect(topOf(tester, '银行卡'), closeTo(90, 3));
        // 紧接着从顶部卡快速下拉 70px（约 50ms）：只越过边界一点、
        // 橡皮筋衰减不够，正是旧代码扎得最深的情形。
        await tester.timedDragFrom(
          const Offset(200, 100),
          const Offset(0, 70),
          const Duration(milliseconds: 50),
        );
        double maxTop = topOf(tester, '银行卡');
        for (var i = 0; i < 30; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          final t = topOf(tester, '银行卡');
          if (t > maxTop) maxTop = t;
        }
        await tester.pumpAndSettle();
        // 回弹只比落位深约 0.02 张（约 1px），不是多冲半张再弹回。
        // v1.0.26：量“冲过落位的深度”（maxTop - 落位顶边），不用
        // “比松手位深”（maxTop - atRelease）——松手位到落位之间
        // 还有一段合法的回位行程（这里约 9px）；旧 pitch 下松手位
        // 恰好离落位近、阈值 8 才够，间距恒定后松手位变了，
        // 旧量法会把合法回位也算成多冲。实测新旧两版冲过落位
        // 都只有约 0.5px，弹簧行为本身没变。
        expect(maxTop - topOf(tester, '银行卡'), lessThan(2));
        // 一次到位：回到第一张在顶，不多滚一格、不少一格。
        expect(topOf(tester, '身份证'), closeTo(90, 2));
        expect(topOf(tester, '银行卡'), closeTo(146, 2));
      });

      testWidgets('第 4 条：左滑没过阈值，回弹先顺着手指、再慢慢回来', (tester) async {
        await pumpStack(tester);
        final atRest = tester.getTopLeft(find.text('身份证').first).dx;
        expect(atRest, closeTo(21, 1));
        // 手动分步左拖（timedDrag 短距离左滑在测试里赢不了手势竞技场、
        // 卡片根本不动——只剩 PressScale 按压的假象；分步拖 + pump
        // 是既有竖滑测试同款写法）：4 步 × -20px，共 -80px，
        // 没过 110 阈值，松手速度约 1250px/s（跟踪器拟合后约 -150）。
        final center = tester.getCenter(find.text('身份证').first);
        final gesture = await tester.startGesture(center);
        for (var i = 0; i < 4; i++) {
          await gesture.moveBy(const Offset(-20, 0));
          await tester.pump(const Duration(milliseconds: 16));
        }
        final atRelease = tester.getTopLeft(find.text('身份证').first).dx;
        expect(atRelease, lessThan(0));
        await gesture.up();
        // 松手后 100ms：卡片仍明显在左（dx < -10）——
        // 旧做法（_swipeDocId 立刻置空）松手瞬间就跳回 21；
        // 即使只把响应放慢到 0.3、无速度，这时也已回到约 -3。
        // 回得慢 = 响应 0.45 的欠阻尼弹簧 + 继承的松手速度在拖着它。
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.getTopLeft(find.text('身份证').first).dx, lessThan(-10));
        // 150ms 时仍未回到原位（旧 0.3 弹簧这时约 14）。
        await tester.pump(const Duration(milliseconds: 50));
        expect(tester.getTopLeft(find.text('身份证').first).dx, lessThan(10));
        await tester.pumpAndSettle();
        expect(tester.getTopLeft(find.text('身份证').first).dx, closeTo(21, 1));
        expect(find.text('隐藏'), findsNothing);
        expect(find.text('删除'), findsNothing);
      });

      testWidgets('第 3 条：topOffset=84，第一张卡顶在 84', (tester) async {
        await pumpStack(tester, topOffset: 84);
        expect(topOf(tester, '身份证'), closeTo(84 + 18, 2));
        expect(topOf(tester, '银行卡'), closeTo(84 + 190 + 18, 2));
      });
    });

    group('v1.0.23 面板贴着卡片收起', () {
      /// 展开面板的 ClipRect（面板内容的上级裁剪框）。
      Finder panelClip(WidgetTester tester) =>
          find.ancestor(of: find.text('复制信息'), matching: find.byType(ClipRect));

      /// 面板顶边应贴着展开卡底边：卡顶 + 卡高 200 + 间距 12。
      /// 卡顶用 cardTopOf 量（Transform 位移）：手指按着卡时标题行
      /// 会被 PressScale 往卡中心压约 2.4px，不能用 topOf。
      void expectPanelAttached(WidgetTester tester) {
        expect(
          tester.getTopLeft(panelClip(tester)).dy,
          closeTo(cardTopOf(tester, 'b') + 200 + 12, 2),
        );
      }

      testWidgets('点按收起：收起中途面板顶边贴着展开卡底边、不分离', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        await tester.pumpAndSettle();
        // 展开态：面板顶 = 卡顶 0 + 卡高 200 + 间距 12 = 212。
        expect(tester.getTopLeft(panelClip(tester)).dy, closeTo(212, 2));
        // 点收起：弹簧跑 6 帧（约 96ms，e≈0.5），每帧都断言
        // 面板顶边 == 展开卡底边 + 间距。
        // 旧实现这里面板顶边钉死在 212、卡片滑走后两者分开，
        // 面板独自留在卡堆中间（v1.0.22 用户录屏反馈）。
        await tester.tap(find.text('银行卡').first);
        for (var i = 0; i < 6; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          expectPanelAttached(tester);
        }
        await tester.pumpAndSettle();
        // e→0：面板消失、卡片回到轮播槽位（标题 74 = 卡顶 56 + 18）。
        expect(find.text('复制信息'), findsNothing);
        expect(topOf(tester, '银行卡'), closeTo(74, 2));
      });

      testWidgets('下滑拖动收起：面板跟着卡片往下走、不分离', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        await tester.pumpAndSettle();
        // 从展开卡标题处向下拖 80px（跟手，e 仍是 1）：卡顶 0→80，
        // 面板顶 = 卡顶 + 200 + 12，下滑位移只计一次。
        // 旧实现这里也贴着（面板 offset 里本来就有 _downController），
        // 这条测试是防回退：锚定改法不能把拖动路径算重。
        final center = tester.getCenter(find.text('银行卡').first);
        final gesture = await tester.startGesture(center);
        for (var i = 0; i < 4; i++) {
          await gesture.moveBy(const Offset(0, 20));
          await tester.pump(const Duration(milliseconds: 50));
          expectPanelAttached(tester);
        }
        await gesture.up();
        await tester.pumpAndSettle();
        // 拖得不够远：松手弹回展开态。
        expect(tester.getTopLeft(panelClip(tester)).dy, closeTo(212, 2));
        expect(topOf(tester, '银行卡'), closeTo(18, 2));
      });
    });

    group('v1.0.23 右滑取消不跳变', () {
      testWidgets('操作区打开后右滑取消：下方卡片连续回落、不一帧弹回', (tester) async {
        await pumpStack(tester, peekHeight: 48);
        // 先左滑打开银行卡的操作区：护照被顶下去 152（200 − 48）。
        final beforeTop = topOf(tester, '护照');
        await tester.timedDrag(
          find.text('银行卡').first,
          const Offset(-220, 0),
          const Duration(milliseconds: 300),
        );
        await tester.pumpAndSettle();
        expect(find.text('隐藏'), findsOneWidget);
        expect(topOf(tester, '护照'), closeTo(beforeTop + 152, 5));
        // 在同一张卡上起横向拖动、向右拖 80px（分 4 步、每步 20px）：
        // 卡片从已打开的 −160 处接着走，下方护照的让位量连续减小。
        // 旧实现在拖动开始时把控制器清零，第一步后让位量就已是 0、
        // 卡片 dx 也从 0 起（v1.0.22 录屏：下方卡片一帧弹上去约 130px）。
        // 手势用手动 startGesture + 分步 moveBy：timedDrag 水平短拖
        // 赢不了手势竞技场（旧教训）。
        final cardB = find.byWidgetPredicate(
          (w) => w is WalletCard && w.doc.id == 'b',
        );
        final start = tester.getTopLeft(cardB) + const Offset(350, 100);
        final gesture = await tester.startGesture(start);
        var prevDisplacement = 152.0;
        for (var i = 0; i < 4; i++) {
          await gesture.moveBy(const Offset(20, 0));
          await tester.pump(const Duration(milliseconds: 50));
          final displacement = topOf(tester, '护照') - beforeTop;
          // 连续减小、且中途仍 > 0（没一帧归零）。
          // 第一步可能被触摸 slop 吃掉、位移为 0（实测 step 0 仍是 152），
          // 从第二步起严格递减。
          if (i > 0) {
            expect(displacement, lessThan(prevDisplacement));
          }
          expect(displacement, greaterThan(0));
          prevDisplacement = displacement;
        }
        // 拖满 4 步（名义 80px，第一步约 14px 被触摸 slop 吃掉，
        // 实效约 66px；按压缩放还会让量到的左缘再偏几 px）：
        // 卡片明显右移、但远没回到 0；让位量仍在中段（约 76..95），
        // 没归零。用区间不断言死值，slop 与按压都会抖。
        final cardDx = tester.getTopLeft(cardB).dx;
        expect(cardDx, greaterThan(-130));
        expect(cardDx, lessThan(-50));
        final releaseDisplacement = topOf(tester, '护照') - beforeTop;
        expect(releaseDisplacement, greaterThan(60));
        expect(releaseDisplacement, lessThan(110));
        await gesture.up();
        // 松手后弹簧平滑收起：第一帧是 ticker 的预热帧（elapsed 为 0，
        // 值不动），所以要再 pump 一帧才看到弹簧走——实测 up 后 16ms
        // 位移仍是 95、50ms 才到 86.7。两帧后应在半途：比松手时小、
        // 但没一帧归零；落位后让位量归零、操作区收起。
        await tester.pump(const Duration(milliseconds: 50));
        await tester.pump(const Duration(milliseconds: 50));
        final midDisplacement = topOf(tester, '护照') - beforeTop;
        expect(midDisplacement, greaterThan(0));
        expect(midDisplacement, lessThan(releaseDisplacement));
        await tester.pumpAndSettle();
        expect(topOf(tester, '护照'), closeTo(beforeTop, 2));
        expect(find.text('隐藏'), findsNothing);
      });
    });

    group('v1.0.24 面板沉进卡堆', () {
      /// 展开面板的 ClipRect（面板内容的上级裁剪框）。
      Finder panelClip(WidgetTester tester) =>
          find.ancestor(of: find.text('复制信息'), matching: find.byType(ClipRect));

      /// 外层 Stack（Clip.none）的孩子列表：卡片 Transform 与面板 Transform。
      List<Widget> stackChildren(WidgetTester tester) {
        final stack = tester.widget<Stack>(
          find.descendant(
            of: find.byType(WalletStack),
            matching: find.byWidgetPredicate(
              (w) => w is Stack && w.clipBehavior == Clip.none,
            ),
          ),
        );
        return stack.children;
      }

      /// 面板在 Stack 孩子中的位置；-1 表示面板不在树里。
      int panelIndex(WidgetTester tester) =>
          stackChildren(tester)
              .indexWhere((w) => w.key == const ValueKey('expanded-panel'));

      /// 面板在所有卡片之下（收起态应有）：面板是 Stack 的第一个孩子。
      void expectPanelUnderCards(WidgetTester tester) {
        final children = stackChildren(tester);
        final panel = panelIndex(tester);
        expect(panel, greaterThanOrEqualTo(0), reason: '面板应在树里');
        expect(panel, 0, reason: '收起时面板应画在所有卡片之下');
        for (final id in ['a', 'b', 'c']) {
          final card = children.indexWhere((w) => w.key == ValueKey(id));
          expect(card, greaterThan(panel));
        }
      }

      /// 面板在所有卡片之上（打开态应有）：面板是 Stack 的最后一个孩子。
      void expectPanelOverCards(WidgetTester tester) {
        final children = stackChildren(tester);
        final panel = panelIndex(tester);
        expect(panel, greaterThanOrEqualTo(0), reason: '面板应在树里');
        expect(panel, children.length - 1, reason: '打开时面板应在最上层');
      }

      /// 面板顶边贴着展开卡底边（v1.0.23 的锚定，收起全程保持）。
      void expectPanelAttached(WidgetTester tester) {
        expect(
          tester.getTopLeft(panelClip(tester)).dy,
          closeTo(cardTopOf(tester, 'b') + 200 + 12, 2),
        );
      }

      /// 当前帧里落在面板矩形内的非展开卡标题：它们必须仍可点中
      /// （面板沉在卡片之下，不盖住它们）。返回命中的标题个数。
      int expectCoveredTitlesHitTestable(WidgetTester tester) {
        final clip = panelClip(tester);
        final top = tester.getTopLeft(clip).dy;
        final bottom = top + tester.getSize(clip).height;
        var count = 0;
        for (final label in ['身份证', '护照']) {
          final center = tester.getCenter(find.text(label).first);
          if (center.dy > top + 2 && center.dy < bottom - 2) {
            count++;
            expect(
              find.text(label).hitTestable(),
              findsOneWidget,
              reason: '$label 的标题落在面板矩形内，应可点中（面板不得盖住它）',
            );
          }
        }
        return count;
      }

      /// 从收起开始后逐帧检查（14 帧 × 16ms）：每帧断言面板在卡片
      /// 之下、顶边贴着展开卡；面板半高（135..180，e≈0.5..0.7，
      /// 面板指针已激活、e>0.5）的帧里，落在面板矩形内的卡片标题
      /// 必须可点中。返回这样的帧数（调用方要求 ≥1，保证检查
      /// 不是空转——半高帧每帧约 22px、窗口 45px，至少采到两帧）。
      Future<int> checkCollapseFrames(WidgetTester tester) async {
        var discriminatingFrames = 0;
        for (var i = 0; i < 14; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          // 面板已消失（e→0）就停：后面的帧没有面板可查。
          if (find.text('复制信息').evaluate().isEmpty) break;
          final height = tester.getSize(panelClip(tester)).height;
          expectPanelUnderCards(tester);
          expectPanelAttached(tester);
          if (height >= 135 && height <= 180) {
            final covered = expectCoveredTitlesHitTestable(tester);
            if (covered > 0) discriminatingFrames++;
          }
        }
        return discriminatingFrames;
      }

      testWidgets('点按收起中途：面板沉在卡片之下、不盖住任何卡片', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsOneWidget);
        // 展开态：面板在最上。
        expectPanelOverCards(tester);
        // 点收起：v1.0.23 用户录屏 f_055 就是这一帧——白面板只剩顶栏
        // 横在卡堆中间，盖住上下两张卡的标题。现在面板应沉在卡片之下。
        await tester.tap(find.text('银行卡').first);
        final discriminatingFrames = await checkCollapseFrames(tester);
        expect(
          discriminatingFrames,
          greaterThan(0),
          reason: '收起中途应至少有一帧卡片标题落在面板矩形内并可点中',
        );
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsNothing);
        expect(topOf(tester, '银行卡'), closeTo(74, 2));
      });

      testWidgets('下滑拖动收起：收起弹簧中途面板沉在卡片之下', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        await tester.pumpAndSettle();
        // 从展开卡上向下快拖 150px（约 75ms）：松手触发收起，
        // _downController 与 e 弹簧同时跑。
        await tester.timedDragFrom(
          const Offset(200, 100),
          const Offset(0, 150),
          const Duration(milliseconds: 75),
        );
        final discriminatingFrames = await checkCollapseFrames(tester);
        expect(
          discriminatingFrames,
          greaterThan(0),
          reason: '拖动收起中途应至少有一帧卡片标题落在面板矩形内并可点中',
        );
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsNothing);
        expect(topOf(tester, '银行卡'), closeTo(74, 2));
      });

      testWidgets('点按展开中途：面板在卡片之上、内容完整可见', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(find.text('银行卡').first);
        // 展开弹簧跑到中途（面板半高 135..180，e≈0.5..0.7）：
        // 面板应在最上层、顶边贴着展开卡底边；面板字段行“证件号码”
        // 落在面板矩形内，同时也被下方正滑下去的卡片盖住——
        // 面板在上，它必须可点中（不被下方卡片切掉）。
        var checked = false;
        for (var i = 0; i < 14; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          // 第一帧面板还没进树（点按的 setState 重建晚一帧到，
          // 探针实测：frame 0 面板为 0、frame 1 才出现），跳过。
          if (find.text('复制信息').evaluate().isEmpty) continue;
          final height = tester.getSize(panelClip(tester)).height;
          if (height < 135 || height > 180) continue;
          expectPanelOverCards(tester);
          expectPanelAttached(tester);
          final center = tester.getCenter(find.text('证件号码').first);
          final top = tester.getTopLeft(panelClip(tester)).dy;
          final bottom = top + height;
          expect(center.dy, greaterThan(top + 2));
          expect(center.dy, lessThan(bottom - 2));
          expect(find.text('证件号码').hitTestable(), findsOneWidget);
          checked = true;
          break;
        }
        expect(checked, isTrue, reason: '应采到展开中途（面板半高）的帧');
        await tester.pumpAndSettle();
        // 展开态：面板在最上，底部按钮可点中。
        expectPanelOverCards(tester);
        expect(find.text('复制信息').hitTestable(), findsOneWidget);
      });
    });
    group('v1.0.25 收起不闪一下', () {
      /// 外层 Stack（Clip.none）的孩子列表。
      List<Widget> stackChildren(WidgetTester tester) {
        final stack = tester.widget<Stack>(
          find.descendant(
            of: find.byType(WalletStack),
            matching: find.byWidgetPredicate(
              (w) => w is Stack && w.clipBehavior == Clip.none,
            ),
          ),
        );
        return stack.children;
      }

      /// Stack 里卡片的相对顺序（不含面板）。
      List<String> cardOrder(WidgetTester tester) => stackChildren(tester)
          .where((w) => w.key is ValueKey<String>)
          .map((w) => (w.key as ValueKey<String>).value)
          .where((id) => id != 'expanded-panel')
          .toList();

      /// 面板在 Stack 孩子中的位置；-1 表示面板不在树里。
      int panelIndex(WidgetTester tester) => stackChildren(tester)
          .indexWhere((w) => w.key == const ValueKey('expanded-panel'));

      /// 收起弹簧逐帧采样：每 16ms 一帧，记录每张卡的顶边与
      /// Stack 里卡片的相对顺序；面板在树里时断言它在所有卡片
      /// 之下（v1.0.24 的行为，不得退化）。面板消失后多采两帧——
      /// 收尾跳变（e 跌破 0.01 的门限切变）正好发生在面板消失
      /// 的那一帧，不多采就漏掉它。返回采到的帧数。
      Future<int> sampleCollapseFrames(
        WidgetTester tester,
        Map<String, List<double>> tops,
        List<List<String>> orders,
      ) async {
        var frames = 0;
        var extraAfterPanelGone = 0;
        for (var i = 0; i < 40; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          frames++;
          for (final id in ['a', 'b', 'c']) {
            tops[id]!.add(cardTopOf(tester, id));
          }
          orders.add(cardOrder(tester));
          final panel = panelIndex(tester);
          if (panel >= 0) {
            expect(panel, 0, reason: '收起第 $i 帧：面板应在所有卡片之下');
            extraAfterPanelGone = 0;
          } else {
            extraAfterPanelGone++;
            if (extraAfterPanelGone >= 2) break;
          }
        }
        return frames;
      }

      /// 断言一组顶边序列沿收起方向连续：单调（允差 0.5px）、
      /// 单步不超过 [maxStep]、过了峰值后步长单调衰减（允差 0.6px）。
      /// 临界阻尼弹簧的速度峰值后单调衰减；收尾门限切变
      /// （e<0.01 时 top 瞬间切到轮播值）会让最后一步突然变大、
      /// 违反衰减，探针实测点按收起收尾 f23→f24 全卡跳约 4~5px。
      void expectContinuousTops(
        String id,
        List<double> series,
        int direction, {
        // 临界阻尼弹簧单步峰值 = 行程 × ω/e × 16ms：a 卡行程 488px、
        // response 0.35s 时峰值约 52px/帧，留余量取 60。
        double maxStep = 60,
      }) {
        expect(series.length, greaterThan(10), reason: '$id 应采到足够多的帧');
        var peak = 0.0;
        var peakIndex = 0;
        final steps = <double>[];
        for (var i = 1; i < series.length; i++) {
          final d = (series[i] - series[i - 1]) * direction;
          expect(d, greaterThanOrEqualTo(-0.5), reason: '$id 第 $i 帧顶边反向');
          expect(
            d,
            lessThan(maxStep),
            reason: '$id 第 $i 帧顶边跳变 ${d.toStringAsFixed(1)}px',
          );
          steps.add(d);
          if (d > peak) {
            peak = d;
            peakIndex = steps.length - 1;
          }
        }
        for (var i = peakIndex + 1; i < steps.length; i++) {
          expect(
            steps[i],
            lessThanOrEqualTo(steps[i - 1] + 0.6),
            reason: '$id 第 ${i + 1} 帧步长 ${steps[i].toStringAsFixed(1)}px '
                '大于上一步 ${steps[i - 1].toStringAsFixed(1)}px（收尾跳变）',
          );
        }
      }

      testWidgets('点按收起：绘制顺序全程不翻转、卡片顶边连续、无收尾跳变', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        // 展开最后一张护照（c）：它上面有两张卡，收起时两张卡依次
        // 越过它的顶边——v1.0.24 的 bug 在这里翻转两次（探针 7 卡：
        // a-c 在 f11、b-c 在 f14），两次翻转之间一段卡面在约两帧内
        // 换了两次颜色，就是用户录屏里收起末尾那一下亮闪
        // （行 370~400 亮度 89~99 → 152 → 106）。
        await tester.tap(cardTitle('c', '护照').first);
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsOneWidget);
        await tester.tap(cardTitle('c', '护照').first);
        final tops = <String, List<double>>{
          for (final id in ['a', 'b', 'c']) id: [],
        };
        final orders = <List<String>>[];
        final frames = await sampleCollapseFrames(tester, tops, orders);
        expect(frames, greaterThan(10), reason: '应采到足够多的收起帧');
        // 绘制顺序全程不变：收起卡与上升卡在交错位置上，
        // 谁盖住谁一帧都不能换，否则重叠区整段换色、闪一下。
        for (var i = 0; i < orders.length; i++) {
          expect(orders[i], ['a', 'b', 'c'], reason: '收起第 $i 帧卡片顺序翻转');
        }
        // 顶边连续：a、b 上滑（方向 -1），c 下滑回槽位（方向 +1）。
        expectContinuousTops('a', tops['a']!, -1);
        expectContinuousTops('b', tops['b']!, -1);
        expectContinuousTops('c', tops['c']!, 1);
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsNothing);
        expect(cardTopOf(tester, 'a'), closeTo(0, 1));
        expect(cardTopOf(tester, 'b'), closeTo(56, 1));
        expect(cardTopOf(tester, 'c'), closeTo(112, 1));
      });

      testWidgets('下滑拖动收起：绘制顺序全程不翻转', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(cardTitle('c', '护照').first);
        await tester.pumpAndSettle();
        // 从展开卡上向下快拖 150px（约 75ms）：松手触发收起，
        // _downController 回弹与 e 弹簧同时跑——探针里这路
        // 同样在 f11、f14 各翻转一次。
        await tester.timedDragFrom(
          const Offset(200, 100),
          const Offset(0, 150),
          const Duration(milliseconds: 75),
        );
        final tops = <String, List<double>>{
          for (final id in ['a', 'b', 'c']) id: [],
        };
        final orders = <List<String>>[];
        final frames = await sampleCollapseFrames(tester, tops, orders);
        expect(frames, greaterThan(10), reason: '应采到足够多的收起帧');
        for (var i = 0; i < orders.length; i++) {
          expect(orders[i], ['a', 'b', 'c'], reason: '收起第 $i 帧卡片顺序翻转');
        }
        // 拖动收起里收起卡先被往下拉、再随 _downController 回弹，
        // 顶边不单调是正常的连续运动，只断言无单步跳变。
        for (final id in ['a', 'b', 'c']) {
          final series = tops[id]!;
          for (var i = 1; i < series.length; i++) {
            expect(
              (series[i] - series[i - 1]).abs(),
              lessThan(60),
              reason: '$id 第 $i 帧顶边跳变',
            );
          }
        }
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsNothing);
        expect(cardTopOf(tester, 'a'), closeTo(0, 1));
        expect(cardTopOf(tester, 'b'), closeTo(56, 1));
        expect(cardTopOf(tester, 'c'), closeTo(112, 1));
      });

      testWidgets('上滑只折叠松手后：收起弹簧里绘制顺序不翻转', (tester) async {
        await pumpStack(tester, peekHeight: 56);
        await tester.tap(cardTitle('b', '银行卡').first);
        await tester.pumpAndSettle();
        // 从下方折叠区快上滑 100px（约 50ms）：松手完成只折叠
        // （不前进、收起回原位）——探针里这路在 f5、f7 各翻转一次。
        await tester.timedDragFrom(
          const Offset(200, 550),
          const Offset(0, -100),
          const Duration(milliseconds: 50),
        );
        final tops = <String, List<double>>{
          for (final id in ['a', 'b', 'c']) id: [],
        };
        final orders = <List<String>>[];
        final frames = await sampleCollapseFrames(tester, tops, orders);
        expect(frames, greaterThan(5), reason: '应采到收起弹簧的帧');
        for (var i = 0; i < orders.length; i++) {
          expect(orders[i], ['a', 'b', 'c'], reason: '收起第 $i 帧卡片顺序翻转');
        }
        await tester.pumpAndSettle();
        expect(find.text('复制信息'), findsNothing);
        expect(topOf(tester, '身份证'), closeTo(19, 3));
        expect(topOf(tester, '银行卡'), closeTo(75, 3));
      });
    });

    group('v1.0.26 卡堆滑动丝滑', () {
      // 7 张卡、首页参数（peekHeight 56、topOffset 84）：抖动只在
      // 卡数 ≥4 时出现——3 张卡时最远距离 2 张、呼吸尚不反转，
      // 旧的三张卡测试抓不到；用户真机 7 张卡，末卡呼吸幅度
      // 可达 50px、每过一张卡就往回抖一次。
      final docs7 = [
        fakeDoc('a', 'id_card'),
        fakeDoc('b', 'bank_card'),
        fakeDoc('c', 'passport'),
        fakeDoc('d', 'id_card'),
        fakeDoc('e', 'bank_card'),
        fakeDoc('f', 'id_card'),
        fakeDoc('g', 'passport'),
      ];

      Future<void> pumpStack7(WidgetTester tester) async {
        await tester.pumpWidget(
          _Harness(docs: docs7, topOffset: 84, peekHeight: 56),
        );
        await tester.pumpAndSettle();
      }

      testWidgets('慢速上滑：首末两张卡顶边全程单调', (tester) async {
        await pumpStack7(tester);
        final topsA = <double>[];
        final topsG = <double>[];
        final gesture = await tester.startGesture(const Offset(200, 300));
        for (var i = 0; i < 30; i++) {
          await gesture.moveBy(const Offset(0, -10));
          await tester.pump(const Duration(milliseconds: 50));
          topsA.add(cardTopOf(tester, 'a'));
          topsG.add(cardTopOf(tester, 'g'));
        }
        await gesture.up();
        await tester.pumpAndSettle();
        // 上滑时每张卡只应往上走（顶边只减不增）；旧 pitch 呼吸下
        // 末卡 5 次往回走、单步最多 16px，首卡在 s 大时也回摆 11px。
        // 1px 容差只盖浮点噪声。
        for (var i = 1; i < topsA.length; i++) {
          expect(
            topsA[i] - topsA[i - 1],
            lessThanOrEqualTo(1.0),
            reason: '首卡第 $i 步往回走',
          );
        }
        for (var i = 1; i < topsG.length; i++) {
          expect(
            topsG[i] - topsG[i - 1],
            lessThanOrEqualTo(1.0),
            reason: '末卡第 $i 步往回走',
          );
        }
      });

      testWidgets('快甩落位：末卡顶边单调趋近落点、无过冲', (tester) async {
        await pumpStack7(tester);
        await tester.fling(
          find.text('身份证').first,
          const Offset(0, -120),
          800,
        );
        final topsG = <double>[];
        for (var i = 0; i < 60; i++) {
          await tester.pump(const Duration(milliseconds: 16));
          topsG.add(cardTopOf(tester, 'g'));
        }
        await tester.pumpAndSettle();
        final finalG = cardTopOf(tester, 'g');
        // 落位方向是往上（顶边减小）：中途不得往回走、不得冲过落点。
        // 旧代码：308.2 -> 314.0 -> 316.4，往回摆约 8px。
        // 1px / 2px 容差只盖弹簧尾部不到半个 px 的过冲与浮点噪声。
        for (var i = 1; i < topsG.length; i++) {
          expect(
            topsG[i] - topsG[i - 1],
            lessThanOrEqualTo(1.0),
            reason: '末卡落位第 $i 帧往回走',
          );
        }
        for (final v in topsG) {
          expect(finalG - v, lessThanOrEqualTo(2.0));
        }
        // 落位在 s=3：末卡顶边 84 + (6-3)*56 = 252。
        expect(finalG, closeTo(252, 2));
      });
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
        _Harness(docs: stripDocs, photosLoader: (_) async => photos),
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

  group('WalletStack 内容更新（改类型/号码后回首页即刷新）', () {
    /// 复现：编辑页把户口本改成保险、保存后回首页，卡堆仍显示
    /// 户口本、重启才变保险。根因是 WalletStack 的 _displayDocs
    /// 只在 id 顺序变时才换新；同 id 改内容时一直留着旧记录。
    testWidgets('同 id 改类型：卡片标题、配色记录与副标题都换新', (tester) async {
      await tester.pumpWidget(
        _Harness(docs: [fakeDoc('a', 'household')]),
      );
      await tester.pumpAndSettle();
      expect(find.text('户口本'), findsOneWidget);

      // 模拟首页 _load() 后父组件传来新记录：同 id、类型变保险。
      await tester.pumpWidget(
        _Harness(
          docs: [
            fakeDoc('a', 'insurance', fields: {'policy_name': '测试保单'}),
          ],
        ),
      );
      await tester.pumpAndSettle();

      final card = find.byWidgetPredicate(
        (w) => w is WalletCard && w.doc.id == 'a',
      );
      expect(card, findsOneWidget);
      expect(
        tester.widget<WalletCard>(card).doc.typeId,
        'insurance',
      );
      expect(find.text('保险'), findsOneWidget);
      expect(find.text('户口本'), findsNothing);
      // 保险副标题取保单名称，也跟着换新。
      expect(find.text('测试保单'), findsOneWidget);
    });

    testWidgets('同 id 改号码：副标题尾号跟着换', (tester) async {
      await tester.pumpWidget(
        _Harness(docs: [fakeDoc('a', 'id_card', number: '1111222233334444')]),
      );
      await tester.pumpAndSettle();
      expect(find.text('尾号4444'), findsOneWidget);

      await tester.pumpWidget(
        _Harness(docs: [fakeDoc('a', 'id_card', number: '5555666677778888')]),
      );
      await tester.pumpAndSettle();
      expect(find.text('尾号8888'), findsOneWidget);
      expect(find.text('尾号4444'), findsNothing);
    });
  });
}

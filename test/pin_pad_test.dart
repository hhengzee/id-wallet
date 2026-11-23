import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/widgets/pin_pad.dart';

void main() {
  group('PinPad 对齐', () {
    testWidgets('最后一行 0 键与删除键与上面三行的列中心对齐',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                child: PinPad(
                  enteredLength: 0,
                  onDigit: (_) {},
                  onDelete: () {},
                ),
              ),
            ),
          ),
        ),
      );

      // 数字键用文字定位，删除键用图标定位。
      final center0 = tester.getCenter(find.text('0'));
      final center2 = tester.getCenter(find.text('2'));
      final center3 = tester.getCenter(find.text('3'));
      final centerDelete =
          tester.getCenter(find.byIcon(Icons.backspace_outlined));

      // 0 键在中间列（与 2/5/8 同列），删除键在右列（与 3/6/9 同列）。
      expect((center0.dx - center2.dx).abs(), lessThan(1.0));
      expect((centerDelete.dx - center3.dx).abs(), lessThan(1.0));
    });

    testWidgets('点数字键回调 digit，点删除回调 onDelete', (tester) async {
      String? tapped;
      var deleted = false;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PinPad(
              enteredLength: 2,
              onDigit: (d) => tapped = d,
              onDelete: () => deleted = true,
            ),
          ),
        ),
      );

      await tester.tap(find.text('5'));
      expect(tapped, '5');

      await tester.tap(find.byIcon(Icons.backspace_outlined));
      expect(deleted, isTrue);
    });
  });
}

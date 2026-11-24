import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:id_wallet/models/document.dart';
import 'package:id_wallet/widgets/document_card.dart';

/// 卡片副标题与正面排版测试（参考随身卡夹：左类型名加粗 + 副标题，
/// 右上角只留小图标；第 3 条修订后证件名称字段已去掉，卡片标题恒为类型名）。

DocumentRecord fakeDoc({
  String typeId = 'id_card',
  String number = '',
  DateTime? issueDate,
  DateTime? expiryDate,
  Map<String, String> fields = const {},
}) =>
    DocumentRecord(
      id: 'x',
      typeId: typeId,
      label: '测试证件',
      number: number,
      issueDate: issueDate,
      expiryDate: expiryDate,
      fields: fields,
      createdAt: DateTime(2026, 1, 1),
      updatedAt: DateTime(2026, 1, 1),
    );

void main() {
  group('cardSubtitleFor', () {
    test('银行卡显示尾号', () {
      expect(
        cardSubtitleFor(
            fakeDoc(typeId: 'bank_card', number: '6225880123451002')),
        '尾号1002',
      );
    });

    test('银行卡有银行名时副标题显示银行名', () {
      expect(
        cardSubtitleFor(fakeDoc(
          typeId: 'bank_card',
          number: '6225880123451002',
          fields: const {'bank_name': '招商银行'},
        )),
        '招商银行',
      );
    });

    test('银行卡没有银行名也没有号码时返回 null', () {
      expect(
        cardSubtitleFor(fakeDoc(typeId: 'bank_card')),
        isNull,
      );
    });

    test('身份证只有截止日期时显示该日期（中文年月日）', () {
      expect(
        cardSubtitleFor(fakeDoc(expiryDate: DateTime(2028, 9, 8))),
        '2028年9月8日',
      );
    });

    test('起止都有时显示年月区间（中文年月）', () {
      expect(
        cardSubtitleFor(fakeDoc(
          issueDate: DateTime(2020, 9, 1),
          expiryDate: DateTime(2023, 6, 30),
        )),
        '2020年9月—2023年6月',
      );
    });

    test('号码和日期都没有时返回 null', () {
      expect(cardSubtitleFor(fakeDoc()), isNull);
    });
  });

  testWidgets('卡片正面：左上角为类型名、副标题为尾号', (tester) async {
    final doc =
        fakeDoc(typeId: 'bank_card', number: '6225880123451002');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WalletCard(
            doc: doc,
            typeName: '银行卡',
            typeIcon: 'bank_card',
          ),
        ),
      ),
    );
    expect(find.text('银行卡'), findsOneWidget);
    expect(find.text('尾号1002'), findsOneWidget);
  });

  testWidgets('银行卡有银行名时副标题显示银行名', (tester) async {
    final doc = fakeDoc(
      typeId: 'bank_card',
      number: '6225880123451002',
      fields: const {'bank_name': '招商银行'},
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WalletCard(
            doc: doc,
            typeName: '银行卡',
            typeIcon: 'bank_card',
          ),
        ),
      ),
    );
    expect(find.text('招商银行'), findsOneWidget);
    expect(find.text('尾号1002'), findsNothing);
  });

  testWidgets('卡片底部有效期至用中文年月日', (tester) async {
    final doc = fakeDoc(expiryDate: DateTime(2028, 9, 8));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WalletCard(
            doc: doc,
            typeName: '身份证',
            typeIcon: 'id_card',
          ),
        ),
      ),
    );
    expect(find.text('身份证'), findsOneWidget);
    expect(find.text('2028年9月8日'), findsOneWidget);
    expect(find.text('有效期至 2028年9月8日'), findsOneWidget);
  });
}

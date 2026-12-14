import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/features/overview/overview_pages.dart';
import 'package:payse/features/overview/tab_header.dart';
import 'package:payse/features/overview/transactions_screen.dart';
import 'package:payse/shared/design/payse_theme.dart';

// #243 2-3 묶음(F3·F7·F11·Q-13·Q-19): 거래 줄 둘째 줄 줄바꿈, 시트 공통 부품 의미 라벨, 이동 줄 비활성.

/// 2026-12-03: 폭 [width]에 [child]를 띄운다.
Future<void> _pump(WidgetTester tester, Widget child, {double width = 390}) {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return tester.pumpWidget(
    MaterialApp(
      theme: buildPayseTheme(),
      home: Scaffold(body: ListView(children: [child])),
    ),
  );
}

/// 2026-12-03: 거래 줄 둘째 줄의 그려진 문장.
String _caption(WidgetTester tester) =>
    tester.widget<Text>(find.byKey(const ValueKey('tx-row-caption'))).data!;

TxRow _row(String subtitle) => TxRow(
  name: '달여울잡화 노을점',
  subtitle: subtitle,
  amount: '−120,000원',
  labels: const [],
  onTap: () {},
);

void main() {
  const long = '카드 사용 · 우리 신용카드 ····0003 · 할부 8/24';

  testWidgets('둘째 줄이 넘치면 말줄임 없이 · 단위로 줄을 바꿔 끝 4자리·할부가 보인다(Q-13·Q-19)', (
    tester,
  ) async {
    await _pump(tester, _row(long), width: 260);
    final shown = _caption(tester);
    expect(shown, contains('\n'), reason: '좁으면 여러 줄');
    expect(shown.replaceAll('\n', ' · '), long, reason: '조각을 빠짐없이 그대로');
    expect(shown, contains('····0003'));
    expect(shown, contains('할부 8/24'));
    final text = tester.widget<Text>(
      find.byKey(const ValueKey('tx-row-caption')),
    );
    expect(text.maxLines, isNull);
    expect(text.overflow, isNot(TextOverflow.ellipsis));
    expect(tester.takeException(), isNull);
  });

  testWidgets('한 줄에 들어가면 지금처럼 한 줄', (tester) async {
    await _pump(tester, _row('출금 · 국민은행 ····0001'), width: 700);
    expect(_caption(tester), '출금 · 국민은행 ····0001');
  });

  testWidgets('여러 줄로 나뉘어도 의미 라벨은 원문 한 줄', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(tester, _row(long), width: 260);
    expect(find.bySemanticsLabel(RegExp(RegExp.escape(long))), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('시트 묶음 머리·선택 줄의 의미 라벨에 줄바꿈 방지 문자가 없다(F11)', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      Column(
        children: [
          const GroupCaption('계좌 4개', note: '계산에 포함'),
          ChoiceRow(
            title: '출금 거래 보기',
            caption: '데**파',
            selected: true,
            onTap: () {},
          ),
        ],
      ),
    );
    final label = tester.getSemantics(find.byType(GroupCaption)).label;
    expect(label, isNot(contains('\u2060')));
    expect(label, contains('계좌 4개 · 계산에 포함'));
    expect(label, contains('출금 거래 보기, 보는 중'));
    semantics.dispose();
  });

  testWidgets('이동 줄은 누르기가 없으면 비활성으로 읽힌다', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pump(
      tester,
      const TabLinkRow(key: ValueKey('link'), label: '계산할 계좌 바꾸기', onTap: null),
    );
    expect(
      tester.getSemantics(find.byKey(const ValueKey('link'))),
      matchesSemantics(
        label: '계산할 계좌 바꾸기',
        isButton: true,
        hasEnabledState: true,
      ),
    );
    semantics.dispose();
  });
}

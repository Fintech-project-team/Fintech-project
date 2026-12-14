import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/financial_snapshot.dart';
import 'package:payse/features/overview/calculation_detail_screen.dart';
import 'package:payse/features/overview/composition_bar.dart';
import 'package:payse/features/overview/home_calculation.dart';
import 'package:payse/features/overview/home_screen.dart';
import 'package:payse/features/overview/overview_links.dart';
import 'package:payse/shared/design/amount_hero.dart';
import 'package:payse/shared/design/payse_theme.dart';
import 'package:payse_calculation/payse_calculation.dart' as calc;

import '../../data/calculation_input_adapter_test.dart' show alphaWithReceipt;
import '../../data/connection/connection_test_utils.dart';
import '../../support/drawn_text.dart';

// #243 2-1 묶음(F1·F3·F11·Q-15): 홈 입금 확인 전 표시, 이동 표시, 의미 라벨.

/// 2026-12-03: [json]의 기준 시각(asOf)을 모두 [to]로 옮긴다(테스트 입력 사본).
Object? _moveAsOf(Object? json, String to) => switch (json) {
  final Map<String, Object?> map => {
    for (final e in map.entries)
      e.key: e.key == 'asOf' ? to : _moveAsOf(e.value, to),
  },
  final List<Object?> list => [for (final v in list) _moveAsOf(v, to)],
  _ => json,
};

/// 2026-12-03: 월급일(10/25) 다음 날 08:00 기준 입금 대기 계산.
HomeCalculationReady _awaitingNextDay() => computeHomeCalculation(
  FinancialSnapshot.fromJson(
    (_moveAsOf(readSource('salary-wait'), '2026-10-26T08:00:00+09:00')!
            as Map<String, Object?>)
        .cast<String, Object?>(),
  ),
) as HomeCalculationReady;

/// 2026-12-03: [json]으로 계산한 결과.
HomeCalculationReady _ready(Map<String, Object?> json) =>
    computeHomeCalculation(FinancialSnapshot.fromJson(json))
        as HomeCalculationReady;

/// 2026-12-03: 홈을 띄운다. [onShowPeriod]가 있으면 이번 기간 내역 이동 행을 둔다.
Future<void> _pumpHome(
  WidgetTester tester,
  HomeCalculationReady calculation, {
  VoidCallback? onShowPeriod,
}) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final state = ValueNotifier<OverviewState>((
    calculation: calculation,
    history: null,
  ));
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPayseTheme(),
      home: Scaffold(
        body: HomeScreen(
          calculation: calculation,
          onReload: () {},
          links: onShowPeriod == null
              ? null
              : OverviewLinks(state: state, onShowPeriod: onShowPeriod),
        ),
      ),
    ),
  );
}

/// 2026-12-03: 막대만 띄운다.
Future<void> _pumpBar(
  WidgetTester tester,
  calc.CurrentAmountResult result,
  int? pending,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 300,
          child: CompositionBar(
            result: result,
            showLegend: false,
            pendingKrw: pending,
          ),
        ),
      ),
    ),
  );
}

/// 2026-12-03: 위젯 트리의 모든 의미 라벨에 줄바꿈 방지 문자가 없는지 확인한다.
void _expectNoJoinerInSemantics(WidgetTester tester) {
  expect(find.bySemanticsLabel(RegExp('\u2060')), findsNothing);
  expect(find.bySemanticsLabel(RegExp('[가-힣]')), findsWidgets);
}

void main() {
  testWidgets('입금 확인 전(월급일 다음 날): 라벨·빗금·막대 아래 문장·한 줄 띠·예정 지출 보조 줄(F1)', (
    tester,
  ) async {
    final calculation = _awaitingNextDay();
    final waiting = calculation
        .result
        .placementTotals![calc.ObligationPlacement.awaitingSalary]!;
    await _pumpHome(tester, calculation);
    expect(findDrawnText('입금 확인 전 기준'), findsOneWidget);
    expect(find.byKey(const ValueKey('composition-bar-hatch')), findsOneWidget);
    expect(
      findDrawnText('입금 확인 후 410,000원(${waiting.count}건)이 더 빠져요'),
      findsOneWidget,
    );
    expect(findDrawnText('10월 25일 월급 입금을 확인하지 못했어요'), findsOneWidget);
    expect(findDrawnTextContaining('월급 정보가 바뀌었다면'), findsNothing);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('home-row-scheduled')),
        matching: findDrawnText('입금 확인 후 410,000원(${waiting.count}건) 반영'),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('home-awaiting-notice')),
      findsNothing,
      reason: '월급일이 지난 경우는 한 줄 띠만',
    );
    final bar = tester.getRect(find.byKey(const ValueKey('composition-bar')));
    final caption = tester.getRect(
      find.byKey(const ValueKey('home-awaiting-caption')),
    );
    final band = tester.getRect(
      find.byKey(const ValueKey('home-salary-notice')),
    );
    expect(caption.top, greaterThan(bar.bottom), reason: '문장은 막대 바로 아래');
    expect(band.top, greaterThan(caption.bottom), reason: '띠는 문장 아래');
  });

  testWidgets('정상 홈: 라벨·빗금·막대 아래 문장이 없고 이동 행은 ›(F1·F3)', (tester) async {
    var opened = 0;
    await _pumpHome(
      tester,
      _ready(alphaWithReceipt()),
      onShowPeriod: () => opened++,
    );
    expect(find.byKey(const ValueKey('amount-label-badge')), findsNothing);
    expect(find.byKey(const ValueKey('composition-bar-hatch')), findsNothing);
    expect(find.byKey(const ValueKey('home-awaiting-caption')), findsNothing);
    final link = find.byKey(const ValueKey('home-period-button'));
    await tester.ensureVisible(link);
    expect(
      find.descendant(of: link, matching: find.byIcon(Icons.chevron_right)),
      findsOneWidget,
    );
    expect(
      find.descendant(of: link, matching: find.byIcon(Icons.arrow_forward)),
      findsNothing,
    );
    await tester.tap(link);
    expect(opened, 1);
  });

  testWidgets('빗금 길이: 반영 대기 금액 비율, U보다 크면 쓸 수 있는 돈 구간 전체(F1)', (tester) async {
    final result = _ready(alphaWithReceipt()).result;
    final u = result.u!;
    final whole = tester;
    await _pumpBar(whole, result, null);
    expect(find.byKey(const ValueKey('composition-bar-hatch')), findsNothing);
    final segments = find.descendant(
      of: find.byKey(const ValueKey('composition-bar')),
      matching: find.byType(DecoratedBox),
    );
    final available = tester.getRect(segments.last);

    await _pumpBar(tester, result, u ~/ 4);
    final quarter = tester.getRect(
      find.byKey(const ValueKey('composition-bar-hatch')),
    );
    expect(quarter.width, closeTo(available.width / 4, 1));
    expect(quarter.right, closeTo(available.right, 0.5), reason: '구간 끝 쪽');

    await _pumpBar(tester, result, u * 3);
    final all = tester.getRect(
      find.byKey(const ValueKey('composition-bar-hatch')),
    );
    expect(all.width, closeTo(available.width, 0.5));
  });

  testWidgets('02-2 계산 내역 막대는 입금 확인 전에도 빗금이 없다(결정 ②)', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPayseTheme(),
        home: CalculationDetailScreen(calculation: _awaitingNextDay()),
      ),
    );
    expect(find.byKey(const ValueKey('composition-bar-hatch')), findsNothing);
  });

  testWidgets('의미 라벨에 줄바꿈 방지 문자가 없다: 홈·금액 라벨·장부(F11)', (tester) async {
    final semantics = tester.ensureSemantics();
    await _pumpHome(tester, _awaitingNextDay());
    _expectNoJoinerInSemantics(tester);
    expect(
      find.bySemanticsLabel(
        RegExp('${RegExp.escape(HomeScreen.amountLabel)}, 입금 확인 전 기준'),
      ),
      findsOneWidget,
    );
    expect(find.bySemanticsLabel(RegExp('^계산에 포함한 계좌 잔액')), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('의미 라벨에 줄바꿈 방지 문자가 없다: 계산 내역 펼침(F11)', (tester) async {
    final semantics = tester.ensureSemantics();
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPayseTheme(),
        home: CalculationDetailScreen(calculation: _ready(alphaWithReceipt())),
      ),
    );
    for (final key in ['detail-reference-toggle', 'detail-excluded-toggle']) {
      final toggle = find.byKey(ValueKey(key));
      if (toggle.evaluate().isEmpty) continue;
      await tester.ensureVisible(toggle);
      await tester.tap(toggle);
      await tester.pump();
    }
    _expectNoJoinerInSemantics(tester);
    semantics.dispose();
  });

  testWidgets('공통 색 칩 라벨의 의미 라벨은 원문이다(F11)', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ColorChipLabel(
            label: '계좌 잔액',
            color: Colors.black,
            style: TextStyle(fontSize: 14),
          ),
        ),
      ),
    );
    expect(find.bySemanticsLabel('계좌 잔액'), findsOneWidget);
    _expectNoJoinerInSemantics(tester);
    semantics.dispose();
  });

  testWidgets('금액 라벨 표시: 라벨 뒤 노란 상태 라벨은 값을 줄 때만(F1)', (tester) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPayseTheme(),
        home: const Scaffold(
          body: AmountHero(label: '쓸 수 있는 돈', amountKrw: 1000),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('amount-label-badge')), findsNothing);
    expect(find.bySemanticsLabel('쓸 수 있는 돈'), findsOneWidget);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPayseTheme(),
        home: const Scaffold(
          body: AmountHero(
            label: '쓸 수 있는 돈',
            amountKrw: 1000,
            labelBadge: '입금 확인 전 기준',
          ),
        ),
      ),
    );
    expect(find.byKey(const ValueKey('amount-label-badge')), findsOneWidget);
    expect(find.bySemanticsLabel('쓸 수 있는 돈, 입금 확인 전 기준'), findsOneWidget);
    semantics.dispose();
  });
}

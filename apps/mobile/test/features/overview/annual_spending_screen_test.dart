import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/annual_spending_adapter.dart';
import 'package:payse/data/connection/transaction_history.dart';
import 'package:payse/data/financial_snapshot.dart';
import 'package:payse/features/overview/annual_spending_screen.dart';
import 'package:payse/features/overview/transaction_feed.dart';
import 'package:payse/features/overview/transaction_sheets.dart';
import 'package:payse/features/overview/transactions_screen.dart';
import 'package:payse/shared/design/amount_format.dart';
import 'package:payse/shared/design/payse_theme.dart';
import 'package:payse_calculation/payse_calculation.dart';

/// 02-4 '최근 1년 소비' 한 줄과 02-7 월별 소비(#60): 요약·이동, 대상·기간·기준 시각, 일부 내역·확인 불가·부분 월,
/// 음수 설명, 분류 확인 필요 펼침과 02-5 상세, 달 누름 뒤 기간만 그 달로 바뀌는지 확인한다.
void main() {
  /// [stem] 앱 더미를 Snapshot으로 읽는다.
  FinancialSnapshot fixture(String stem) => FinancialSnapshot.fromJson(
    jsonDecode(File('assets/fixtures/$stem.json').readAsStringSync()),
  );

  /// [snapshot]의 거래·조회 범위 그대로 집계한다.
  AnnualSpending aggregate(FinancialSnapshot snapshot) => annualSpendingFrom(
    snapshot: snapshot,
    transactions: snapshot.transactions ?? const [],
    coverage: snapshot.coverage,
  );

  /// [child]를 시험 크기로 띄운다.
  Future<void> pump(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(390, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPayseTheme(),
        home: Scaffold(body: child),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// [snapshot]의 전체 거래 화면(요약 켬, [accountId]면 계좌별).
  Widget transactions(
    FinancialSnapshot snapshot, {
    bool annualSummary = true,
    String? accountId,
  }) => TransactionsScreen(
    snapshot: snapshot,
    accountId: accountId,
    annualSummary: annualSummary,
  );

  /// 키 [key] 위젯 안의 글자 [text].
  Finder inKey(String key, String text) => find.descendant(
    of: find.byKey(ValueKey(key)),
    matching: find.text(text),
    matchRoot: true,
  );

  /// 2025-11-06 ~ 2026-11-05 기간의 계좌 1개·카드 1개 직접 입력. [rows] 거래, [cardGaps] 카드 누락 구간,
  /// [accountGaps] 계좌 누락 구간으로 만든다.
  AnnualSpending crafted(
    List<SpendingTransaction> rows, {
    List<(BusinessDate, BusinessDate)> accountGaps = const [],
    List<(BusinessDate, BusinessDate)> cardGaps = const [],
  }) {
    final start = BusinessDate(2025, 11, 6);
    final end = BusinessDate(2026, 11, 5);
    List<SpendingCoverage> ranges(
      String id,
      List<(BusinessDate, BusinessDate)> gaps,
    ) {
      final out = <SpendingCoverage>[];
      var next = start;
      for (final (from, to) in gaps) {
        if (from.isAfter(next)) {
          out.add(
            SpendingCoverage(
              instrumentId: id,
              from: next,
              through: from.addDays(-1),
              complete: true,
            ),
          );
        }
        next = to.addDays(1);
      }
      out.add(
        SpendingCoverage(
          instrumentId: id,
          from: next,
          through: end,
          complete: true,
        ),
      );
      return out;
    }

    return aggregateAnnualSpending(
      AnnualSpendingInput(
        context: CalculationContext(
          dataVersion: 'v1',
          sourceVersion: 's1',
          ruleVersion: 'PAYSE-CALC-1',
          asOf: '2026-11-05T12:00:00+09:00',
          inputRevision: 0,
        ),
        instrumentIds: const ['acc', 'card'],
        transactions: rows,
        coverage: [...ranges('acc', accountGaps), ...ranges('card', cardGaps)],
      ),
    );
  }

  /// 계좌 소비 출금 [id]·[amount]원·[date].
  SpendingTransaction spend(String id, int amount, BusinessDate date) =>
      SpendingTransaction(
        transactionId: id,
        recordKind: SpendingRecordKind.accountEntry,
        direction: SpendingDirection.outflow,
        status: SpendingStatus.posted,
        amountKrw: amount,
        accountId: 'acc',
        withdrawalDate: date,
        bookingDate: date,
        type: SpendingType.expense,
      );

  /// 카드 구매 [id]·[amount]원·[date].
  SpendingTransaction purchase(String id, int amount, BusinessDate date) =>
      SpendingTransaction(
        transactionId: id,
        recordKind: SpendingRecordKind.cardPurchase,
        direction: SpendingDirection.outflow,
        status: SpendingStatus.posted,
        amountKrw: amount,
        cardId: 'card',
        purchaseDate: date,
        type: SpendingType.expense,
      );

  /// 분류 없는 계좌 출금 [id]·[amount]원·[date].
  SpendingTransaction unclassified(String id, int amount, BusinessDate date) =>
      SpendingTransaction(
        transactionId: id,
        recordKind: SpendingRecordKind.accountEntry,
        direction: SpendingDirection.outflow,
        status: SpendingStatus.posted,
        amountKrw: amount,
        accountId: 'acc',
        withdrawalDate: date,
        bookingDate: date,
      );

  /// [spending]으로 02-7을 띄운다.
  Future<void> show(WidgetTester tester, AnnualSpending spending) => pump(
    tester,
    AnnualSpendingScreen(
      spending: spending,
      snapshot: fixture('demo-ready'),
      transactions: const [],
    ),
  );

  /// 원구매 [original]의 환불 [id]·[amount]원·[date].
  SpendingTransaction refund(
    String id,
    String original,
    int amount,
    BusinessDate date,
  ) => SpendingTransaction(
    transactionId: id,
    recordKind: SpendingRecordKind.cardRefund,
    direction: SpendingDirection.inflow,
    status: SpendingStatus.posted,
    amountKrw: amount,
    cardId: 'card',
    refundDate: date,
    originalTransactionId: original,
  );

  testWidgets('전체 거래 목적 안내 아래 최근 1년 소비 금액을 보이고 누르면 02-7로 간다', (tester) async {
    final snapshot = fixture('demo-ready');
    final expected = aggregate(snapshot);
    await pump(tester, transactions(snapshot));

    expect(find.byKey(const ValueKey('annual-summary')), findsOneWidget);
    expect(
      inKey('annual-summary-amount', formatKrw(expected.netKrw!)),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('annual-summary-partial')), findsNothing);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('annual-summary'))).dy,
      greaterThan(
        tester.getTopLeft(find.byKey(const ValueKey('tx-purpose'))).dy,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('annual-summary')));
    await tester.pumpAndSettle();
    expect(find.byType(AnnualSpendingScreen), findsOneWidget);
    expect(
      inKey(
        'annual-target',
        '연결한 계좌 ${snapshot.accounts!.length}개·카드 ${snapshot.cards!.length}개',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('annual-range')), findsOneWidget);
    expect(find.byKey(const ValueKey('annual-basis')), findsOneWidget);
    expect(find.byKey(const ValueKey('annual-rule')), findsOneWidget);
    expect(find.byType(TxChip), findsNothing);
    expect(find.byKey(const ValueKey('annual-band-partial')), findsNothing);
    for (final m in expected.months) {
      final id = '${m.year}-${m.month.toString().padLeft(2, '0')}';
      expect(find.byKey(ValueKey('annual-month-$id')), findsOneWidget);
    }
  });

  testWidgets('화면 읽기 도구로 요약을 누르면 02-7이 열린다', (tester) async {
    final handle = tester.ensureSemantics();
    await pump(tester, transactions(fixture('demo-ready')));
    final summary = find.bySemanticsLabel(RegExp(r'^최근 1년 소비'));
    expect(
      tester.getSemantics(summary),
      matchesSemantics(
        label: tester.getSemantics(summary).label,
        isButton: true,
        hasTapAction: true,
      ),
    );
    tester.semantics.tap(find.semantics.byLabel(RegExp(r'^최근 1년 소비')));
    await tester.pumpAndSettle();
    expect(find.byType(AnnualSpendingScreen), findsOneWidget);
    handle.dispose();
  });

  testWidgets('다음 페이지가 남아 있으면 요약을 숨기고 마지막 페이지까지 받으면 보인다', (tester) async {
    final json = jsonDecode(
      File('assets/fixtures/demo-ready.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    (json['page'] as Map<String, dynamic>)['nextCursor'] = 'page-2';
    final first = FinancialSnapshot.fromJson(json);
    expect(first.nextTransactionCursor, 'page-2');

    await pump(
      tester,
      TransactionsScreen(snapshot: first, annualSummary: true),
    );
    expect(find.byKey(const ValueKey('annual-summary')), findsNothing);

    final whole = fixture('demo-ready');
    await pump(
      tester,
      TransactionsScreen(
        snapshot: first,
        annualSummary: true,
        history: TransactionHistoryReady(
          snapshot: first,
          transactions: whole.transactions!,
          coverage: whole.coverage,
        ),
      ),
    );
    expect(find.byKey(const ValueKey('annual-summary')), findsOneWidget);
  });

  testWidgets('거래 수집이 끝나지 않았거나 실패하면 요약을 두지 않는다', (tester) async {
    final snapshot = fixture('demo-ready');
    for (final state in [TxLoad.loading, TxLoad.failed]) {
      final feed = _FixedFeed(snapshot, state);
      addTearDown(feed.dispose);
      await pump(
        tester,
        TransactionsScreen(snapshot: snapshot, feed: feed, annualSummary: true),
      );
      expect(
        find.byKey(const ValueKey('annual-summary')),
        findsNothing,
        reason: state.name,
      );
    }
  });

  testWidgets('계좌별 조회와 요약을 켜지 않은 화면에는 요약이 없다', (tester) async {
    final snapshot = fixture('demo-ready');
    await pump(
      tester,
      transactions(snapshot, accountId: snapshot.accounts!.first.accountId),
    );
    expect(find.byKey(const ValueKey('annual-summary')), findsNothing);

    await pump(tester, transactions(snapshot, annualSummary: false));
    expect(find.byKey(const ValueKey('annual-summary')), findsNothing);
  });

  testWidgets('02-7에서 달을 누르면 기간만 그 달로 바뀌고 거래 수단·종류는 전체다', (tester) async {
    final snapshot = fixture('demo-ready');
    final spending = aggregate(snapshot);
    await pump(tester, transactions(snapshot));
    await tester.tap(find.byKey(const ValueKey('annual-summary')));
    await tester.pumpAndSettle();

    final target = spending.months[spending.months.length - 3];
    final id = '${target.year}-${target.month.toString().padLeft(2, '0')}';
    await tester.ensureVisible(find.byKey(ValueKey('annual-month-$id')));
    await tester.tap(find.byKey(ValueKey('annual-month-$id')));
    await tester.pumpAndSettle();

    expect(find.byType(AnnualSpendingScreen), findsNothing);
    expect(
      inKey('period-title', '${target.year}년 ${target.month}월'),
      findsOneWidget,
    );
    expect(inKey('chip-means', '전체 거래 수단'), findsOneWidget);
    expect(inKey('chip-type', '모든 내역'), findsOneWidget);
  });

  testWidgets('양 끝 달은 날짜 범위를, 자료 없는 달은 확인 불가를, 일부만 받은 달은 일부 내역을 보인다', (
    tester,
  ) async {
    final spending = crafted(
      [
        spend('a1', 100000, BusinessDate(2026, 8, 10)),
        purchase('c1', 30000, BusinessDate(2026, 7, 5)),
      ],
      accountGaps: [(BusinessDate(2026, 6, 1), BusinessDate(2026, 6, 30))],
      cardGaps: [
        (BusinessDate(2026, 6, 1), BusinessDate(2026, 6, 30)),
        (BusinessDate(2026, 7, 20), BusinessDate(2026, 7, 31)),
      ],
    );
    await pump(
      tester,
      AnnualSpendingScreen(
        spending: spending,
        snapshot: fixture('demo-ready'),
        transactions: const [],
      ),
    );

    expect(inKey('annual-month-note-2026-11', '5일까지'), findsOneWidget);
    expect(inKey('annual-month-note-2025-11', '6일부터'), findsOneWidget);
    expect(inKey('annual-month-amount-2026-06', '확인 불가'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('annual-month-partial-2026-07')),
      findsOneWidget,
    );
    expect(inKey('annual-month-amount-2026-07', '30,000원'), findsOneWidget);
    expect(inKey('annual-month-amount-2026-08', '100,000원'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('annual-month-partial-2026-08')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('annual-band-partial')), findsOneWidget);
    expect(find.text('일부 거래 내역만 확인할 수 있어요'), findsOneWidget);
    expect(find.byKey(const ValueKey('annual-partial')), findsOneWidget);
  });

  testWidgets('일부 자료면 02-4 요약 금액 옆에 일부 내역 라벨을 붙인다', (tester) async {
    final snapshot = fixture('demo-ready');
    final json = jsonDecode(
      File('assets/fixtures/demo-ready.json').readAsStringSync(),
    ) as Map<String, Object?>;
    final coverage = (json['coverage']! as List).cast<Map<String, Object?>>();
    coverage.first
      ..['status'] = 'partial'
      ..['missingRanges'] = [
        {'start': '2026-06-01', 'end': '2026-06-30'},
      ];
    expect(snapshot.coverage, isNotEmpty);
    await pump(tester, transactions(FinancialSnapshot.fromJson(json)));
    expect(
      find.byKey(const ValueKey('annual-summary-partial')),
      findsOneWidget,
    );
  });

  testWidgets('음수 달은 완전·일부 자료에 맞는 설명 한 줄을, 양수·0원·확인 불가 달은 설명을 두지 않는다', (
    tester,
  ) async {
    final spending = crafted(
      [
        purchase('p0', 50000, BusinessDate(2026, 3, 2)),
        refund('r1', 'p0', 12000, BusinessDate(2026, 9, 14)),
        purchase('p1', 40000, BusinessDate(2026, 2, 3)),
        refund('r2', 'p1', 8500, BusinessDate(2026, 7, 5)),
        spend('a1', 100000, BusinessDate(2026, 8, 10)),
      ],
      accountGaps: [(BusinessDate(2026, 6, 1), BusinessDate(2026, 6, 30))],
      cardGaps: [
        (BusinessDate(2026, 6, 1), BusinessDate(2026, 6, 30)),
        (BusinessDate(2026, 7, 20), BusinessDate(2026, 7, 31)),
      ],
    );
    await pump(
      tester,
      AnnualSpendingScreen(
        spending: spending,
        snapshot: fixture('demo-ready'),
        transactions: const [],
      ),
    );

    expect(inKey('annual-month-amount-2026-09', '−12,000원'), findsOneWidget);
    expect(
      inKey('annual-month-negative-2026-09', '이 달에는 쓴 돈보다 돌려받은 돈이 많아요.'),
      findsOneWidget,
    );
    expect(inKey('annual-month-amount-2026-07', '−8,500원'), findsOneWidget);
    expect(
      inKey(
        'annual-month-negative-2026-07',
        '이 달에 확인된 내역에서는 쓴 돈보다 돌려받은 돈이 많아요.',
      ),
      findsOneWidget,
    );
    for (final id in ['2026-08', '2026-10', '2026-06']) {
      expect(find.byKey(ValueKey('annual-month-negative-$id')), findsNothing);
    }
    expect(inKey('annual-month-amount-2026-10', '0원'), findsOneWidget);
    expect(find.byKey(const ValueKey('annual-negative')), findsNothing);
  });

  testWidgets('연간 합계가 음수면 기간 설명 한 줄을 둔다', (tester) async {
    final complete = crafted([
      purchase('p0', 5000, BusinessDate(2025, 10, 2)),
      refund('r1', 'p0', 5000, BusinessDate(2026, 9, 14)),
    ]);
    expect(complete.netKrw, -5000);
    await pump(
      tester,
      AnnualSpendingScreen(
        spending: complete,
        snapshot: fixture('demo-ready'),
        transactions: const [],
      ),
    );
    expect(
      inKey('annual-negative', '이 기간에는 쓴 돈보다 돌려받은 돈이 많아요.'),
      findsOneWidget,
    );

    final partial = crafted(
      [
        purchase('p0', 5000, BusinessDate(2025, 10, 2)),
        refund('r1', 'p0', 5000, BusinessDate(2026, 9, 14)),
      ],
      cardGaps: [(BusinessDate(2026, 6, 1), BusinessDate(2026, 6, 30))],
    );
    await pump(
      tester,
      AnnualSpendingScreen(
        spending: partial,
        snapshot: fixture('demo-ready'),
        transactions: const [],
      ),
    );
    expect(
      inKey('annual-negative', '이 기간에 확인된 내역에서는 쓴 돈보다 돌려받은 돈이 많아요.'),
      findsOneWidget,
    );
  });

  testWidgets('분류 확인 필요는 건수·금액을 보이고 펼친 거래를 누르면 거래 상세를 연다', (tester) async {
    final snapshot = fixture('demo-life');
    final spending = aggregate(snapshot);
    expect(spending.unclassifiedCount, greaterThan(0));
    await pump(
      tester,
      AnnualSpendingScreen(
        spending: spending,
        snapshot: snapshot,
        transactions: snapshot.transactions!,
      ),
    );

    expect(
      inKey(
        'annual-unclassified-total',
        '${spending.unclassifiedCount}건 · ${formatKrw(spending.unclassifiedKrw)}',
      ),
      findsOneWidget,
    );
    expect(find.text('아직 분류되지 않은 출금이에요. 소비 합계에는 포함하지 않았어요.'), findsOneWidget);
    final first = spending.reviews.firstWhere(
      (r) => r.reason == SpendingReviewReason.unclassified,
    );
    expect(
      find.byKey(ValueKey('annual-unclassified-${first.transactionId}')),
      findsNothing,
    );

    await tester.ensureVisible(
      find.byKey(const ValueKey('annual-unclassified')),
    );
    await tester.tap(find.byKey(const ValueKey('annual-unclassified')));
    await tester.pumpAndSettle();
    final row = find.byKey(
      ValueKey('annual-unclassified-${first.transactionId}'),
    );
    expect(row, findsOneWidget);

    await tester.ensureVisible(row);
    await tester.tap(row);
    await tester.pumpAndSettle();
    expect(find.byType(TransactionDetailSheet), findsOneWidget);
  });

  testWidgets('분류 확인 필요만 있으면 일부 내역 라벨과 안내 띠를 두지 않는다', (tester) async {
    final spending = crafted([
      spend('a1', 100000, BusinessDate(2026, 8, 10)),
      unclassified('u1', 12000, BusinessDate(2026, 8, 3)),
    ]);
    expect(spending.completeness, SpendingCompleteness.partial);
    await show(tester, spending);
    expect(find.byKey(const ValueKey('annual-band-partial')), findsNothing);
    expect(find.byKey(const ValueKey('annual-partial')), findsNothing);
    expect(
      find.byKey(const ValueKey('annual-month-partial-2026-08')),
      findsNothing,
    );
    expect(inKey('annual-month-amount-2026-08', '100,000원'), findsOneWidget);
    expect(inKey('annual-unclassified-total', '1건 · 12,000원'), findsOneWidget);

    await pump(
      tester,
      AnnualSpendingSummaryRow(spending: spending, onTap: () {}),
    );
    expect(find.byKey(const ValueKey('annual-summary-partial')), findsNothing);
  });

  testWidgets('펼친 분류 확인 필요는 최근 날짜부터 보여준다', (tester) async {
    final spending = crafted([
      unclassified('u1', 12000, BusinessDate(2026, 8, 3)),
      unclassified('u2', 8000, BusinessDate(2025, 12, 26)),
      unclassified('u3', 5000, BusinessDate(2026, 9, 1)),
    ]);
    await show(tester, spending);
    await tester.ensureVisible(
      find.byKey(const ValueKey('annual-unclassified')),
    );
    await tester.tap(find.byKey(const ValueKey('annual-unclassified')));
    await tester.pumpAndSettle();

    double top(String id) =>
        tester.getTopLeft(find.byKey(ValueKey('annual-unclassified-$id'))).dy;
    expect(top('u3'), lessThan(top('u1')));
    expect(top('u1'), lessThan(top('u2')));
    expect(find.textContaining('12월 26일 출금'), findsOneWidget);
    expect(find.textContaining('9월 1일 출금'), findsOneWidget);
  });

  testWidgets('받지 못한 구간과 분류 확인 필요가 함께 있으면 빠진 달에만 라벨을 붙이고 빠진 수단·기간을 안내한다', (
    tester,
  ) async {
    final spending = crafted(
      [
        purchase('c1', 30000, BusinessDate(2026, 7, 5)),
        spend('a1', 100000, BusinessDate(2026, 8, 10)),
        unclassified('u1', 12000, BusinessDate(2026, 8, 3)),
      ],
      cardGaps: [(BusinessDate(2026, 7, 20), BusinessDate(2026, 7, 31))],
    );
    await show(tester, spending);
    expect(find.text('일부 거래 내역만 확인할 수 있어요'), findsOneWidget);
    expect(find.byKey(const ValueKey('annual-partial')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('annual-month-partial-2026-07')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('annual-month-partial-2026-08')),
      findsNothing,
    );
    expect(find.byKey(const ValueKey('annual-unclassified')), findsOneWidget);

    await pump(
      tester,
      AnnualSpendingSummaryRow(spending: spending, onTap: () {}),
    );
    expect(
      find.byKey(const ValueKey('annual-summary-partial')),
      findsOneWidget,
    );
  });

  testWidgets('조회 구간은 모두 받았지만 원거래를 확보하지 못하면 원거래 문구로 안내한다', (tester) async {
    final spending = crafted([
      spend('a1', 100000, BusinessDate(2026, 8, 10)),
      refund('r1', 'missing-original', 9000, BusinessDate(2026, 9, 14)),
    ]);
    expect(spending.gaps, isEmpty);
    await show(tester, spending);
    expect(find.text('일부 거래의 원래 결제 내역을 확인할 수 없어요'), findsOneWidget);
    expect(find.text('일부 거래 내역만 확인할 수 있어요'), findsNothing);
    expect(
      find.byKey(const ValueKey('annual-month-partial-2026-09')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('annual-month-partial-2026-08')),
      findsNothing,
    );
  });

  testWidgets('분류 확인 필요만 있는 음수 달은 라벨 없이 확인된 내역 기준 설명을 둔다', (tester) async {
    final spending = crafted([
      purchase('p0', 50000, BusinessDate(2026, 3, 2)),
      refund('r1', 'p0', 12000, BusinessDate(2026, 9, 14)),
      unclassified('u1', 3000, BusinessDate(2026, 9, 20)),
    ]);
    await show(tester, spending);
    expect(inKey('annual-month-amount-2026-09', '−12,000원'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('annual-month-partial-2026-09')),
      findsNothing,
    );
    expect(
      inKey(
        'annual-month-negative-2026-09',
        '이 달에 확인된 내역에서는 쓴 돈보다 돌려받은 돈이 많아요.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('분류 확인 필요가 없으면 그 줄을 두지 않는다', (tester) async {
    final snapshot = fixture('demo-ready');
    final spending = aggregate(snapshot);
    expect(spending.unclassifiedCount, 0);
    await pump(
      tester,
      AnnualSpendingScreen(
        spending: spending,
        snapshot: snapshot,
        transactions: snapshot.transactions!,
      ),
    );
    expect(find.byKey(const ValueKey('annual-unclassified')), findsNothing);
  });
}

/// 수집 상태를 [state]에 고정한 거래 수집. 페이지를 받지 않는다.
class _FixedFeed extends TransactionFeed {
  /// [snapshot] 기준으로 상태 [state]에 머무는 수집을 만든다.
  _FixedFeed(FinancialSnapshot snapshot, this.state)
    : super(snapshot: snapshot);

  final TxLoad state;

  /// 받지 않고 [state]로 둔다.
  @override
  Future<void> collect() async {
    load = state;
  }
}

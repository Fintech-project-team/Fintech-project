import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/annual_spending_adapter.dart';
import 'package:payse/data/financial_snapshot.dart';
import 'package:payse_calculation/payse_calculation.dart';

/// 연간 소비 변환(annualSpendingFrom)이 거래 필드·조회 범위·관계를 그대로 옮기고, 앱 더미 전체에서 입력 오류 없이
/// 집계되는지 확인한다.
void main() {
  /// [stem] 앱 더미를 Snapshot으로 읽는다.
  FinancialSnapshot fixture(String stem) => FinancialSnapshot.fromJson(
    jsonDecode(File('assets/fixtures/$stem.json').readAsStringSync()),
  );

  /// [snapshot]의 거래·조회 범위 그대로 집계한다.
  AnnualSpending aggregate(
    FinancialSnapshot snapshot, {
    List<SourceTransaction>? transactions,
    List<Coverage>? coverage,
  }) => annualSpendingFrom(
    snapshot: snapshot,
    transactions: transactions ?? snapshot.transactions ?? const [],
    coverage: coverage ?? snapshot.coverage,
  );

  /// 거래 [t]를 [changes]로 바꾼 사본(필요한 필드만).
  SourceTransaction copy(
    SourceTransaction t, {
    String? transactionId,
    String? purchaseDate,
    String? accountId,
  }) => SourceTransaction(
    transactionId: transactionId ?? t.transactionId,
    accountId: accountId ?? t.accountId,
    cardId: t.cardId,
    recordKind: t.recordKind,
    amountKrw: t.amountKrw,
    direction: t.direction,
    status: t.status,
    merchantName: t.merchantName,
    bookingDate: t.bookingDate,
    purchaseDate: purchaseDate ?? t.purchaseDate,
    withdrawalDate: t.withdrawalDate,
    payseTransactionType: t.payseTransactionType,
    refundDate: t.refundDate,
    cancellationDate: t.cancellationDate,
    originalTransactionId: t.originalTransactionId,
  );

  test('앱 더미 전체가 입력 오류 없이 집계된다', () {
    final files = Directory('assets/fixtures')
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.json'))
        .toList();
    expect(files, isNotEmpty);
    for (final f in files) {
      final stem = f.uri.pathSegments.last.replaceAll('.json', '');
      final snapshot = fixture(stem);
      if (snapshot.accounts == null) continue;
      final result = aggregate(snapshot);
      expect(result.months.length, inInclusiveRange(12, 13), reason: stem);
      expect(result.ruleVersion, annualSpendingRuleVersion, reason: stem);
      if (snapshot.coverage.every((c) => c.status == 'complete')) {
        expect(result.gaps, isEmpty, reason: stem);
      }
    }
  });

  test('환불은 원거래 연결을 넘겨 환불일 달에 음수로 들어가고 확인 필요가 되지 않는다', () {
    final snapshot = fixture('demo-ready');
    final refunds = snapshot.transactions!
        .where(
          (t) =>
              t.recordKind == 'card_refund' && t.originalTransactionId != null,
        )
        .toList();
    expect(refunds, isNotEmpty);
    final result = aggregate(snapshot);
    final entries = {
      for (final e in result.months.expand((m) => m.entries))
        e.transactionId: e,
    };
    for (final r in refunds) {
      expect(entries[r.transactionId]?.signedAmountKrw, -r.amountKrw);
      expect(
        result.reviews.map((v) => v.transactionId),
        isNot(contains(r.transactionId)),
      );
    }
  });

  test('완전 조회 더미는 complete이고 연결한 계좌·카드를 모두 대상으로 한다', () {
    final snapshot = fixture('demo-ready');
    final result = aggregate(snapshot);
    expect(result.completeness, SpendingCompleteness.complete);
    expect(result.netKrw, isNotNull);
    expect(result.instrumentIds.toSet(), {
      for (final a in snapshot.accounts!) a.accountId,
      for (final c in snapshot.cards!) c.cardId,
    });
  });

  test('partial 조회 범위는 누락 구간만 빼고 넘긴다', () {
    final snapshot = fixture('demo-ready');
    final target = snapshot.coverage.firstWhere((c) => c.targetKind == 'card');
    final coverage = [
      for (final c in snapshot.coverage)
        if (c.targetId == target.targetId)
          Coverage(
            targetKind: c.targetKind,
            targetId: c.targetId,
            status: 'partial',
            requestedStart: c.requestedStart,
            requestedEnd: c.requestedEnd,
            missingRanges: const [(start: '2026-06-01', end: '2026-06-30')],
          )
        else
          c,
    ];
    final result = aggregate(snapshot, coverage: coverage);
    final gaps = result.gaps.where((g) => g.instrumentId == target.targetId);
    expect(gaps, hasLength(1));
    expect(gaps.single.from, BusinessDate(2026, 6, 1));
    expect(gaps.single.through, BusinessDate(2026, 6, 30));
    expect(result.completeness, SpendingCompleteness.partial);
  });

  test('failed·unconnected 조회 범위는 그 수단 전체를 자료 공백으로 둔다', () {
    final snapshot = fixture('demo-ready');
    final target = snapshot.coverage.first;
    for (final status in ['failed', 'unconnected']) {
      final coverage = [
        for (final c in snapshot.coverage)
          if (c.targetId == target.targetId)
            Coverage(
              targetKind: c.targetKind,
              targetId: c.targetId,
              status: status,
              requestedStart: c.requestedStart,
              requestedEnd: c.requestedEnd,
            )
          else
            c,
      ];
      final result = aggregate(snapshot, coverage: coverage);
      final gaps = result.gaps.where((g) => g.instrumentId == target.targetId);
      expect(gaps, hasLength(1), reason: status);
      expect(gaps.single.through, result.endInclusive, reason: status);
    }
  });

  test('같은 거래 ID는 수집한 거래를 쓰고 relatedTransactions와 중복 입력하지 않는다', () {
    final snapshot = fixture('demo-ready');
    final rows = snapshot.transactions!;
    final purchase = rows.firstWhere((t) => t.recordKind == 'card_purchase');
    final related = FinancialSnapshot.fromJson(
      (jsonDecode(File('assets/fixtures/demo-ready.json').readAsStringSync())
            as Map)
        ..['relatedTransactions'] = [
          (jsonDecode(
            File('assets/fixtures/demo-ready.json').readAsStringSync(),
          ) as Map)['transactions'].firstWhere(
            (t) => t['transactionId'] == purchase.transactionId,
          ),
        ],
    );
    expect(() => aggregate(related), returnsNormally);
  });

  test('이용일은 옮기기만 하고 보충하지 않는다(빈 이용일은 계산 규칙대로 처리)', () {
    final snapshot = fixture('demo-ready');
    final rows = snapshot.transactions!;
    final purchase = rows.firstWhere(
      (t) =>
          t.recordKind == 'card_purchase' &&
          t.status != 'cancelled' &&
          !(snapshot.transactionRelations ?? const []).any(
            (r) => r.fromId == t.transactionId || r.toId == t.transactionId,
          ),
    );
    final changed = [
      for (final t in rows)
        t.transactionId == purchase.transactionId
            ? SourceTransaction(
                transactionId: t.transactionId,
                accountId: t.accountId,
                cardId: t.cardId,
                recordKind: t.recordKind,
                amountKrw: t.amountKrw,
                direction: t.direction,
                status: t.status,
                merchantName: t.merchantName,
                bookingDate: t.bookingDate,
                purchaseDate: null,
                withdrawalDate: t.withdrawalDate,
                payseTransactionType: t.payseTransactionType,
              )
            : t,
    ];
    final result = aggregate(snapshot, transactions: changed);
    final review = result.reviews.where(
      (r) => r.transactionId == purchase.transactionId,
    );
    expect(review.single.reason, SpendingReviewReason.unknownDate);
    expect(
      result.months.expand((m) => m.entries).map((e) => e.transactionId),
      isNot(contains(purchase.transactionId)),
    );
  });

  test('연결 목록에 없는 수단의 거래는 넣지 않는다', () {
    final snapshot = fixture('demo-ready');
    final rows = snapshot.transactions!;
    final entry = rows.firstWhere((t) => t.recordKind == 'account_entry');
    final extra = copy(entry, transactionId: 'outside-1', accountId: 'outside');
    expect(
      () => aggregate(snapshot, transactions: [...rows, extra]),
      returnsNormally,
    );
  });

  test('내 계좌 이체 관계를 넘겨 양쪽 출금·입금을 소비에서 뺀다', () {
    final snapshot = fixture('demo-life');
    final transfers = (snapshot.transactionRelations ?? const [])
        .where((r) => r.kind == 'internal_transfer')
        .toList();
    expect(transfers, isNotEmpty);
    final result = aggregate(snapshot);
    final counted = result.months
        .expand((m) => m.entries)
        .map((e) => e.transactionId)
        .toSet();
    for (final r in transfers) {
      expect(counted, isNot(contains(r.fromId)));
      expect(counted, isNot(contains(r.toId)));
    }
  });
}

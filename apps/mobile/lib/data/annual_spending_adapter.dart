import 'package:payse_calculation/payse_calculation.dart' as calc;

import 'financial_snapshot.dart';

/// 한 거래 수집 결과로 연간·월별 순소비를 집계한다. 금액·날짜를 보정하거나 화면에서 계산하지 않고, 거래 필드를 이름
/// 그대로 계산 패키지 입력으로 옮겨 [calc.aggregateAnnualSpending] 결과를 그대로 돌려준다.
///
/// [snapshot]·[transactions]·[coverage]는 같은 수집 결과(TransactionFeed의 snapshot·all·coverage)여야 한다.
/// 연결 목록(계좌·카드)에 없는 수단의 거래와 조회 범위, 접근 제한으로 수단 ID가 빠진 거래는 '연결한 계좌·카드' 밖이라
/// 넣지 않는다. 조회 범위는 complete면 요청 구간 전체, partial이면 missingRanges를 뺀 나머지만 완전 조회로 넘기고,
/// failed·unconnected는 완전 조회 구간이 없다. 같은 거래 ID는 [transactions] 쪽을 쓰고 relatedTransactions는 빠진
/// 원거래·짝 거래 보충에만 쓴다. 입력 값 검사 위반은 CalculationInputException으로 그대로 던진다.
///
/// @created 2026-12-11
/// @usedBy _TransactionsScreenState._annual
calc.AnnualSpending annualSpendingFrom({
  required FinancialSnapshot snapshot,
  required List<SourceTransaction> transactions,
  required List<Coverage> coverage,
}) {
  final accountIds = {
    for (final a in snapshot.accounts ?? const <Account>[]) a.accountId,
  };
  final cardIds = {
    for (final c in snapshot.cards ?? const <PaymentCard>[]) c.cardId,
  };

  final rows = <String, SourceTransaction>{};
  for (final t in [...transactions, ...?snapshot.relatedTransactions]) {
    rows.putIfAbsent(t.transactionId, () => t);
  }

  return calc.aggregateAnnualSpending(
    calc.AnnualSpendingInput(
      context: calc.CalculationContext(
        dataVersion: snapshot.dataVersion,
        sourceVersion: snapshot.sourceVersion,
        ruleVersion: snapshot.ruleVersion,
        asOf: snapshot.asOf,
        inputRevision: 0,
      ),
      instrumentIds: {...accountIds, ...cardIds},
      transactions: [
        for (final t in rows.values)
          if (_connected(t, accountIds, cardIds)) _transaction(t),
      ],
      coverage: [
        for (final c in coverage)
          if ((c.targetKind == 'account' ? accountIds : cardIds).contains(
            c.targetId,
          ))
            ..._completeRanges(c),
      ],
      relations: [
        for (final r in snapshot.transactionRelations ?? const [])
          calc.SpendingRelation(
            kind: r.kind == 'card_account_pair'
                ? calc.SpendingRelationKind.cardAccountPair
                : calc.SpendingRelationKind.internalTransfer,
            fromId: r.fromId,
            toId: r.toId,
          ),
      ],
    ),
  );
}

/// 거래 [t]의 수단이 연결 목록에 있으면 true다. 계좌 기록은 계좌, 카드 기록은 카드 ID로 본다.
///
/// @created 2026-12-11
/// @usedBy annualSpendingFrom
bool _connected(
  SourceTransaction t,
  Set<String> accountIds,
  Set<String> cardIds,
) => t.recordKind == 'account_entry'
    ? accountIds.contains(t.accountId)
    : cardIds.contains(t.cardId);

/// 원천 거래 [t]를 이름 그대로 계산 입력으로 옮긴다. 날짜 형식 위반은 CalculationInputException이다.
///
/// @created 2026-12-11
/// @usedBy annualSpendingFrom
calc.SpendingTransaction _transaction(SourceTransaction t) {
  calc.BusinessDate? day(String? text, String field) => text == null
      ? null
      : calc.BusinessDate.parse(text, 'spending.${t.transactionId}.$field');

  return calc.SpendingTransaction(
    transactionId: t.transactionId,
    recordKind: switch (t.recordKind) {
      'account_entry' => calc.SpendingRecordKind.accountEntry,
      'card_purchase' => calc.SpendingRecordKind.cardPurchase,
      'card_refund' => calc.SpendingRecordKind.cardRefund,
      _ => calc.SpendingRecordKind.cardCancellation,
    },
    direction: t.direction == 'in'
        ? calc.SpendingDirection.inflow
        : calc.SpendingDirection.outflow,
    status: switch (t.status) {
      'approved' => calc.SpendingStatus.approved,
      'posted' => calc.SpendingStatus.posted,
      'cancelled' => calc.SpendingStatus.cancelled,
      _ => calc.SpendingStatus.unknown,
    },
    amountKrw: t.amountKrw,
    accountId: t.recordKind == 'account_entry' ? t.accountId : null,
    cardId: t.recordKind == 'account_entry' ? null : t.cardId,
    purchaseDate: day(t.purchaseDate, 'purchaseDate'),
    withdrawalDate: day(t.withdrawalDate, 'withdrawalDate'),
    refundDate: day(t.refundDate, 'refundDate'),
    cancellationDate: day(t.cancellationDate, 'cancellationDate'),
    bookingDate: day(t.bookingDate, 'bookingDate'),
    originalTransactionId: t.originalTransactionId,
    type: switch (t.payseTransactionType) {
      'expense' => calc.SpendingType.expense,
      'income' => calc.SpendingType.income,
      'internal_transfer' => calc.SpendingType.internalTransfer,
      'card_payment' => calc.SpendingType.cardPayment,
      _ => null,
    },
  );
}

/// 조회 범위 [c]에서 완전히 조회한 구간들을 만든다. complete는 요청 구간 전체, partial은 missingRanges를 뺀 나머지,
/// failed·unconnected 등 그 밖은 없음이다. 누락 구간은 요청 구간 안의 양 끝 포함 날짜다.
///
/// @created 2026-12-11
/// @usedBy annualSpendingFrom
List<calc.SpendingCoverage> _completeRanges(Coverage c) {
  final path = 'spendingCoverage.${c.targetId}';
  final start = calc.BusinessDate.parse(c.requestedStart, path);
  final end = calc.BusinessDate.parse(c.requestedEnd, path);
  calc.SpendingCoverage range(calc.BusinessDate from, calc.BusinessDate to) =>
      calc.SpendingCoverage(
        instrumentId: c.targetId,
        from: from,
        through: to,
        complete: true,
      );

  if (c.status == 'complete') return [range(start, end)];
  if (c.status != 'partial') return const [];

  final missing = [
    for (final m in c.missingRanges)
      (
        from: calc.BusinessDate.parse(m.start, path),
        to: calc.BusinessDate.parse(m.end, path),
      ),
  ]..sort((a, b) => a.from.compareTo(b.from));
  final out = <calc.SpendingCoverage>[];
  var next = start;
  for (final m in missing) {
    if (m.from.isAfter(next)) {
      final to = m.from.addDays(-1);
      out.add(range(next, to.isAfter(end) ? end : to));
    }
    final after = m.to.addDays(1);
    if (after.isAfter(next)) next = after;
    if (next.isAfter(end)) return out;
  }
  if (!next.isAfter(end)) out.add(range(next, end));
  return out;
}

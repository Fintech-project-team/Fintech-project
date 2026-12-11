import 'package:flutter_test/flutter_test.dart';
import 'package:payse_calculation/payse_calculation.dart';

import 'support.dart';

/// 테스트 날짜 문자열을 업무 날짜로 읽는다. null은 그대로 둔다.
///
/// @created 2026-12-10
/// @usedBy accountOut, cardBuy, cardRefund, cardCancel
BusinessDate? day(String? text) =>
    text == null ? null : BusinessDate.parse(text, 'test.date');

/// 계좌 출금 기록을 만든다. 기본 분류는 지출, 기본 계좌는 acc-a다.
///
/// @created 2026-12-10
/// @usedBy annual_spending_test main
SpendingTransaction accountOut(
  String id,
  String? withdrawal,
  int amount, {
  String account = 'acc-a',
  SpendingType? type = SpendingType.expense,
  SpendingStatus status = SpendingStatus.posted,
  SpendingDirection direction = SpendingDirection.outflow,
}) => SpendingTransaction(
  transactionId: id,
  recordKind: SpendingRecordKind.accountEntry,
  direction: direction,
  status: status,
  amountKrw: amount,
  accountId: account,
  withdrawalDate: day(withdrawal),
  type: type,
);

/// 카드 구매 기록을 만든다. 기본 카드는 card-a, 기본 분류는 지출이다.
///
/// @created 2026-12-10
/// @usedBy annual_spending_test main
SpendingTransaction cardBuy(
  String id,
  String? purchase,
  int amount, {
  SpendingType? type = SpendingType.expense,
  SpendingStatus status = SpendingStatus.posted,
  String? withdrawal,
}) => SpendingTransaction(
  transactionId: id,
  recordKind: SpendingRecordKind.cardPurchase,
  direction: SpendingDirection.outflow,
  status: status,
  amountKrw: amount,
  cardId: 'card-a',
  purchaseDate: day(purchase),
  withdrawalDate: day(withdrawal),
  type: type,
);

/// 카드 환불 기록을 만든다. [original]은 원구매 ID다.
///
/// @created 2026-12-10
/// @usedBy annual_spending_test main
SpendingTransaction cardRefund(
  String id,
  String? refund,
  int amount, {
  String? original,
  SpendingType? type = SpendingType.expense,
}) => SpendingTransaction(
  transactionId: id,
  recordKind: SpendingRecordKind.cardRefund,
  direction: SpendingDirection.inflow,
  status: SpendingStatus.posted,
  amountKrw: amount,
  cardId: 'card-a',
  refundDate: day(refund),
  originalTransactionId: original,
  type: type,
);

/// 카드 승인 취소 기록을 만든다. [original]은 취소된 원구매 ID다.
///
/// @created 2026-12-10
/// @usedBy annual_spending_test main
SpendingTransaction cardCancel(
  String id,
  String? cancelled,
  int amount, {
  String? original,
  SpendingStatus status = SpendingStatus.approved,
}) => SpendingTransaction(
  transactionId: id,
  recordKind: SpendingRecordKind.cardCancellation,
  direction: SpendingDirection.inflow,
  status: status,
  amountKrw: amount,
  cardId: 'card-a',
  cancellationDate: day(cancelled),
  originalTransactionId: original,
  type: SpendingType.expense,
);

/// 수단 [instrument]의 [from]~[through] 조회 구간을 만든다.
///
/// @created 2026-12-10
/// @usedBy spendingInput, annual_spending_test main
SpendingCoverage covered(
  String instrument,
  String from,
  String through, {
  bool complete = true,
}) => SpendingCoverage(
  instrumentId: instrument,
  from: day(from)!,
  through: day(through)!,
  complete: complete,
);

/// 연간 집계 입력을 만든다. 조회 구간을 주지 않으면 모든 수단이 1년 완전 조회다.
///
/// @created 2026-12-10
/// @usedBy annual_spending_test main
AnnualSpendingInput spendingInput(
  List<SpendingTransaction> rows, {
  String asOf = '2026-12-10T12:00:00+09:00',
  List<String> instruments = const ['acc-a', 'acc-b', 'card-a'],
  List<SpendingCoverage>? coverage,
  List<SpendingRelation> relations = const [],
}) => AnnualSpendingInput(
  context: context(asOf),
  instrumentIds: instruments,
  transactions: rows,
  coverage:
      coverage ??
      [
        for (final instrument in instruments)
          SpendingCoverage(
            instrumentId: instrument,
            from: BusinessDate(2020, 1, 1),
            through: context(asOf).businessDate,
            complete: true,
          ),
      ],
  relations: relations,
);

/// [year]년 [month]월 결과를 찾는다.
///
/// @created 2026-12-10
/// @usedBy annual_spending_test main
MonthlySpending monthOf(AnnualSpending result, int year, int month) =>
    result.months.singleWhere((row) => row.year == year && row.month == month);

void main() {
  test('asOf가 월 중간이면 13개 달력 월과 양 끝 부분 월을 돌려준다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        accountOut('before', '2025-12-10', 70000),
        accountOut('first', '2025-12-11', 10000),
        accountOut('last', '2026-12-10', 20000),
      ]),
    );

    expect(result.startExclusive.toString(), '2025-12-10');
    expect(result.endInclusive.toString(), '2026-12-10');
    expect(result.months, hasLength(13));
    final first = result.months.first;
    expect([first.year, first.month], [2025, 12]);
    expect(first.firstDate.toString(), '2025-12-11');
    expect(first.partialMonth, isTrue);
    expect(first.netKrw, 10000);
    expect(first.completeness, SpendingCompleteness.complete);
    final last = result.months.last;
    expect(last.lastDate.toString(), '2026-12-10');
    expect(last.partialMonth, isTrue);
    expect(last.netKrw, 20000);
    expect(monthOf(result, 2026, 6).partialMonth, isFalse);
    expect(result.netKrw, 30000);
    expect(result.completeness, SpendingCompleteness.complete);
  });

  test('2월 29일 asOf는 1년 전 2월 말일을 시작 경계로 쓴다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        accountOut('edge', '2023-02-28', 50000),
        accountOut('in', '2023-03-01', 10000),
      ], asOf: '2024-02-29T12:00:00+09:00'),
    );

    expect(result.startExclusive.toString(), '2023-02-28');
    expect(result.months, hasLength(12));
    expect(result.months.first.partialMonth, isFalse);
    expect(result.netKrw, 10000);
  });

  test('계좌 직접 출금은 출금일을 사용일로 보고 대체 표시를 붙이지 않는다', () {
    final result = aggregateAnnualSpending(
      spendingInput([accountOut('rent', '2026-03-05', 500000)]),
    );

    final entry = monthOf(result, 2026, 3).entries.single;
    expect(entry.date.toString(), '2026-03-05');
    expect(entry.dateBasis, SpendingDateBasis.purchase);
    expect(result.withdrawalFallbackEntries, isEmpty);
  });

  test('이용일 없는 카드 구매는 짝 계좌 출금일로 대신 세고 근거를 남긴다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        [cardBuy('buy', null, 30000), accountOut('debit', '2026-04-02', 30000)],
        relations: [
          SpendingRelation(
            kind: SpendingRelationKind.cardAccountPair,
            fromId: 'buy',
            toId: 'debit',
          ),
        ],
      ),
    );

    final entry = monthOf(result, 2026, 4).entries.single;
    expect(entry.transactionId, 'buy');
    expect(entry.dateBasis, SpendingDateBasis.withdrawalFallback);
    expect(entry.evidenceIds, ['buy', 'debit']);
    expect(result.withdrawalFallbackEntries.single.transactionId, 'buy');
    expect(result.netKrw, 30000);
  });

  test('짝 계좌 없이 카드 자체 출금일만 있는 구매는 대신 세지 않고 날짜 미상이다', () {
    final result = aggregateAnnualSpending(
      spendingInput([cardBuy('credit', null, 40000, withdrawal: '2026-05-14')]),
    );

    expect(monthOf(result, 2026, 5).entries, isEmpty);
    expect(result.withdrawalFallbackEntries, isEmpty);
    final review = result.reviews.single;
    expect(review.reason, SpendingReviewReason.unknownDate);
    expect(review.date, isNull);
  });

  test('체크카드 짝은 이용일 달에 한 번, 관계 없는 같은 금액 두 건은 두 번 센다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        [
          cardBuy('check', '2026-01-31', 12000),
          accountOut('check-debit', '2026-02-01', 12000),
          cardBuy('lunch', '2026-05-07', 9000),
          accountOut('lunch-other', '2026-05-07', 9000),
        ],
        relations: [
          SpendingRelation(
            kind: SpendingRelationKind.cardAccountPair,
            fromId: 'check-debit',
            toId: 'check',
          ),
        ],
      ),
    );

    expect(monthOf(result, 2026, 1).netKrw, 12000);
    expect(monthOf(result, 2026, 1).entries.single.evidenceIds, [
      'check',
      'check-debit',
    ]);
    expect(monthOf(result, 2026, 2).netKrw, 0);
    expect(monthOf(result, 2026, 5).netKrw, 18000);
    expect(monthOf(result, 2026, 5).entries, hasLength(2));
  });

  test('카드대금 출금과 입금은 소비에서 빠진다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('shoes', '2026-06-03', 80000),
        accountOut('bill', '2026-07-15', 80000, type: SpendingType.cardPayment),
        accountOut(
          'salary',
          '2026-07-25',
          3000000,
          type: SpendingType.income,
          direction: SpendingDirection.inflow,
        ),
      ]),
    );

    expect(monthOf(result, 2026, 6).netKrw, 80000);
    expect(monthOf(result, 2026, 7).netKrw, 0);
    expect(result.netKrw, 80000);
  });

  test('TC-C05 포함 계좌 사이 이체는 분류가 없어도 양쪽 모두 소비와 근거에서 빠진다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        [
          accountOut('move-out', '2026-08-10', 100000, type: null),
          accountOut(
            'move-in',
            '2026-08-10',
            100000,
            account: 'acc-b',
            type: null,
            direction: SpendingDirection.inflow,
          ),
          accountOut('cafe', '2026-08-11', 5000),
        ],
        relations: [
          SpendingRelation(
            kind: SpendingRelationKind.internalTransfer,
            fromId: 'move-out',
            toId: 'move-in',
          ),
        ],
      ),
    );

    final august = monthOf(result, 2026, 8);
    expect(august.netKrw, 5000);
    expect(august.reviews, isEmpty);
    final evidence = [
      for (final month in result.months)
        for (final entry in month.entries) ...entry.evidenceIds,
    ];
    expect(evidence, isNot(contains('move-out')));
    expect(evidence, isNot(contains('move-in')));
    expect(result.completeness, SpendingCompleteness.complete);
  });

  test('관계 없는 미분류 계좌 출금만 확인 필요로 두고 미분류 카드 구매는 센다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        accountOut('other-bank', '2026-09-03', 700000, type: null),
        cardBuy('market', '2026-09-04', 40000, type: null),
      ]),
    );

    final september = monthOf(result, 2026, 9);
    expect(september.netKrw, 40000);
    expect(september.completeness, SpendingCompleteness.partial);
    final review = september.reviews.single;
    expect(review.reason, SpendingReviewReason.unclassified);
    expect(review.transactionId, 'other-bank');
    expect(review.amountKrw, 700000);
    expect(result.completeness, SpendingCompleteness.partial);
  });

  test('환불은 반영일 달에 음수로 한 번 넣고 원구매 달은 그대로 둔다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('coat', '2026-03-10', 100000),
        cardRefund('coat-back', '2026-04-02', 100000, original: 'coat'),
        cardRefund('old-back', '2026-04-03', 20000, original: 'missing'),
      ]),
    );

    expect(monthOf(result, 2026, 3).netKrw, 100000);
    final april = monthOf(result, 2026, 4);
    expect(april.netKrw, -120000);
    expect(april.entries.first.dateBasis, SpendingDateBasis.refund);
    expect(april.entries.first.evidenceIds, ['coat-back', 'coat']);
    expect(
      april.reviews.single.reason,
      SpendingReviewReason.unresolvedOriginal,
    );
    expect(april.reviews.single.transactionId, 'old-back');
    expect(result.netKrw, -20000);
  });

  test('기간 밖 원구매를 확보한 환불은 확인 필요 없이 반영한다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('old', '2025-11-20', 50000),
        cardRefund('old-back', '2026-01-05', 50000, original: 'old'),
      ]),
    );

    expect(monthOf(result, 2026, 1).netKrw, -50000);
    expect(result.reviews, isEmpty);
    expect(result.netKrw, -50000);
  });

  test('승인 취소는 원구매를 빼고 음수로 넣지 않으며 원거래를 모르면 확인 필요다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('full', '2026-05-01', 50000),
        cardCancel('full-cancel', '2026-05-01', 50000, original: 'full'),
        cardBuy('part', '2026-05-02', 30000),
        cardCancel('part-cancel', '2026-05-03', 10000, original: 'part'),
        cardCancel('nobody', '2026-05-04', 7000),
        cardCancel('lost', '2026-05-05', 8000, original: 'gone'),
      ]),
    );

    final may = monthOf(result, 2026, 5);
    expect(may.netKrw, 20000);
    expect(may.entries.single.transactionId, 'part');
    expect(may.entries.single.evidenceIds, ['part', 'part-cancel']);
    expect(may.reviews.map((row) => row.reason), [
      SpendingReviewReason.unresolvedOriginal,
      SpendingReviewReason.unlinkedCancellation,
    ]);
  });

  test('상태 미확인 구매와 날짜 미상 거래는 확인 필요, 취소 상태 구매는 넣지 않는다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('pending', '2026-10-01', 15000, status: SpendingStatus.unknown),
        cardBuy('void', '2026-10-02', 25000, status: SpendingStatus.cancelled),
        cardBuy('nodate', null, 9000),
      ]),
    );

    expect(monthOf(result, 2026, 10).netKrw, 0);
    expect(
      monthOf(result, 2026, 10).reviews.single.reason,
      SpendingReviewReason.unknownStatus,
    );
    final undated = result.reviews.singleWhere((row) => row.date == null);
    expect(undated.reason, SpendingReviewReason.unknownDate);
    expect(undated.transactionId, 'nodate');
    expect(result.completeness, SpendingCompleteness.partial);
  });

  test('수단 일부만 빠진 달은 확보분과 partial, 모두 빠진 달은 null, 소비 없는 완전 조회 달은 0원이다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        [accountOut('a-feb', '2026-02-10', 30000)],
        instruments: ['acc-a', 'card-a'],
        coverage: [
          covered('acc-a', '2025-12-11', '2026-02-28'),
          covered('acc-a', '2026-04-01', '2026-12-10'),
          covered('card-a', '2025-12-11', '2026-01-31'),
          covered('card-a', '2026-04-01', '2026-12-10'),
        ],
      ),
    );

    final february = monthOf(result, 2026, 2);
    expect(february.netKrw, 30000);
    expect(february.completeness, SpendingCompleteness.partial);
    expect(february.gaps.single.instrumentId, 'card-a');
    expect(february.gaps.single.from.toString(), '2026-02-01');
    final march = monthOf(result, 2026, 3);
    expect(march.netKrw, isNull);
    expect(march.completeness, SpendingCompleteness.unavailable);
    final may = monthOf(result, 2026, 5);
    expect(may.netKrw, 0);
    expect(may.completeness, SpendingCompleteness.complete);
    expect(result.netKrw, 30000);
    expect(result.completeness, SpendingCompleteness.partial);
  });

  test('1년 전체를 조회하지 못하면 연간 금액도 null이다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        const [],
        instruments: ['acc-a'],
        coverage: [
          covered('acc-a', '2025-12-11', '2026-12-10', complete: false),
        ],
      ),
    );

    expect(result.netKrw, isNull);
    expect(result.completeness, SpendingCompleteness.unavailable);
    expect(result.months.every((row) => row.netKrw == null), isTrue);
  });

  test('같은 입력이면 같은 결과를 같은 순서로 돌려준다', () {
    List<Object?> snapshot(AnnualSpending result) => [
      result.netKrw,
      for (final month in result.months) ...[
        month.netKrw,
        for (final entry in month.entries) ...[
          entry.transactionId,
          entry.signedAmountKrw,
          entry.date.toString(),
        ],
      ],
    ];
    final rows = [
      cardBuy('b', '2026-06-01', 2000),
      accountOut('a', '2026-06-01', 1000),
      cardBuy('c', '2026-02-01', 3000),
    ];

    final first = aggregateAnnualSpending(spendingInput(rows));
    final second = aggregateAnnualSpending(
      spendingInput(rows.reversed.toList()),
    );
    expect(snapshot(first), snapshot(second));
    expect(monthOf(first, 2026, 6).entries.map((row) => row.transactionId), [
      'a',
      'b',
    ]);
  });

  test('중복 ID·연결 밖 수단·asOf보다 늦은 원천은 입력 오류다', () {
    expect(
      () => spendingInput([
        accountOut('same', '2026-01-01', 1000),
        accountOut('same', '2026-01-02', 1000),
      ]),
      throwsA(isA<CalculationInputException>()),
    );
    expect(
      () => spendingInput([
        accountOut('x', '2026-01-01', 1000, account: 'acc-unknown'),
      ]),
      throwsA(isA<CalculationInputException>()),
    );
    expect(
      () => spendingInput([accountOut('future', '2026-12-11', 1000)]),
      throwsA(isA<CalculationInputException>()),
    );
  });
  test('모든 수단이 부분 조회여도 확보한 거래가 있으면 금액과 partial, 없으면 null이다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        [cardBuy('seen', '2026-06-10', 30000)],
        instruments: ['acc-a', 'card-a'],
        coverage: [
          covered('acc-a', '2025-12-11', '2026-12-10', complete: false),
          covered('card-a', '2025-12-11', '2026-12-10', complete: false),
        ],
      ),
    );

    final june = monthOf(result, 2026, 6);
    expect(june.netKrw, 30000);
    expect(june.completeness, SpendingCompleteness.partial);
    final july = monthOf(result, 2026, 7);
    expect(july.netKrw, isNull);
    expect(july.completeness, SpendingCompleteness.unavailable);
    expect(result.netKrw, 30000);
    expect(result.completeness, SpendingCompleteness.partial);
  });

  test('원거래를 특정하지 못한 환불은 반영하되 그 달과 연간을 partial로 둔다', () {
    final result = aggregateAnnualSpending(
      spendingInput([cardRefund('loose', '2026-08-05', 30000)]),
    );

    final august = monthOf(result, 2026, 8);
    expect(august.netKrw, -30000);
    expect(august.completeness, SpendingCompleteness.partial);
    final review = august.reviews.single;
    expect(review.reason, SpendingReviewReason.unlinkedRefund);
    expect(review.countedInNet, isTrue);
    expect(result.netKrw, -30000);
    expect(result.completeness, SpendingCompleteness.partial);
  });

  test('확정 환불은 분류가 수입이어도 반영일에 한 번 뺀다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('shoes', '2026-08-01', 80000),
        cardRefund(
          'shoes-back',
          '2026-09-02',
          80000,
          original: 'shoes',
          type: SpendingType.income,
        ),
      ]),
    );

    final september = monthOf(result, 2026, 9);
    expect(september.netKrw, -80000);
    expect(september.entries.single.evidenceIds, ['shoes-back', 'shoes']);
    expect(september.completeness, SpendingCompleteness.complete);
    expect(result.netKrw, 0);
  });

  test('카드 구매를 확보하지 못한 체크카드 짝의 계좌 출금은 확인 필요와 partial이다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        [accountOut('debit-only', '2026-07-03', 30000)],
        relations: [
          SpendingRelation(
            kind: SpendingRelationKind.cardAccountPair,
            fromId: 'missing-buy',
            toId: 'debit-only',
          ),
        ],
      ),
    );

    final july = monthOf(result, 2026, 7);
    expect(july.netKrw, 0);
    expect(july.entries, isEmpty);
    expect(july.completeness, SpendingCompleteness.partial);
    final review = july.reviews.single;
    expect(review.reason, SpendingReviewReason.unresolvedPair);
    expect(review.countedInNet, isFalse);
    expect(result.completeness, SpendingCompleteness.partial);
  });

  test('상태 미확인 승인 취소는 원구매에서 빼지 않고 확인 필요로 둔다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('bag', '2026-10-01', 30000),
        cardCancel(
          'bag-cancel',
          '2026-10-02',
          30000,
          original: 'bag',
          status: SpendingStatus.unknown,
        ),
      ]),
    );

    final october = monthOf(result, 2026, 10);
    expect(october.netKrw, 30000);
    expect(october.entries.single.evidenceIds, ['bag']);
    expect(october.completeness, SpendingCompleteness.partial);
    expect(october.reviews.single.reason, SpendingReviewReason.unknownStatus);
  });

  test('분류 확인 필요 건수·합계는 미분류 출금만 세고 다른 확인 사유를 섞지 않는다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        accountOut('u1', '2026-11-03', 12000, type: null),
        accountOut('u2', '2026-11-04', 8000, type: null),
        accountOut('u3', '2026-05-04', 5000, type: null),
        cardBuy('pending', '2026-11-05', 50000, status: SpendingStatus.unknown),
        cardRefund('loose', '2026-11-06', 7000),
      ]),
    );

    final november = monthOf(result, 2026, 11);
    expect(november.reviews, hasLength(4));
    expect(november.unclassifiedCount, 2);
    expect(november.unclassifiedKrw, 20000);
    expect(result.unclassifiedCount, 3);
    expect(result.unclassifiedKrw, 25000);
  });

  test('계좌 기록은 posted·unknown만 받고 approved·cancelled는 입력 오류다', () {
    for (final status in [SpendingStatus.approved, SpendingStatus.cancelled]) {
      expect(
        () => accountOut('bad', '2026-01-01', 30000, status: status),
        throwsA(isA<CalculationInputException>()),
      );
    }
    expect(
      accountOut(
        'ok',
        '2026-01-01',
        30000,
        status: SpendingStatus.unknown,
      ).status,
      SpendingStatus.unknown,
    );
  });
  test('원천의 status=cancelled 승인 취소는 확정 취소로 보고 원구매가 없으면 확인 필요다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('held', '2026-10-14', 32000, status: SpendingStatus.cancelled),
        cardCancel(
          'held-cancel',
          '2026-10-15',
          32000,
          original: 'held',
          status: SpendingStatus.cancelled,
        ),
        cardBuy('shirt', '2026-05-01', 30000),
        cardCancel(
          'shirt-part',
          '2026-05-02',
          10000,
          original: 'shirt',
          status: SpendingStatus.cancelled,
        ),
        cardCancel(
          'lost',
          '2026-06-05',
          8000,
          original: 'gone',
          status: SpendingStatus.cancelled,
        ),
        cardCancel(
          'nobody',
          '2026-07-04',
          7000,
          status: SpendingStatus.cancelled,
        ),
      ]),
    );

    final october = monthOf(result, 2026, 10);
    expect(october.netKrw, 0);
    expect(october.reviews, isEmpty);
    expect(october.completeness, SpendingCompleteness.complete);
    expect(monthOf(result, 2026, 5).entries.single.signedAmountKrw, 20000);
    final june = monthOf(result, 2026, 6);
    expect(june.reviews.single.reason, SpendingReviewReason.unresolvedOriginal);
    expect(june.completeness, SpendingCompleteness.partial);
    final july = monthOf(result, 2026, 7);
    expect(
      july.reviews.single.reason,
      SpendingReviewReason.unlinkedCancellation,
    );
    expect(july.completeness, SpendingCompleteness.partial);
  });

  test('부분 조회로 확보한 거래가 상쇄돼 0원이면 0원·partial이고 거래 없는 달만 null이다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        [
          cardBuy('bag', '2026-06-10', 30000),
          cardCancel(
            'bag-cancel',
            '2026-06-11',
            30000,
            original: 'bag',
            status: SpendingStatus.cancelled,
          ),
        ],
        instruments: ['acc-a', 'card-a'],
        coverage: [
          covered('acc-a', '2025-12-11', '2026-12-10', complete: false),
          covered('card-a', '2025-12-11', '2026-12-10', complete: false),
        ],
      ),
    );

    final june = monthOf(result, 2026, 6);
    expect(june.netKrw, 0);
    expect(june.completeness, SpendingCompleteness.partial);
    final july = monthOf(result, 2026, 7);
    expect(july.netKrw, isNull);
    expect(july.completeness, SpendingCompleteness.unavailable);
    expect(result.netKrw, 0);
    expect(result.completeness, SpendingCompleteness.partial);
  });

  test('다음 달의 상태 미확인 취소는 원구매 달도 partial로 만든다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardBuy('lamp', '2026-06-20', 30000),
        cardCancel(
          'lamp-cancel',
          '2026-07-02',
          30000,
          original: 'lamp',
          status: SpendingStatus.unknown,
        ),
      ]),
    );

    final june = monthOf(result, 2026, 6);
    expect(june.netKrw, 30000);
    expect(june.completeness, SpendingCompleteness.partial);
    expect(june.entries.single.unconfirmedIds, ['lamp-cancel']);
    expect(june.entries.single.evidenceIds, ['lamp']);
    final july = monthOf(result, 2026, 7);
    expect(july.reviews.single.reason, SpendingReviewReason.unknownStatus);
    expect(july.reviews.single.date.toString(), '2026-07-02');
    expect(result.completeness, SpendingCompleteness.partial);
  });
  test('기장일만 있는 입금을 부분 조회로 확보한 달은 0원·partial이다', () {
    final result = aggregateAnnualSpending(
      spendingInput(
        [
          SpendingTransaction(
            transactionId: 'salary',
            recordKind: SpendingRecordKind.accountEntry,
            direction: SpendingDirection.inflow,
            status: SpendingStatus.posted,
            amountKrw: 3000000,
            accountId: 'acc-a',
            bookingDate: day('2026-09-25'),
            type: SpendingType.income,
          ),
        ],
        instruments: ['acc-a'],
        coverage: [
          covered('acc-a', '2025-12-11', '2026-12-10', complete: false),
        ],
      ),
    );

    final september = monthOf(result, 2026, 9);
    expect(september.netKrw, 0);
    expect(september.completeness, SpendingCompleteness.partial);
    final october = monthOf(result, 2026, 10);
    expect(october.netKrw, isNull);
    expect(october.completeness, SpendingCompleteness.unavailable);
  });

  test('상태 미확인 취소도 원구매 참조 사유를 먼저 돌려준다', () {
    final result = aggregateAnnualSpending(
      spendingInput([
        cardCancel(
          'nobody',
          '2026-03-01',
          7000,
          status: SpendingStatus.unknown,
        ),
        cardCancel(
          'lost',
          '2026-03-02',
          8000,
          original: 'gone',
          status: SpendingStatus.unknown,
        ),
        cardBuy('cup', '2026-03-03', 9000),
        cardCancel(
          'cup-cancel',
          '2026-03-04',
          9000,
          original: 'cup',
          status: SpendingStatus.unknown,
        ),
      ]),
    );

    final march = monthOf(result, 2026, 3);
    expect(
      {for (final row in march.reviews) row.transactionId: row.reason},
      {
        'nobody': SpendingReviewReason.unlinkedCancellation,
        'lost': SpendingReviewReason.unresolvedOriginal,
        'cup-cancel': SpendingReviewReason.unknownStatus,
      },
    );
    expect(march.netKrw, 9000);
    expect(march.completeness, SpendingCompleteness.partial);
  });
}

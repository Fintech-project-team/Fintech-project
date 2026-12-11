import 'annual_spending_input.dart';
import 'business_date.dart';
import 'inputs.dart';
import 'money.dart';

/// 연간 소비 집계 규칙 버전이다. 처리 순서·날짜 근거가 바뀌면 올린다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending, AnnualSpending
const annualSpendingRuleVersion = 'PAYSE-SPENDING-1';

/// 반영액을 어느 날짜 기준으로 셌는지다. 데이터 모델 ConsumptionResult.dateBasis와 같다.
///
/// @created 2026-12-10
/// @usedBy SpendingEntry, aggregateAnnualSpending
enum SpendingDateBasis { purchase, withdrawalFallback, refund }

/// 결과 금액을 얼마나 믿을 수 있는지다. unavailable이면 금액은 null이다.
///
/// @created 2026-12-10
/// @usedBy MonthlySpending, AnnualSpending
enum SpendingCompleteness { complete, partial, unavailable }

/// 순소비에 넣지 못하고 사용자 확인이 필요한 이유다.
///
/// @created 2026-12-10
/// @usedBy SpendingReview, aggregateAnnualSpending
enum SpendingReviewReason {
  unclassified,
  unknownStatus,
  unknownDate,
  unlinkedCancellation,
  unlinkedRefund,
  unresolvedOriginal,
  unresolvedPair,
}

/// 순소비에 반영한 한 건이다. 화면은 이 값을 그대로 표시한다.
///
/// @created 2026-12-10
/// @usedBy MonthlySpending, aggregateAnnualSpending
class SpendingEntry {
  /// 대표 거래·부호 있는 반영액·적용일·날짜 근거와 근거 거래를 받는다.
  ///
  /// [signedAmountKrw]는 소비면 양수, 환불이면 음수다.
  /// [evidenceIds]는 대표 거래와 함께 확인한 상대 거래(체크카드 짝·원구매)를 포함한다.
  /// [unconfirmedIds]는 확정되면 이 반영액을 바꿀 상태 미확인 거래(승인 취소)다.
  /// 비어 있지 않으면 이 항목이 있는 달은 부분 결과다.
  ///
  /// @created 2026-12-10
  /// @usedBy aggregateAnnualSpending
  SpendingEntry({
    required this.transactionId,
    required this.signedAmountKrw,
    required this.date,
    required this.dateBasis,
    required Iterable<String> evidenceIds,
    Iterable<String> unconfirmedIds = const [],
  }) : evidenceIds = List.unmodifiable(evidenceIds),
       unconfirmedIds = List.unmodifiable(unconfirmedIds);

  final String transactionId;
  final int signedAmountKrw;
  final BusinessDate date;
  final SpendingDateBasis dateBasis;
  final List<String> evidenceIds;
  final List<String> unconfirmedIds;
}

/// 사용자 확인이 필요한 거래다.
///
/// [countedInNet]이 true면 순소비에 이미 반영했고 같은 거래 ID가
/// [SpendingEntry]에도 있다(원거래를 확보·특정하지 못한 환불). 금액을 다시
/// 더하거나 빼지 않는다. false면 순소비에 넣지 않은 거래다.
///
/// @created 2026-12-10
/// @usedBy MonthlySpending, AnnualSpending, aggregateAnnualSpending
class SpendingReview {
  /// 사유·거래·금액 크기와 알 수 있으면 날짜를 받는다.
  ///
  /// [date]가 null이면 어느 달인지 알 수 없어 연간 목록에만 있다.
  ///
  /// @created 2026-12-10
  /// @usedBy aggregateAnnualSpending
  const SpendingReview({
    required this.reason,
    required this.transactionId,
    required this.amountKrw,
    required this.date,
    required this.countedInNet,
  });

  final SpendingReviewReason reason;
  final String transactionId;

  /// 원천 금액 크기(원). 부호 없음.
  final int amountKrw;
  final BusinessDate? date;
  final bool countedInNet;
}

/// 분류 확인 필요(미분류 계좌 출금) 건수를 센다.
///
/// @created 2026-12-10
/// @usedBy MonthlySpending, AnnualSpending
int _unclassifiedCount(List<SpendingReview> reviews) => reviews
    .where((row) => row.reason == SpendingReviewReason.unclassified)
    .length;

/// 분류 확인 필요(미분류 계좌 출금) 금액 합계를 구한다.
///
/// @created 2026-12-10
/// @usedBy MonthlySpending, AnnualSpending
int _unclassifiedKrw(List<SpendingReview> reviews) {
  var total = 0;
  for (final row in reviews) {
    if (row.reason == SpendingReviewReason.unclassified) {
      total = addKrw(total, row.amountKrw, 'spending.unclassified');
    }
  }
  return total;
}

/// 한 수단에서 조회하지 못한 기간이다. 양 끝을 포함한다.
///
/// @created 2026-12-10
/// @usedBy MonthlySpending, AnnualSpending, aggregateAnnualSpending
class SpendingGap {
  /// 수단과 누락 구간으로 만든다.
  ///
  /// @created 2026-12-10
  /// @usedBy aggregateAnnualSpending
  const SpendingGap(this.instrumentId, this.from, this.through);

  final String instrumentId;
  final BusinessDate from;
  final BusinessDate through;
}

/// 달력 월 하나의 순소비다.
///
/// @created 2026-12-10
/// @usedBy AnnualSpending, aggregateAnnualSpending
class MonthlySpending {
  /// 분석한 날짜 범위·순소비·완전성과 근거 목록을 받는다.
  ///
  /// [netKrw]는 모든 수단의 자료가 없는 달이면 null이며 0원과 다르다.
  /// [partialMonth]는 1년 기간 경계 때문에 달의 일부 날짜만 분석했다는 뜻이다.
  ///
  /// @created 2026-12-10
  /// @usedBy aggregateAnnualSpending
  MonthlySpending({
    required this.year,
    required this.month,
    required this.firstDate,
    required this.lastDate,
    required this.partialMonth,
    required this.netKrw,
    required this.completeness,
    required Iterable<SpendingEntry> entries,
    required Iterable<SpendingReview> reviews,
    required Iterable<SpendingGap> gaps,
  }) : entries = List.unmodifiable(entries),
       reviews = List.unmodifiable(reviews),
       gaps = List.unmodifiable(gaps);

  final int year;
  final int month;
  final BusinessDate firstDate;
  final BusinessDate lastDate;
  final bool partialMonth;
  final int? netKrw;
  final SpendingCompleteness completeness;
  final List<SpendingEntry> entries;
  final List<SpendingReview> reviews;
  final List<SpendingGap> gaps;

  /// 이 달의 분류 확인 필요 출금 건수다. 다른 확인 사유는 세지 않는다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 02-7 월별 소비 화면(#60)
  int get unclassifiedCount => _unclassifiedCount(reviews);

  /// 이 달의 분류 확인 필요 출금 합계(원)다. 순소비에는 들어 있지 않다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 02-7 월별 소비 화면(#60)
  int get unclassifiedKrw => _unclassifiedKrw(reviews);
}

/// 최근 달력 1년 순소비 결과다. 메모리 객체이며 저장하지 않는다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
class AnnualSpending {
  /// 계산 기준·기간·대상·연간 순소비와 월별 결과를 받는다.
  ///
  /// [netKrw]는 모든 달의 자료가 없으면 null이다.
  ///
  /// @created 2026-12-10
  /// @usedBy aggregateAnnualSpending
  AnnualSpending({
    required this.context,
    required this.startExclusive,
    required this.endInclusive,
    required Iterable<String> instrumentIds,
    required this.netKrw,
    required this.completeness,
    required Iterable<MonthlySpending> months,
    required Iterable<SpendingReview> reviews,
    required Iterable<SpendingGap> gaps,
  }) : instrumentIds = List.unmodifiable(instrumentIds),
       months = List.unmodifiable(months),
       reviews = List.unmodifiable(reviews),
       gaps = List.unmodifiable(gaps);

  final CalculationContext context;
  final String ruleVersion = annualSpendingRuleVersion;
  final BusinessDate startExclusive;
  final BusinessDate endInclusive;
  final List<String> instrumentIds;
  final int? netKrw;
  final SpendingCompleteness completeness;
  final List<MonthlySpending> months;
  final List<SpendingReview> reviews;
  final List<SpendingGap> gaps;

  /// 출금일로 대신 센 거래를 모두 반환한다. 02-7 안내에 쓴다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 02-7 월별 소비 화면(#60)
  List<SpendingEntry> get withdrawalFallbackEntries => List.unmodifiable([
    for (final month in months)
      for (final entry in month.entries)
        if (entry.dateBasis == SpendingDateBasis.withdrawalFallback) entry,
  ]);

  /// 1년 전체 분류 확인 필요 출금 건수다. 날짜 미상 건도 포함한다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 02-4 소비 요약(#60)
  int get unclassifiedCount => _unclassifiedCount(reviews);

  /// 1년 전체 분류 확인 필요 출금 합계(원)다. 순소비에는 들어 있지 않다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 02-4 소비 요약(#60)
  int get unclassifiedKrw => _unclassifiedKrw(reviews);
}

/// 최근 달력 1년 (asOf−1년, asOf] 순소비를 연간·월별로 집계한다.
///
/// 처리 순서: 내부 이체 관계 제외 → 체크카드 짝은 카드 구매 한 건으로 →
/// 카드대금 출금 제외 → 남은 미분류 계좌 출금은 확인 필요.
/// 금액·날짜만 같은 거래는 짝짓지 않는다. 같은 입력이면 같은 결과다.
///
/// @created 2026-12-10
/// @usedBy 미연결: 예정 사용처 02-4 소비 요약·02-7 월별 소비(#60)
AnnualSpending aggregateAnnualSpending(AnnualSpendingInput input) {
  final end = input.context.businessDate;
  final start = end.addMonthsClamped(-12);
  final byId = {for (final row in input.transactions) row.transactionId: row};

  final transferIds = <String>{};
  final pairedCardOf = <String, String>{};
  final pairedAccountOf = <String, String>{};
  final orphanPairAccounts = <String>{};
  for (final relation in input.relations) {
    if (relation.kind == SpendingRelationKind.internalTransfer) {
      transferIds
        ..add(relation.fromId)
        ..add(relation.toId);
      continue;
    }
    final cardFirst = _cardSideFirst(byId, relation);
    if (cardFirst == null) {
      continue;
    }
    final cardId = cardFirst ? relation.fromId : relation.toId;
    final accountId = cardFirst ? relation.toId : relation.fromId;
    pairedCardOf[accountId] = cardId;
    pairedAccountOf[cardId] = accountId;
    if (!byId.containsKey(cardId)) {
      orphanPairAccounts.add(accountId);
    }
  }

  final cancelledKrw = <String, int>{};
  final cancellationIds = <String, List<String>>{};
  final unconfirmedCancellationIds = <String, List<String>>{};
  for (final row in input.transactions) {
    final original = row.originalTransactionId;
    if (row.recordKind != SpendingRecordKind.cardCancellation ||
        original == null ||
        !byId.containsKey(original)) {
      continue;
    }
    if (row.status == SpendingStatus.unknown) {
      (unconfirmedCancellationIds[original] ??= []).add(row.transactionId);
      continue;
    }
    (cancellationIds[original] ??= []).add(row.transactionId);
    cancelledKrw[original] = addKrw(
      cancelledKrw[original] ?? 0,
      row.amountKrw,
      'spending.cancelled',
    );
  }

  final entries = <SpendingEntry>[];
  final reviews = <SpendingReview>[];
  bool inPeriod(BusinessDate date) => date.isAfter(start) && !date.isAfter(end);

  void review(
    SpendingReviewReason reason,
    SpendingTransaction row,
    BusinessDate? date,
  ) {
    if (date != null && !inPeriod(date)) {
      return;
    }
    reviews.add(
      SpendingReview(
        reason: reason,
        transactionId: row.transactionId,
        amountKrw: row.amountKrw,
        date: date,
        countedInNet:
            row.recordKind == SpendingRecordKind.cardRefund &&
            (reason == SpendingReviewReason.unresolvedOriginal ||
                reason == SpendingReviewReason.unlinkedRefund),
      ),
    );
  }

  for (final row in input.transactions) {
    if (transferIds.contains(row.transactionId)) {
      continue;
    }
    switch (row.recordKind) {
      case SpendingRecordKind.accountEntry:
        _accountEntry(
          row,
          pairedCardOf,
          orphanPairAccounts,
          inPeriod,
          entries,
          review,
        );
      case SpendingRecordKind.cardPurchase:
        _cardPurchase(
          row,
          byId[pairedAccountOf[row.transactionId]],
          cancelledKrw[row.transactionId] ?? 0,
          cancellationIds[row.transactionId] ?? const [],
          unconfirmedCancellationIds[row.transactionId] ?? const [],
          inPeriod,
          entries,
          review,
        );
      case SpendingRecordKind.cardRefund:
        _cardRefund(row, byId, inPeriod, entries, review);
      case SpendingRecordKind.cardCancellation:
        _cardCancellation(row, byId, review);
    }
  }

  entries.sort(_byDateThenId);
  reviews.sort((a, b) => a.transactionId.compareTo(b.transactionId));
  final gaps = _gaps(input, start.addDays(1), end);
  final months = _months(input, start, end, entries, reviews, gaps);
  final known = months.where((month) => month.netKrw != null).toList();
  var annualKrw = 0;
  for (final month in known) {
    annualKrw = addKrw(annualKrw, month.netKrw!, 'spending.annual');
  }
  final allComplete = months.every(
    (month) => month.completeness == SpendingCompleteness.complete,
  );
  final undated = reviews.any((row) => row.date == null);

  return AnnualSpending(
    context: input.context,
    startExclusive: start,
    endInclusive: end,
    instrumentIds: input.instrumentIds.toList()..sort(),
    netKrw: known.isEmpty ? null : annualKrw,
    completeness: known.isEmpty
        ? SpendingCompleteness.unavailable
        : allComplete && !undated
        ? SpendingCompleteness.complete
        : SpendingCompleteness.partial,
    months: months,
    reviews: reviews,
    gaps: gaps,
  );
}

/// 체크카드 짝 관계에서 카드 구매가 fromId 쪽이면 true, toId 쪽이면 false를 반환한다.
///
/// 한쪽만 확보했으면 확보한 거래의 종류로 정한다. 둘 다 없으면 null이다.
/// 둘 다 확보했는데 카드 구매가 없으면 계약 위반이라 입력 오류다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
bool? _cardSideFirst(
  Map<String, SpendingTransaction> byId,
  SpendingRelation relation,
) {
  final from = byId[relation.fromId];
  final to = byId[relation.toId];
  if (from == null && to == null) {
    return null;
  }
  if (from?.recordKind == SpendingRecordKind.cardPurchase) {
    return true;
  }
  if (to?.recordKind == SpendingRecordKind.cardPurchase) {
    return false;
  }
  if (from == null || to == null) {
    return from == null;
  }
  throw CalculationInputException(
    InputErrorCode.invalidValue,
    'spending.relations',
    '카드 구매가 없는 체크카드 짝(${relation.fromId}, ${relation.toId})',
  );
}

/// 계좌 기록을 처리한다. 출금일을 그 거래의 사용일로 본다(D2).
///
/// 체크카드 짝의 계좌 쪽은 카드 구매가 대표하므로 넘긴다. 대표 구매를 확보하지
/// 못한 짝([orphanPairAccounts])은 세지 않고 확인 필요로 둔다.
/// 카드대금·이체·수입 분류는 소비가 아니고, 미분류 출금은 확인 필요다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
void _accountEntry(
  SpendingTransaction row,
  Map<String, String> pairedCardOf,
  Set<String> orphanPairAccounts,
  bool Function(BusinessDate) inPeriod,
  List<SpendingEntry> entries,
  void Function(SpendingReviewReason, SpendingTransaction, BusinessDate?)
  review,
) {
  if (row.direction != SpendingDirection.outflow) {
    return;
  }
  final date = row.withdrawalDate;
  if (orphanPairAccounts.contains(row.transactionId)) {
    review(SpendingReviewReason.unresolvedPair, row, date);
    return;
  }
  if (pairedCardOf.containsKey(row.transactionId)) {
    return;
  }
  final type = row.type;
  if (type != null && type != SpendingType.expense) {
    return;
  }
  if (type == null) {
    review(SpendingReviewReason.unclassified, row, date);
    return;
  }
  if (row.status == SpendingStatus.unknown) {
    review(SpendingReviewReason.unknownStatus, row, date);
    return;
  }
  if (date == null) {
    review(SpendingReviewReason.unknownDate, row, null);
    return;
  }
  if (!inPeriod(date)) {
    return;
  }
  entries.add(
    SpendingEntry(
      transactionId: row.transactionId,
      signedAmountKrw: row.amountKrw,
      date: date,
      dateBasis: SpendingDateBasis.purchase,
      evidenceIds: [row.transactionId],
    ),
  );
}

/// 카드 구매를 처리한다. 이용일이 없으면 체크카드 짝 계좌 출금일로만 대신 센다.
///
/// 카드 자체의 출금일(신용카드 결제일)은 사용일로 쓰지 않는다(D2).
///
/// [pairedAccount]는 체크카드 짝의 계좌 출금이며 없으면 null이다.
/// [cancelledKrw]는 원거래가 확인되고 상태가 미확인이 아닌 승인 취소 합계이며 그만큼
/// 뺀다(부분 취소는 남은 금액만 센다). [cancellationIds]는 그 취소 거래이며 근거 ID에
/// 넣는다. [unconfirmedIds]는 상태 미확인 취소이며 빼지 않고 항목에 표시해 원구매
/// 달을 부분 결과로 만든다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
void _cardPurchase(
  SpendingTransaction row,
  SpendingTransaction? pairedAccount,
  int cancelledKrw,
  List<String> cancellationIds,
  List<String> unconfirmedIds,
  bool Function(BusinessDate) inPeriod,
  List<SpendingEntry> entries,
  void Function(SpendingReviewReason, SpendingTransaction, BusinessDate?)
  review,
) {
  final type = row.type;
  if (row.status == SpendingStatus.cancelled ||
      (type != null && type != SpendingType.expense)) {
    return;
  }
  final date = row.purchaseDate ?? pairedAccount?.withdrawalDate;
  if (row.status == SpendingStatus.unknown) {
    review(SpendingReviewReason.unknownStatus, row, date);
    return;
  }
  if (date == null) {
    review(SpendingReviewReason.unknownDate, row, null);
    return;
  }
  final amountKrw = row.amountKrw - cancelledKrw;
  if (!inPeriod(date) || amountKrw <= 0) {
    return;
  }
  entries.add(
    SpendingEntry(
      transactionId: row.transactionId,
      signedAmountKrw: amountKrw,
      date: date,
      dateBasis: row.purchaseDate != null
          ? SpendingDateBasis.purchase
          : SpendingDateBasis.withdrawalFallback,
      evidenceIds: [
        row.transactionId,
        ...cancellationIds,
        ?pairedAccount?.transactionId,
      ],
      unconfirmedIds: unconfirmedIds,
    ),
  );
}

/// 카드 환불을 환불 반영일에 음수로 한 번 넣는다. 원구매는 지우지 않는다.
///
/// 확정 환불은 분류와 상관없이 반영한다. 원거래를 특정하지 못했거나 확보하지
/// 못했으면 환불은 반영하고 확인 필요로도 남겨 그 달을 부분 결과로 둔다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
void _cardRefund(
  SpendingTransaction row,
  Map<String, SpendingTransaction> byId,
  bool Function(BusinessDate) inPeriod,
  List<SpendingEntry> entries,
  void Function(SpendingReviewReason, SpendingTransaction, BusinessDate?)
  review,
) {
  if (row.status == SpendingStatus.cancelled) {
    return;
  }
  final date = row.refundDate;
  if (row.status == SpendingStatus.unknown) {
    review(SpendingReviewReason.unknownStatus, row, date);
    return;
  }
  if (date == null) {
    review(SpendingReviewReason.unknownDate, row, null);
    return;
  }
  if (!inPeriod(date)) {
    return;
  }
  final original = row.originalTransactionId;
  final resolved = original != null && byId.containsKey(original);
  if (original == null) {
    review(SpendingReviewReason.unlinkedRefund, row, date);
  } else if (!resolved) {
    review(SpendingReviewReason.unresolvedOriginal, row, date);
  }
  entries.add(
    SpendingEntry(
      transactionId: row.transactionId,
      signedAmountKrw: -row.amountKrw,
      date: date,
      dateBasis: SpendingDateBasis.refund,
      evidenceIds: [row.transactionId, if (resolved) original],
    ),
  );
}

/// 승인 취소를 확인한다. 원거래가 확인되면 원구매 쪽에서 이미 뺐으므로 넣지 않는다.
///
/// 원천은 확정된 승인 취소를 status=cancelled로 준다. 상태 미확인 취소는
/// 원구매에서 빼지 않고 확인 필요로 둔다. 원거래를 특정할 수 없거나 확보하지 못한
/// 취소는 상태와 상관없이 확인 필요로 남긴다. 원구매 참조 사유를 상태 미확인보다
/// 먼저 돌려준다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
void _cardCancellation(
  SpendingTransaction row,
  Map<String, SpendingTransaction> byId,
  void Function(SpendingReviewReason, SpendingTransaction, BusinessDate?)
  review,
) {
  final original = row.originalTransactionId;
  if (original != null && byId.containsKey(original)) {
    if (row.status == SpendingStatus.unknown) {
      review(SpendingReviewReason.unknownStatus, row, row.cancellationDate);
    }
    return;
  }
  review(
    original == null
        ? SpendingReviewReason.unlinkedCancellation
        : SpendingReviewReason.unresolvedOriginal,
    row,
    row.cancellationDate,
  );
}

/// 반영일·거래 ID 순으로 정렬한다. 같은 입력의 결과 순서를 고정한다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
int _byDateThenId(SpendingEntry a, SpendingEntry b) {
  final byDate = a.date.compareTo(b.date);
  return byDate != 0 ? byDate : a.transactionId.compareTo(b.transactionId);
}

/// 수단별로 [from]~[through](양 끝 포함) 중 완전 조회로 덮지 못한 구간을 반환한다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
List<SpendingGap> _gaps(
  AnnualSpendingInput input,
  BusinessDate from,
  BusinessDate through,
) {
  final gaps = <SpendingGap>[];
  for (final instrument in input.instrumentIds.toList()..sort()) {
    final ranges =
        input.coverage
            .where((range) => range.instrumentId == instrument)
            .where((range) => range.complete)
            .toList()
          ..sort((a, b) => a.from.compareTo(b.from));
    var next = from;
    for (final range in ranges) {
      if (next.isAfter(through)) {
        break;
      }
      if (range.through.isBefore(next)) {
        continue;
      }
      if (range.from.isAfter(next)) {
        final gapEnd = range.from.addDays(-1);
        gaps.add(
          SpendingGap(
            instrument,
            next,
            gapEnd.isAfter(through) ? through : gapEnd,
          ),
        );
      }
      next = range.through.addDays(1);
    }
    if (!next.isAfter(through)) {
      gaps.add(SpendingGap(instrument, next, through));
    }
  }
  return gaps;
}

/// 기간에 걸친 달력 월마다 순소비·완전성·근거를 만든다. asOf가 월 중간이면 13개다.
///
/// 모든 수단이 그 달의 분석 날짜를 완전 조회하지 못했고 그 달 날짜의 원천 거래도
/// 하나 없으면 금액 null(D4)이다. 부분 조회로 원천 거래를 확보했으면 순소비가
/// 0원이 되더라도 그 합계와 partial이다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
List<MonthlySpending> _months(
  AnnualSpendingInput input,
  BusinessDate start,
  BusinessDate end,
  List<SpendingEntry> entries,
  List<SpendingReview> reviews,
  List<SpendingGap> gaps,
) {
  final first = start.addDays(1);
  final sourceDates = [for (final row in input.transactions) ...row.knownDates];
  final months = <MonthlySpending>[];
  var year = first.year;
  var month = first.month;
  while (year * 12 + month <= end.year * 12 + end.month) {
    final monthStart = BusinessDate(year, month, 1);
    final monthEnd = BusinessDate(
      year,
      month,
      BusinessDate.daysInMonth(year, month),
    );
    final firstDate = monthStart.isBefore(first) ? first : monthStart;
    final lastDate = monthEnd.isAfter(end) ? end : monthEnd;
    bool within(BusinessDate date) =>
        !date.isBefore(firstDate) && !date.isAfter(lastDate);

    final monthEntries = entries.where((row) => within(row.date)).toList();
    final monthReviews = reviews
        .where((row) => row.date != null && within(row.date!))
        .toList();
    final monthGaps = [
      for (final gap in gaps)
        if (!gap.through.isBefore(firstDate) && !gap.from.isAfter(lastDate))
          SpendingGap(
            gap.instrumentId,
            gap.from.isBefore(firstDate) ? firstDate : gap.from,
            gap.through.isAfter(lastDate) ? lastDate : gap.through,
          ),
    ];
    final fullyMissing =
        input.instrumentIds.isEmpty ||
        input.instrumentIds.every(
          (instrument) => monthGaps.any(
            (gap) =>
                gap.instrumentId == instrument &&
                gap.from == firstDate &&
                gap.through == lastDate,
          ),
        );
    final noData =
        fullyMissing &&
        monthEntries.isEmpty &&
        monthReviews.isEmpty &&
        !sourceDates.any(within);
    var netKrw = 0;
    for (final row in monthEntries) {
      netKrw = addKrw(netKrw, row.signedAmountKrw, 'spending.monthly');
    }

    months.add(
      MonthlySpending(
        year: year,
        month: month,
        firstDate: firstDate,
        lastDate: lastDate,
        partialMonth: firstDate != monthStart || lastDate != monthEnd,
        netKrw: noData ? null : netKrw,
        completeness: noData
            ? SpendingCompleteness.unavailable
            : monthGaps.isEmpty &&
                  monthReviews.isEmpty &&
                  monthEntries.every((row) => row.unconfirmedIds.isEmpty)
            ? SpendingCompleteness.complete
            : SpendingCompleteness.partial,
        entries: monthEntries,
        reviews: monthReviews,
        gaps: monthGaps,
      ),
    );
    month += 1;
    if (month > 12) {
      month = 1;
      year += 1;
    }
  }
  return months;
}

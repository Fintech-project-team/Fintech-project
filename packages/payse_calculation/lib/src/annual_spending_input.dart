import 'business_date.dart';
import 'inputs.dart';
import 'money.dart';

/// 원천 거래 기록의 종류다. 데이터 모델 Transaction.recordKind와 같은 뜻이다.
///
/// @created 2026-12-10
/// @usedBy SpendingTransaction, aggregateAnnualSpending
enum SpendingRecordKind {
  accountEntry,
  cardPurchase,
  cardRefund,
  cardCancellation,
}

/// 원천 금액의 방향이다. 카드 기록의 방향은 계좌 입출금이 아니다.
///
/// @created 2026-12-10
/// @usedBy SpendingTransaction, aggregateAnnualSpending
enum SpendingDirection { inflow, outflow }

/// 원천 확인 단계다. 계좌 기록은 posted·unknown만 쓴다.
///
/// @created 2026-12-10
/// @usedBy SpendingTransaction, aggregateAnnualSpending
enum SpendingStatus { approved, posted, cancelled, unknown }

/// PAYSE 거래 분류(payseTransactionType)다. 미분류는 null로 전달한다.
///
/// @created 2026-12-10
/// @usedBy SpendingTransaction, aggregateAnnualSpending
enum SpendingType { expense, income, internalTransfer, cardPayment }

/// 확인된 거래 관계(transactionRelations)의 종류다.
///
/// @created 2026-12-10
/// @usedBy SpendingRelation, aggregateAnnualSpending
enum SpendingRelationKind { cardAccountPair, internalTransfer }

/// 연간 집계에 쓰는 원천 거래 한 건이다. 날짜는 서로 복제해 채우지 않는다.
///
/// @created 2026-12-10
/// @usedBy AnnualSpendingInput, aggregateAnnualSpending
class SpendingTransaction {
  /// 원천 ID·수단·종류·금액 크기와 날짜들을 받는다.
  ///
  /// 계좌 기록은 [accountId], 카드 기록은 [cardId]가 필요하다.
  /// [amountKrw]는 0 이상 상한 이하의 크기이며 부호는 [direction]이 정한다.
  /// [type]이 null이면 미분류다. 계좌 기록의 [status]는 posted·unknown만 받는다.
  /// 형식 위반은 CalculationInputException이다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 apps/mobile 연간 소비 입력 변환(#60)
  SpendingTransaction({
    required this.transactionId,
    required this.recordKind,
    required this.direction,
    required this.status,
    required int amountKrw,
    this.accountId,
    this.cardId,
    this.purchaseDate,
    this.withdrawalDate,
    this.refundDate,
    this.cancellationDate,
    this.bookingDate,
    this.originalTransactionId,
    this.type,
  }) : amountKrw = requireMoney(amountKrw, 'spending.amountKrw') {
    requireId(transactionId, 'spending.transactionId');
    final instrument = recordKind == SpendingRecordKind.accountEntry
        ? accountId
        : cardId;
    requireId(instrument ?? '', 'spending.instrumentId');
    if (recordKind == SpendingRecordKind.accountEntry &&
        status != SpendingStatus.posted &&
        status != SpendingStatus.unknown) {
      throw CalculationInputException(
        InputErrorCode.invalidValue,
        'spending.status',
        '계좌 기록은 posted·unknown만 허용($transactionId)',
      );
    }
    if (originalTransactionId != null) {
      requireId(originalTransactionId!, 'spending.originalTransactionId');
      if (originalTransactionId == transactionId) {
        throw CalculationInputException(
          InputErrorCode.invalidValue,
          'spending.originalTransactionId',
          '자기 자신을 원거래로 참조',
        );
      }
    }
  }

  final String transactionId;
  final SpendingRecordKind recordKind;
  final SpendingDirection direction;
  final SpendingStatus status;
  final int amountKrw;
  final String? accountId;
  final String? cardId;

  /// 카드 이용일. 모르면 null이다.
  final BusinessDate? purchaseDate;

  /// 실제 계좌 출금일. 모르면 null이다.
  final BusinessDate? withdrawalDate;

  /// 환불 반영일. 모르면 null이다.
  final BusinessDate? refundDate;

  /// 승인 취소일. 모르면 null이다.
  final BusinessDate? cancellationDate;

  /// 계좌 입출금의 기장 업무일. 소비 귀속일로 쓰지 않고 자료 확보 판정에만 쓴다.
  final BusinessDate? bookingDate;

  /// 근거가 있는 취소·환불의 원거래 ID. 특정하지 못하면 null이다.
  final String? originalTransactionId;

  /// PAYSE 분류. null은 미분류다.
  final SpendingType? type;

  /// 이 기록이 속한 계좌 또는 카드 ID를 반환한다. 계좌 기록은 계좌, 카드 기록은 카드다.
  ///
  /// @created 2026-12-10
  /// @usedBy aggregateAnnualSpending, AnnualSpendingInput 검증
  String get instrumentId =>
      recordKind == SpendingRecordKind.accountEntry ? accountId! : cardId!;

  /// 이 기록이 가진 날짜를 모두 반환한다. 미래 원천 검사에 쓴다.
  ///
  /// @created 2026-12-10
  /// @usedBy AnnualSpendingInput 생성자
  Iterable<BusinessDate> get knownDates => [
    ?purchaseDate,
    ?withdrawalDate,
    ?refundDate,
    ?cancellationDate,
    ?bookingDate,
  ];
}

/// 원천 근거로 확인된 두 거래의 관계다. 금액·날짜로 추정한 관계를 넣지 않는다.
///
/// @created 2026-12-10
/// @usedBy AnnualSpendingInput, aggregateAnnualSpending
class SpendingRelation {
  /// 관계 종류와 양쪽 거래 ID를 받는다. 자기 참조는 입력 오류다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 apps/mobile 연간 소비 입력 변환(#60)
  SpendingRelation({
    required this.kind,
    required this.fromId,
    required this.toId,
  }) {
    requireId(fromId, 'relation.fromId');
    requireId(toId, 'relation.toId');
    if (fromId == toId) {
      throw CalculationInputException(
        InputErrorCode.invalidValue,
        'relation',
        '자기 참조 관계',
      );
    }
  }

  final SpendingRelationKind kind;
  final String fromId;
  final String toId;
}

/// 수단별 실제 조회 구간이다. 실패·부분 구간은 complete=false다.
///
/// @created 2026-12-10
/// @usedBy AnnualSpendingInput, aggregateAnnualSpending
class SpendingCoverage {
  /// 양 끝 포함 조회 구간과 완전성으로 만든다. 역전 구간은 입력 오류다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 apps/mobile 연간 소비 입력 변환(#60)
  SpendingCoverage({
    required this.instrumentId,
    required this.from,
    required this.through,
    required this.complete,
  }) {
    requireId(instrumentId, 'spendingCoverage.instrumentId');
    if (from.isAfter(through)) {
      throw CalculationInputException(
        InputErrorCode.invalidValue,
        'spendingCoverage',
        '조회 구간 역전',
      );
    }
  }

  final String instrumentId;
  final BusinessDate from;
  final BusinessDate through;
  final bool complete;
}

/// 한 스냅샷으로 조립한 연간 소비 집계 입력이다.
///
/// @created 2026-12-10
/// @usedBy aggregateAnnualSpending
class AnnualSpendingInput {
  /// 연결·동의한 전체 수단과 거래·관계·조회 구간을 받는다.
  ///
  /// [transactions]에는 기간 밖 원거래처럼 확보한 관련 거래도 함께 넣는다.
  /// 여기 없는 원거래 ID는 확보하지 못한 것으로 본다.
  /// 중복 ID, 연결 밖 수단, asOf 업무일보다 늦은 원천 날짜는 입력 오류다.
  ///
  /// @created 2026-12-10
  /// @usedBy 미연결: 예정 사용처 apps/mobile 연간 소비 입력 변환(#60)
  AnnualSpendingInput({
    required this.context,
    required Iterable<String> instrumentIds,
    required Iterable<SpendingTransaction> transactions,
    required Iterable<SpendingCoverage> coverage,
    Iterable<SpendingRelation> relations = const [],
  }) : instrumentIds = Set.unmodifiable(instrumentIds),
       transactions = List.unmodifiable(transactions),
       coverage = List.unmodifiable(coverage),
       relations = List.unmodifiable(relations) {
    final end = context.businessDate;
    final seen = <String>{};
    for (final row in this.transactions) {
      if (!seen.add(row.transactionId)) {
        throw CalculationInputException(
          InputErrorCode.duplicateId,
          'spending.transactions',
          '중복 거래 ID(${row.transactionId})',
        );
      }
      if (!this.instrumentIds.contains(row.instrumentId)) {
        throw CalculationInputException(
          InputErrorCode.unknownReference,
          'spending.transactions',
          '연결 밖 수단(${row.instrumentId})',
        );
      }
      if (row.knownDates.any((date) => date.isAfter(end))) {
        throw CalculationInputException(
          InputErrorCode.invalidDate,
          'spending.transactions',
          'asOf보다 늦은 원천(${row.transactionId})',
        );
      }
    }
    for (final range in this.coverage) {
      if (!this.instrumentIds.contains(range.instrumentId)) {
        throw CalculationInputException(
          InputErrorCode.unknownReference,
          'spending.coverage',
          '연결 밖 수단(${range.instrumentId})',
        );
      }
    }
  }

  final CalculationContext context;
  final Set<String> instrumentIds;
  final List<SpendingTransaction> transactions;
  final List<SpendingCoverage> coverage;
  final List<SpendingRelation> relations;
}

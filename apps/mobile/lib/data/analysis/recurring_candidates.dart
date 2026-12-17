import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:payse_calculation/payse_calculation.dart' as calc;

import '../financial_snapshot.dart';
import '../recurring_meaning_labels.dart';
import 'analysis_api.dart';
import 'recurring_analysis_input.dart';
import 'recurring_source.dart';

/// 2026-12-15: 04-1 후보 목록의 구역. 이번 달 아직 나가지 않은 계좌 출금 후보만 [thisMonth]다. 바로 등록할 수 없는 후보는
/// 확인 필요 수에 넣지 않고 [other]('그 밖의 반복 지출')에 따로 묶는다.
enum RecurringCandidateSection { thisMonth, needsCheck, other }

/// 2026-12-15: '계산에 넣을 첫 달'의 도움말 종류. [paidThisMonth]만 다음 달이고, [dayPassed](예상일이 지났지만 출금이 아직
/// 보이지 않음)는 이번 달부터 계산한다. [none]은 도움말이 없다.
enum RecurringFirstMonthNote { none, paidThisMonth, dayPassed }

/// 2026-12-15: 바로 등록할 수 없는 이유. [unknownDay]는 매달 날짜를 특정하지 못한 후보, [cardPurchase]는 카드 구매 후보다.
enum RecurringRegisterBlock { none, unknownDay, cardPurchase }

/// 2026-12-15: 후보 근거 거래 한 건(날짜·금액). 원천 값 그대로다.
final class RecurringEvidenceRow {
  /// 2026-12-15: 거래 [transactionId], 날짜 [date], 금액 [amountKrw]로 만든다.
  const RecurringEvidenceRow({
    required this.transactionId,
    required this.date,
    required this.amountKrw,
  });

  final String transactionId;
  final calc.BusinessDate date;
  final int amountKrw;
}

/// 2026-12-15: 04-1·04-2 화면용 후보 하나. 금액·날짜는 calc.detectRecurring·reviewRecurring 결과 그대로이며 화면에서
/// 다시 계산하지 않는다. [meaningLabel]은 AI가 알아본 용도 표시명(기준표), 없으면 해석하지 못한 후보다.
final class RecurringCandidateView {
  /// 2026-12-15: 후보 하나의 표시·저장 값으로 만든다.
  RecurringCandidateView({
    required this.candidateKey,
    required this.sourceVersion,
    required this.originalName,
    required this.meaningLabel,
    required this.amountKrw,
    required this.monthlyDay,
    required this.firstMonth,
    required this.firstMonthNote,
    required this.block,
    required this.section,
    required this.paidThisMonth,
    required this.withdrawalAccountId,
    required Iterable<RecurringEvidenceRow> evidence,
    this.groupId,
  }) : evidence = List.unmodifiable(evidence);

  final String candidateKey;
  final String sourceVersion;
  final String originalName;

  final String? meaningLabel;

  /// 마지막으로 나간 금액(calc 후보의 suggestedAmountKrw).
  final int amountKrw;
  final int? monthlyDay;

  /// 계산에 넣을 첫 달(YYYY-MM). 등록할 수 없는 후보면 null이다.
  final String? firstMonth;
  final RecurringFirstMonthNote firstMonthNote;
  final RecurringRegisterBlock block;
  final RecurringCandidateSection section;
  final bool paidThisMonth;

  /// 계좌 출금 후보의 출금 계좌. 카드 구매 후보면 null이다.
  final String? withdrawalAccountId;

  /// 날짜 오름차순 근거 거래.
  final List<RecurringEvidenceRow> evidence;

  /// 2026-12-15: 같은 반복 지출을 가리키는 안내용 식별값(계좌·거래 유형·정규화된 이름의 해시). 근거 거래가 달마다 바뀌어도
  /// 같다. 없으면 [candidateKey]를 쓴다.
  final String? groupId;

  /// 2026-12-15: 홈 안내가 '새 후보'를 가릴 때 쓰는 식별값.
  String get noticeId => groupId ?? candidateKey;

  /// 2026-12-15: AI가 용도를 알아본 후보면 true다.
  bool get interpreted => meaningLabel != null;

  /// 2026-12-15: 이름 칸에 미리 채울 이름. 용도 표시명 → 원래 거래명 순서다.
  String get initialName => meaningLabel ?? originalName;

  /// 2026-12-15: 마지막으로 나간 날짜.
  calc.BusinessDate get lastDate => evidence.last.date;

  /// 2026-12-15: 근거 거래 ID.
  List<String> get evidenceIds => [for (final e in evidence) e.transactionId];

  /// 2026-12-15: 등록 버튼을 보일 수 있으면 true다.
  bool get registrable => block == RecurringRegisterBlock.none;
}

/// 2026-12-15: 후보 목록 결과. 정상 목록([RecurringCandidatesReady], 0개 포함)과 만들 수 없음을 구분한다.
sealed class RecurringCandidates {
  /// 2026-12-15: 하위 결과만 만든다.
  const RecurringCandidates();
}

/// 2026-12-15: 끝까지 받은 자료로 만든 후보 목록. 이미 등록·제외한 후보는 없다.
final class RecurringCandidatesReady extends RecurringCandidates {
  /// 2026-12-15: 후보 [items]로 만든다.
  RecurringCandidatesReady(Iterable<RecurringCandidateView> items)
    : items = List.unmodifiable(items);

  final List<RecurringCandidateView> items;

  /// 2026-12-15: [section] 구역의 후보.
  List<RecurringCandidateView> inSection(RecurringCandidateSection section) => [
    for (final item in items)
      if (item.section == section) item,
  ];
}

/// 2026-12-15: 자료를 끝까지 받지 못했거나 계산 입력이 맞지 않아 후보를 만들지 못했다. 0개로 보이지 않는다.
final class RecurringCandidatesUnavailable extends RecurringCandidates {
  /// 2026-12-15: 상태 없는 결과를 만든다.
  const RecurringCandidatesUnavailable();
}

/// 2026-12-15: 탐지 후보 [candidate]를 바로 등록할 수 없는 이유. 카드 구매거나 매달 날짜를 특정하지 못하면 등록할 수 없다.
RecurringRegisterBlock recurringRegisterBlock(
  calc.RecurringCandidate candidate,
) => candidate.kind == calc.RecurringEntryKind.cardPurchase
    ? RecurringRegisterBlock.cardPurchase
    : candidate.suggestedDay == null
    ? RecurringRegisterBlock.unknownDay
    : RecurringRegisterBlock.none;

/// 2026-12-15: 스냅샷의 등록·제외 기록에 있는 후보 키와, 그 기록의 규칙 버전·근거로 만든 calc 후보 키
/// (calc.detectRecurring과 같은 [반복 규칙 버전, 계산 규칙 버전, 정렬한 근거 ID]). 서버는 근거·규칙이 같으면 키가 달라도 다시
/// 결정할 수 없게 하므로 둘 다 뺀다.
Set<String> decidedCandidateKeys(FinancialSnapshot snapshot) => {
  for (final d
      in snapshot.recurringDecisions ?? const <RecurringDecision>[]) ...[
    d.candidateKey,
    jsonEncode([
      calc.recurringRuleVersion,
      d.ruleVersion,
      [...d.evidenceTransactionIds]..sort(),
    ]),
  ],
};

/// 2026-12-15: 스냅샷 [snapshot]과 끝까지 받은 거래 [transactions]·조회 범위 [coverage]로 반복 탐지를 한다. 이미 등록·제외한
/// 후보는 뺀다. 계산 입력이 맞지 않으면 null이다.
calc.RecurringDetection? detectOpenRecurring({
  required FinancialSnapshot snapshot,
  required List<SourceTransaction> transactions,
  required List<Coverage> coverage,
}) {
  try {
    return calc.detectRecurring(
      recurringInputFromSnapshot(
        snapshot: snapshot,
        transactions: transactions,
        coverage: coverage,
        decidedCandidateKeys: decidedCandidateKeys(snapshot),
      ),
    );
  } on calc.CalculationInputException {
    return null;
  }
}

/// 2026-12-15: [detection]의 후보로 저장된 AI 의미 결과를 조회한다(새 분석 접수·모델 호출 없음). 결과가 있는 항목만
/// 후보 키 → 항목으로 돌려준다. 조회에 실패한 묶음의 후보는 결과 없음(해석하지 못한 후보)으로 둔다. 세션이 끝났으면(401)
/// 더 조회하지 않고 null을 돌려준다(호출한 쪽이 공통 세션 만료 흐름으로 넘긴다).
Future<Map<String, AnalysisMeaningItem>?> queryRecurringMeanings({
  required AnalysisApi api,
  required FinancialSnapshot snapshot,
  required calc.RecurringDetection detection,
  required List<SourceTransaction> transactions,
}) async {
  final RecurringAnalysisPlan plan;
  try {
    plan = planRecurringAnalysis(
      snapshot: snapshot,
      detection: detection,
      transactions: transactions,
      localSessionEpoch: 0,
      triggerKind: 'A',
    );
  } on Object {
    return const {};
  }
  final found = <String, AnalysisMeaningItem>{};
  for (final batch in plan.batches) {
    final result = await api.query({
      'context': batch.input['context'],
      'semanticTaskKind': batch.input['semanticTaskKind'],
      'input': batch.input,
    });
    if (result is AnalysisSessionInvalid<AnalysisQueryResult>) return null;
    if (result is! AnalysisOk<AnalysisQueryResult>) continue;
    final availability = result.value.availability;
    if (availability != AnalysisAvailability.available &&
        availability != AnalysisAvailability.partial) {
      continue;
    }
    for (final item in result.value.items) {
      final key = batch.candidateByItemKey[item.itemKey];
      if (key != null) found[key] = item;
    }
  }
  return found;
}

/// 2026-12-15: 탐지 결과 [detection]에 AI 의미 [meanings](후보 키 → 항목)를 calc.reviewRecurring으로 결합해 화면 후보를
/// 만든다. 근거 집합이 후보와 다르거나 상태·사유가 맞지 않는 의미는 버리고 그 후보는 해석하지 못한 후보로 둔다.
/// [complete]가 false(거래를 끝까지 받지 못함)거나 결합 입력이 맞지 않으면 [RecurringCandidatesUnavailable]이다.
RecurringCandidates buildRecurringCandidates({
  required calc.RecurringDetection? detection,
  required Map<String, AnalysisMeaningItem> meanings,
  required bool complete,
}) {
  if (!complete || detection == null) {
    return const RecurringCandidatesUnavailable();
  }
  final context = detection.context;
  final accepted = <calc.RecurringMeaning>[];
  for (final candidate in detection.candidates) {
    final item = meanings[candidate.key];
    if (item == null || !_matches(item, candidate)) continue;
    accepted.add(
      calc.RecurringMeaning(
        context: context,
        candidateKey: candidate.key,
        state: item.status == 'candidate'
            ? calc.RecurringMeaningState.candidate
            : calc.RecurringMeaningState.unknown,
        evidenceIds: item.evidenceIds,
        value: item.value,
        reason: item.reason,
        reasonCode: item.reasonCode,
      ),
    );
  }
  final List<calc.RecurringSuggestion> suggestions;
  try {
    suggestions = calc.reviewRecurring(detection, accepted);
  } on calc.CalculationInputException {
    return const RecurringCandidatesUnavailable();
  }
  final today = context.businessDate;
  return RecurringCandidatesReady([
    for (final s in suggestions) _view(s, today, context.sourceVersion),
  ]);
}

/// 2026-12-15: 의미 항목 [item]이 후보 [candidate]의 근거 전체와 같고 상태·값·사유 조합이 계약에 맞으면 true다.
bool _matches(AnalysisMeaningItem item, calc.RecurringCandidate candidate) {
  final refs = item.evidenceIds.toSet();
  if (refs.length != item.evidenceIds.length ||
      refs.length != candidate.evidence.length ||
      !refs.containsAll(candidate.evidenceIds)) {
    return false;
  }
  return switch (item.status) {
    'candidate' =>
      item.value != null &&
          item.value!.trim().isNotEmpty &&
          item.reasonCode == 'supported',
    _ =>
      item.value == null &&
          const {
            'insufficient_evidence',
            'conflicting_evidence',
            'outside_taxonomy',
          }.contains(item.reasonCode),
  };
}

/// 2026-12-15: 검토 결과 [s]를 화면 후보로 바꾼다. 오늘 [today]로 첫 달을 정한다(이번 달 이미 나감이면 다음 달, 날짜만 지났으면 이번 달).
RecurringCandidateView _view(
  calc.RecurringSuggestion s,
  calc.BusinessDate today,
  String sourceVersion,
) {
  final candidate = s.candidate;
  final evidence = [...candidate.evidence]
    ..sort((a, b) => a.date!.compareTo(b.date!));
  final card = candidate.kind == calc.RecurringEntryKind.cardPurchase;
  final block = recurringRegisterBlock(candidate);
  final note = s.alreadyObservedThisMonth
      ? RecurringFirstMonthNote.paidThisMonth
      : s.reviews.contains(calc.RecurringReviewReason.elapsedDate)
      ? RecurringFirstMonthNote.dayPassed
      : RecurringFirstMonthNote.none;
  final meaning = s.meaning;
  return RecurringCandidateView(
    candidateKey: candidate.key,
    sourceVersion: sourceVersion,
    originalName: evidence.last.name ?? candidate.normalizedName,
    meaningLabel: meaning?.state == calc.RecurringMeaningState.candidate
        ? recurringMeaningLabel(meaning!.value)
        : null,
    amountKrw: candidate.suggestedAmountKrw,
    monthlyDay: candidate.suggestedDay,
    firstMonth: block == RecurringRegisterBlock.none
        ? _month(today, next: note == RecurringFirstMonthNote.paidThisMonth)
        : null,
    firstMonthNote: block == RecurringRegisterBlock.none
        ? note
        : RecurringFirstMonthNote.none,
    block: block,
    section: block != RecurringRegisterBlock.none
        ? RecurringCandidateSection.other
        : s.isThisMonthCashCandidate
        ? RecurringCandidateSection.thisMonth
        : RecurringCandidateSection.needsCheck,
    paidThisMonth: s.alreadyObservedThisMonth,
    withdrawalAccountId: card ? null : candidate.instrumentId,
    groupId: sha256
        .convert(
          utf8.encode(
            jsonEncode([
              candidate.instrumentId,
              candidate.kind.name,
              candidate.normalizedName,
            ]),
          ),
        )
        .toString(),
    evidence: [
      for (final e in evidence)
        RecurringEvidenceRow(
          transactionId: e.id,
          date: e.date!,
          amountKrw: e.amountKrw,
        ),
    ],
  );
}

/// 2026-12-15: [today]의 달(또는 [next]면 다음 달)을 YYYY-MM으로 반환한다.
String _month(calc.BusinessDate today, {required bool next}) {
  final year = next && today.month == 12 ? today.year + 1 : today.year;
  final month = next ? today.month % 12 + 1 : today.month;
  return '$year-${month.toString().padLeft(2, '0')}';
}

import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/analysis/recurring_candidates.dart';
import 'package:payse/data/connection/financial_api.dart';
import 'package:payse/data/financial_snapshot.dart';

import 'plan_write_test_utils.dart';

/// 2026-12-15: 성공 결과의 Snapshot을 읽는다.
FinancialSnapshot _ok(FinancialOutcome<WriteSuccess> outcome) =>
    FinancialSnapshot.fromJson(
      (outcome as FinancialOk<WriteSuccess>).value.snapshot,
    );

/// 2026-12-15: [snapshot]에서 바로 등록할 수 있는 첫 후보.
RecurringCandidateView _registrable(FinancialSnapshot snapshot) {
  final result = buildRecurringCandidates(
    detection: detectOpenRecurring(
      snapshot: snapshot,
      transactions: snapshot.transactions!,
      coverage: snapshot.coverage,
    ),
    meanings: const {},
    complete: true,
  );
  return (result as RecurringCandidatesReady).items.firstWhere(
    (c) => c.registrable,
  );
}

/// 2026-12-15: 후보 [c]의 등록 요청. [month]로 첫 달을 바꿀 수 있다.
RecurringDecisionInput _approve(RecurringCandidateView c, {String? month}) =>
    RecurringDecisionInput(
      candidateKey: c.candidateKey,
      sourceVersion: c.sourceVersion,
      evidenceTransactionIds: c.evidenceIds,
      normalizedName: c.initialName,
      plan: RecurringPlanInput(
        firstOccurrenceMonth: month ?? c.firstMonth!,
        label: ' 통신 요금 ',
        amountKrw: c.amountKrw,
        monthlyDay: c.monthlyDay!,
        withdrawalAccountId: c.withdrawalAccountId!,
      ),
    );

/// 2026-12-15: 후보 [c]의 제외 요청.
RecurringDecisionInput _exclude(RecurringCandidateView c) =>
    RecurringDecisionInput(
      candidateKey: c.candidateKey,
      sourceVersion: c.sourceVersion,
      evidenceTransactionIds: c.evidenceIds,
      normalizedName: c.initialName,
    );

/// 2026-12-15: [outcome]이 [status]·[code]의 거절이면 통과한다.
void _rejected(
  FinancialOutcome<WriteSuccess> outcome,
  int status,
  String code,
) {
  expect(outcome, isA<FinancialInvalid<WriteSuccess>>());
  final invalid = outcome as FinancialInvalid<WriteSuccess>;
  expect((invalid.status, invalid.code), (status, code));
}

void main() {
  group('POST /recurring-decisions(가짜 서버)', () {
    test('등록하면 결정·계획·첫 버전이 한 번에 저장되고 후보에서 빠진다', () async {
      final s = await connectPlan(planSource());
      final candidate = _registrable(s.snapshot);
      final next = _ok(
        await s.repository.decideRecurring(
          _approve(candidate),
          writeOf(s.snapshot, 'approve-1'),
        ),
      );

      final decision = next.recurringDecisions!.singleWhere(
        (d) => d.candidateKey == candidate.candidateKey,
      );
      expect(decision.decision, 'approved');
      expect(decision.planId, isNotNull);
      expect(
        int.parse(next.dataVersion),
        int.parse(s.snapshot.dataVersion) + 1,
      );
      expect(decidedCandidateKeys(next), contains(candidate.candidateKey));
      final again = buildRecurringCandidates(
        detection: detectOpenRecurring(
          snapshot: next,
          transactions: next.transactions!,
          coverage: next.coverage,
        ),
        meanings: const {},
        complete: true,
      );
      expect(
        (again as RecurringCandidatesReady).items.map((c) => c.candidateKey),
        isNot(contains(candidate.candidateKey)),
      );
    });

    test('예전 형식 키로 저장한 결정도 근거·규칙이 같으면 후보에서 빠지고, 남은 후보는 모두 제외할 수 있다', () async {
      final s = await connectPlan(planSource());
      final legacy = s.snapshot.recurringDecisions!.singleWhere(
        (d) => d.candidateKey == 'fixture/telecom/three-months',
      );
      var snapshot = s.snapshot;
      for (var i = 0; ; i++) {
        final open = buildRecurringCandidates(
          detection: detectOpenRecurring(
            snapshot: snapshot,
            transactions: snapshot.transactions!,
            coverage: snapshot.coverage,
          ),
          meanings: const {},
          complete: true,
        );
        final items = (open as RecurringCandidatesReady).items;
        expect(
          items.where(
            (c) =>
                c.evidenceIds.toSet().containsAll(
                  legacy.evidenceTransactionIds,
                ) &&
                c.evidenceIds.length == legacy.evidenceTransactionIds.length,
          ),
          isEmpty,
        );
        if (items.isEmpty) break;
        snapshot = _ok(
          await s.repository.decideRecurring(
            _exclude(items.first),
            writeOf(snapshot, 'exclude-$i'),
          ),
        );
      }
    });

    test('제외는 계획 없이 결정만 저장한다', () async {
      final s = await connectPlan(planSource());
      final candidate = _registrable(s.snapshot);
      final next = _ok(
        await s.repository.decideRecurring(
          _exclude(candidate),
          writeOf(s.snapshot, 'exclude-1'),
        ),
      );
      final decision = next.recurringDecisions!.singleWhere(
        (d) => d.candidateKey == candidate.candidateKey,
      );
      expect((decision.decision, decision.planId), ('excluded', null));
    });

    test('같은 근거를 다시 결정하면 409 RELATION_CONFLICT, 같은 키 재전송은 replay', () async {
      final s = await connectPlan(planSource());
      final candidate = _registrable(s.snapshot);
      final write = writeOf(s.snapshot, 'approve-dup');
      final first = _ok(
        await s.repository.decideRecurring(_approve(candidate), write),
      );
      final replay = await s.repository.decideRecurring(
        _approve(candidate),
        write,
      );
      expect((replay as FinancialOk<WriteSuccess>).value.replayed, isTrue);
      _rejected(
        await s.repository.decideRecurring(
          _exclude(candidate),
          writeOf(first, 'exclude-dup'),
        ),
        409,
        'RELATION_CONFLICT',
      );
    });

    test('첫 달이 기준 달보다 이르거나 근거가 3개 미만이면 422, 원천 버전이 다르면 STALE_DATA', () async {
      final s = await connectPlan(planSource());
      final candidate = _registrable(s.snapshot);
      _rejected(
        await s.repository.decideRecurring(
          _approve(candidate, month: '2020-01'),
          writeOf(s.snapshot, 'old-month'),
        ),
        422,
        'VALIDATION_FAILED',
      );
      _rejected(
        await s.repository.decideRecurring(
          RecurringDecisionInput(
            candidateKey: candidate.candidateKey,
            sourceVersion: candidate.sourceVersion,
            evidenceTransactionIds: candidate.evidenceIds.take(2),
            normalizedName: candidate.initialName,
          ),
          writeOf(s.snapshot, 'few'),
        ),
        422,
        'VALIDATION_FAILED',
      );
      expect(
        await s.repository.decideRecurring(
          RecurringDecisionInput(
            candidateKey: candidate.candidateKey,
            sourceVersion: 'other-source',
            evidenceTransactionIds: candidate.evidenceIds,
            normalizedName: candidate.initialName,
          ),
          writeOf(s.snapshot, 'stale'),
        ),
        isA<FinancialStaleData<WriteSuccess>>(),
      );
    });
  });
}

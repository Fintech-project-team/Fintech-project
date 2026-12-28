import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/analysis/analysis_identity.dart';
import 'package:payse/data/analysis/recurring_analysis_input.dart';
import 'package:payse/data/financial_snapshot.dart';
import 'package:payse/data/analysis/analysis_api.dart';
import 'package:payse/data/analysis/recurring_candidates.dart';
import 'package:payse_calculation/payse_calculation.dart' as calc;

/// 2026-12-15: [asOf] 기준 계산 문맥.
calc.CalculationContext _context(String asOf) => calc.CalculationContext(
  dataVersion: '7',
  sourceVersion: 'src-1',
  ruleVersion: calc.supportedRuleVersion,
  asOf: asOf,
  inputRevision: 0,
);

/// 2026-12-15: [key] 후보. [dates]는 근거 날짜(YYYY-MM-DD), [day]는 매달 날짜, [card]면 카드 구매다.
calc.RecurringCandidate _candidate(
  calc.CalculationContext context,
  String key, {
  required List<String> dates,
  int? day,
  bool card = false,
  String name = 'KT(소혜연)',
}) => calc.RecurringCandidate(
  key: key,
  context: context,
  instrumentId: card ? 'card-1' : 'acct-1',
  kind: card
      ? calc.RecurringEntryKind.cardPurchase
      : calc.RecurringEntryKind.accountOutflow,
  normalizedName: calc.normalizeRecurringName(name),
  evidence: [
    for (final (i, d) in dates.indexed)
      calc.RecurringEntry(
        id: '$key-tx$i',
        instrumentId: card ? 'card-1' : 'acct-1',
        kind: card
            ? calc.RecurringEntryKind.cardPurchase
            : calc.RecurringEntryKind.accountOutflow,
        name: name,
        date: calc.BusinessDate.parse(d, 'date'),
        amountKrw: 52000 + i * 100,
        confirmed: true,
      ),
  ],
  suggestedAmountKrw: 52100,
  suggestedDay: day,
  amountVaries: false,
);

/// 2026-12-15: 후보 [candidates]의 탐지 결과.
calc.RecurringDetection _detection(
  calc.CalculationContext context,
  List<calc.RecurringCandidate> candidates,
) => calc.RecurringDetection(
  context,
  calc.BusinessDate.parse('2026-09-14', 'start'),
  candidates,
  const [],
);

/// 2026-12-15: 후보 [c]의 AI 의미 항목.
AnalysisMeaningItem _meaning(
  calc.RecurringCandidate c, {
  String status = 'candidate',
  String? value = 'telecom',
  String reasonCode = 'supported',
  List<String>? evidence,
}) => AnalysisMeaningItem(
  itemKey: 'recurring-0',
  status: status,
  value: value,
  reasonCode: reasonCode,
  reason: '이유',
  evidenceIds: evidence ?? c.evidenceIds,
);

/// 2026-12-15: 정상 목록의 후보.
List<RecurringCandidateView> _items(RecurringCandidates r) =>
    (r as RecurringCandidatesReady).items;

void main() {
  final today = _context('2026-12-15T12:00:00+09:00');

  group('AI 의미 결합', () {
    test('알아본 후보는 용도 표시명이 이름 칸에, 원래 거래명은 대소문자 그대로 남는다', () {
      final c = _candidate(
        today,
        'k1',
        dates: ['2026-09-20', '2026-10-21', '2026-11-20'],
        day: 20,
      );
      final view = _items(
        buildRecurringCandidates(
          detection: _detection(today, [c]),
          meanings: {'k1': _meaning(c)},
          complete: true,
        ),
      ).single;
      expect(view.interpreted, isTrue);
      expect(view.initialName, '통신 요금');
      expect(view.originalName, 'KT(소혜연)');
    });

    test('unknown·결과 없음은 해석하지 못한 후보로 원래 거래명을 쓴다', () {
      final c = _candidate(
        today,
        'k1',
        dates: ['2026-09-20', '2026-10-21', '2026-11-20'],
        day: 20,
        name: 'KCP*결제12',
      );
      for (final meanings in [
        {
          'k1': _meaning(
            c,
            status: 'unknown',
            value: null,
            reasonCode: 'insufficient_evidence',
          ),
        },
        <String, AnalysisMeaningItem>{},
      ]) {
        final view = _items(
          buildRecurringCandidates(
            detection: _detection(today, [c]),
            meanings: meanings,
            complete: true,
          ),
        ).single;
        expect((view.interpreted, view.initialName), (false, 'KCP*결제12'));
      }
    });

    test('근거 집합이 다르거나 사유가 맞지 않는 의미는 버리고 목록은 유지한다', () {
      final c = _candidate(
        today,
        'k1',
        dates: ['2026-09-20', '2026-10-21', '2026-11-20'],
        day: 20,
      );
      for (final bad in [
        _meaning(c, evidence: c.evidenceIds.take(2).toList()),
        _meaning(c, reasonCode: 'insufficient_evidence'),
      ]) {
        final result = buildRecurringCandidates(
          detection: _detection(today, [c]),
          meanings: {'k1': bad},
          complete: true,
        );
        expect(_items(result).single.interpreted, isFalse);
      }
    });

    test('자료를 끝까지 받지 못했거나 탐지가 없으면 0개가 아닌 만들 수 없음이다', () {
      expect(
        buildRecurringCandidates(
          detection: _detection(today, const []),
          meanings: const {},
          complete: false,
        ),
        isA<RecurringCandidatesUnavailable>(),
      );
      expect(
        buildRecurringCandidates(
          detection: null,
          meanings: const {},
          complete: true,
        ),
        isA<RecurringCandidatesUnavailable>(),
      );
      expect(
        _items(
          buildRecurringCandidates(
            detection: _detection(today, const []),
            meanings: const {},
            complete: true,
          ),
        ),
        isEmpty,
      );
    });
  });

  group('구역과 계산에 넣을 첫 달', () {
    test('이번 달 아직 안 나간 후보는 이번 달 구역, 첫 달은 이번 달', () {
      final view = _items(
        buildRecurringCandidates(
          detection: _detection(today, [
            _candidate(
              today,
              'k1',
              dates: ['2026-09-20', '2026-10-21', '2026-11-20'],
              day: 20,
            ),
          ]),
          meanings: const {},
          complete: true,
        ),
      ).single;
      expect(
        (view.section, view.firstMonth, view.firstMonthNote, view.registrable),
        (
          RecurringCandidateSection.thisMonth,
          '2026-12',
          RecurringFirstMonthNote.none,
          true,
        ),
      );
      expect(view.lastDate, calc.BusinessDate.parse('2026-11-20', 'd'));
      expect(view.withdrawalAccountId, 'acct-1');
    });

    test('이번 달 이미 나간 후보는 확인 구역, 첫 달은 다음 해 1월', () {
      final view = _items(
        buildRecurringCandidates(
          detection: _detection(today, [
            _candidate(
              today,
              'k1',
              dates: ['2026-10-05', '2026-11-04', '2026-12-05'],
              day: 5,
            ),
          ]),
          meanings: const {},
          complete: true,
        ),
      ).single;
      expect(
        (
          view.section,
          view.paidThisMonth,
          view.firstMonth,
          view.firstMonthNote,
        ),
        (
          RecurringCandidateSection.needsCheck,
          true,
          '2027-01',
          RecurringFirstMonthNote.paidThisMonth,
        ),
      );
    });

    test('날짜가 지났는데 이번 달 출금이 없으면 확인 구역, 이번 달부터 등록할 수 있다', () {
      final view = _items(
        buildRecurringCandidates(
          detection: _detection(today, [
            _candidate(
              today,
              'k1',
              dates: ['2026-09-05', '2026-10-05', '2026-11-05'],
              day: 5,
            ),
          ]),
          meanings: const {},
          complete: true,
        ),
      ).single;
      expect(
        (view.section, view.firstMonth, view.firstMonthNote, view.registrable),
        (
          RecurringCandidateSection.needsCheck,
          '2026-12',
          RecurringFirstMonthNote.dayPassed,
          true,
        ),
      );
    });

    test('날짜를 모르는 후보·카드 구매 후보는 등록할 수 없고 첫 달이 없다', () {
      final views = _items(
        buildRecurringCandidates(
          detection: _detection(today, [
            _candidate(
              today,
              'no-day',
              dates: ['2026-09-20', '2026-10-21', '2026-11-20'],
            ),
            _candidate(
              today,
              'card',
              dates: ['2026-09-12', '2026-10-12', '2026-11-12'],
              day: 12,
              card: true,
            ),
          ]),
          meanings: const {},
          complete: true,
        ),
      );
      final byKey = {for (final v in views) v.candidateKey: v};
      expect(
        (byKey['no-day']!.block, byKey['no-day']!.firstMonth),
        (RecurringRegisterBlock.unknownDay, null),
      );
      expect(
        (
          byKey['card']!.block,
          byKey['card']!.firstMonth,
          byKey['card']!.withdrawalAccountId,
        ),
        (RecurringRegisterBlock.cardPurchase, null, null),
      );
      expect(
        views.every((v) => v.section == RecurringCandidateSection.other),
        isTrue,
      );
    });
  });

  group('결과 조회 응답 읽기', () {
    Map<String, Object?> response(Object? result) => {
      'contractVersion': 'PAYSE-ANALYSIS-1',
      'resultAvailability': 'available',
      'context': <String, Object?>{},
      'result': result,
    };

    test('result.items의 의미·근거를 읽고 AI 이름은 쓰지 않는다', () {
      final parsed = AnalysisQueryResult.fromJson(
        response({
          'meaningPolicyVersion': 'PAYSE-MEANING-1',
          'items': [
            {
              'itemId': 'm-1',
              'interpretation': {
                'itemKey': 'recurring-0',
                'meaning': {
                  'status': 'candidate',
                  'value': 'telecom',
                  'reasonCode': 'supported',
                },
                'reason': '통신사 정기 출금',
                'evidenceTransactionIds': ['a', 'b', 'c'],
                'candidateKey': 'k1',
                'name': 'KT 휴대폰 요금',
              },
            },
          ],
          'itemAvailability': const <Object?>[],
        }),
      )!;
      final item = parsed.items.single;
      expect(
        (item.itemKey, item.status, item.value, item.reasonCode),
        ('recurring-0', 'candidate', 'telecom', 'supported'),
      );
      expect(item.evidenceIds, ['a', 'b', 'c']);
    });

    test('본문이 없으면 빈 목록, items 형식이 틀리면 형식 오류(null)다', () {
      expect(AnalysisQueryResult.fromJson(response(null))!.items, isEmpty);
      expect(
        AnalysisQueryResult.fromJson(
          response({
            'items': [
              {
                'interpretation': {'itemKey': 'recurring-0'},
              },
            ],
          }),
        ),
        isNull,
      );
    });
  });
  test('결과 조회 입력의 의미 대상 지문은 분석 시작 시각·계기와 무관하다(시작 때 저장한 결과를 찾는다)', () {
    final snapshot = FinancialSnapshot.fromJson(
      jsonDecode(
        File('../api/fixtures/generated-v4/snapshots/demo-life.json')
            .readAsStringSync(),
      ),
    );
    final transactions = snapshot.transactions!;
    final detection = detectOpenRecurring(
      snapshot: snapshot,
      transactions: transactions,
      coverage: snapshot.coverage,
    )!;
    Set<String> keys(int epoch, String trigger) => {
      for (final batch in planRecurringAnalysis(
        snapshot: snapshot,
        detection: detection,
        transactions: transactions,
        localSessionEpoch: epoch,
        triggerKind: trigger,
      ).batches)
        for (final item in identifyAnalysisInput(batch.input).items)
          item.memoryKey,
    };
    expect(keys(0, 'A'), isNotEmpty);
    expect(keys(0, 'A'), keys(1765780000000, 'B'));
  });

  group('홈 안내용 식별값', () {
    final today = _context('2026-12-14T12:00:00+09:00');
    RecurringCandidateView one(calc.RecurringCandidate c) => _items(
      buildRecurringCandidates(
        detection: _detection(today, [c]),
        meanings: const {},
        complete: true,
      ),
    ).single;

    test('같은 지출의 근거 거래가 한 달 밀리면 후보 키는 바뀌어도 안내 식별값은 같다', () {
      final before = one(
        _candidate(
          today,
          'nov',
          dates: ['2026-08-20', '2026-09-20', '2026-10-20'],
          day: 20,
        ),
      );
      final after = one(
        _candidate(
          today,
          'dec',
          dates: ['2026-09-20', '2026-10-20', '2026-11-20'],
          day: 20,
        ),
      );
      expect(before.candidateKey, isNot(after.candidateKey));
      expect(before.evidenceIds, isNot(after.evidenceIds));
      expect(before.noticeId, after.noticeId);
    });

    test('다른 이름·계좌 유형의 지출은 안내 식별값이 다르다', () {
      final kt = one(
        _candidate(
          today,
          'a',
          dates: ['2026-09-20', '2026-10-20', '2026-11-20'],
          day: 20,
        ),
      );
      final gym = one(
        _candidate(
          today,
          'b',
          dates: ['2026-09-20', '2026-10-20', '2026-11-20'],
          day: 20,
          name: '헬스장',
        ),
      );
      final card = one(
        _candidate(
          today,
          'c',
          dates: ['2026-09-20', '2026-10-20', '2026-11-20'],
          day: 20,
          card: true,
        ),
      );
      expect({kt.noticeId, gym.noticeId, card.noticeId}, hasLength(3));
    });

    test('날짜를 모르던 후보가 날짜가 정해져 등록 가능해져도 같은 지출로 알아본다(확인 기록이 없으면 새 후보)', () {
      final blocked = one(
        _candidate(
          today,
          'x',
          dates: ['2026-09-20', '2026-10-24', '2026-11-20'],
        ),
      );
      final ready = one(
        _candidate(
          today,
          'y',
          dates: ['2026-10-20', '2026-11-20', '2026-12-10'],
          day: 20,
        ),
      );
      expect(blocked.registrable, isFalse);
      expect(ready.registrable, isTrue);
      expect(blocked.noticeId, ready.noticeId);
    });
  });
  group('실제 거래 입력부터 만든 홈 안내용 식별값', () {
    const accountId = '6069b37a-abf5-56fc-8bf0-153f5301fd1c';

    /// 2026-12-17: 데모 스냅샷의 계좌·조회 범위는 두고, 거래·결정 기록만 [withdrawals]로 바꾼 스냅샷. 날짜는 출금일이다.
    FinancialSnapshot snapshotWith(String asOf, List<String> withdrawals) {
      final json = jsonDecode(
        File('../api/fixtures/generated-v4/snapshots/demo-life.json')
            .readAsStringSync(),
      ) as Map<String, dynamic>;
      json
        ..['asOf'] = asOf
        ..['recurringDecisions'] = <Object?>[]
        ..['transactionRelations'] = <Object?>[]
        ..['transactions'] = [
          for (final (i, date) in withdrawals.indexed)
            {
              'userId': json['userId'],
              'sourceRef': 'test/kt/$i',
              'sourceVersion': json['sourceVersion'],
              'transactionId': 'kt-$i-$date',
              'accountId': accountId,
              'cardId': null,
              'recordKind': 'account_entry',
              'amountKRW': 52000,
              'direction': 'out',
              'status': 'posted',
              'merchantName': 'KT(소혜연)',
              'description': '자동이체',
              'purchaseDate': null,
              'withdrawalDate': date,
              'refundDate': null,
              'cancellationDate': null,
              'bookingDate': date,
              'occurredAt': null,
              'occurredAtBasis': null,
              'balanceReflected': true,
              'reflectionReason': 'reflected',
              'originalTransactionId': null,
              'payseTransactionType': 'expense',
              'installmentCurrent': null,
              'installmentTotal': null,
            },
        ];
      for (final c in json['coverage'] as List<dynamic>) {
        (c as Map<String, dynamic>)['requestedEnd'] = asOf.substring(0, 10);
        c['coveredRanges'] = [
          {'start': c['requestedStart'], 'end': asOf.substring(0, 10)},
        ];
      }
      return FinancialSnapshot.fromJson(json);
    }

    /// 2026-12-17: 스냅샷의 거래를 끝까지 받은 것으로 보고 후보 목록을 만든다.
    List<RecurringCandidateView> candidatesOf(FinancialSnapshot snapshot) {
      final detection = detectOpenRecurring(
        snapshot: snapshot,
        transactions: snapshot.transactions!,
        coverage: snapshot.coverage,
      );
      return _items(
        buildRecurringCandidates(
          detection: detection,
          meanings: const {},
          complete: true,
        ),
      );
    }

    test('같은 지출의 근거 거래가 한 달 밀려도 후보 키는 바뀌고 안내 식별값은 같다', () {
      final before = candidatesOf(
        snapshotWith('2026-12-14T12:00:00+09:00', [
          '2026-09-20',
          '2026-10-20',
          '2026-11-20',
        ]),
      ).single;
      final after = candidatesOf(
        snapshotWith('2027-01-14T12:00:00+09:00', [
          '2026-09-20',
          '2026-10-20',
          '2026-11-20',
          '2026-12-20',
        ]),
      ).single;
      expect(before.registrable, isTrue);
      expect(after.registrable, isTrue);
      expect(before.candidateKey, isNot(after.candidateKey));
      expect(before.evidenceIds, isNot(after.evidenceIds));
      expect(before.noticeId, after.noticeId);
    });

    test('나가는 날을 정하지 못해 등록할 수 없던 지출이 날짜가 안정되면 등록 가능해져도 같은 지출이다', () {
      final blocked = candidatesOf(
        snapshotWith('2026-12-14T12:00:00+09:00', [
          '2026-09-20',
          '2026-10-24',
          '2026-11-20',
        ]),
      ).single;
      final ready = candidatesOf(
        snapshotWith('2027-01-14T12:00:00+09:00', [
          '2026-10-20',
          '2026-11-20',
          '2026-12-20',
        ]),
      ).single;
      expect(blocked.registrable, isFalse);
      expect(blocked.block, RecurringRegisterBlock.unknownDay);
      expect(ready.registrable, isTrue);
      expect(blocked.noticeId, ready.noticeId);
    });
  });
}

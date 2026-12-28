import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/analysis/analysis_api.dart' show AnalysisApi;
import 'package:payse/data/analysis/recurring_candidates.dart';
import 'package:payse/data/connection/financial_api.dart';
import 'package:payse/data/financial_snapshot.dart';
import 'package:payse/features/overview/home_calculation.dart';
import 'package:payse/features/overview/overview_links.dart';
import 'package:payse/features/planning/plan_screen.dart';
import 'package:payse/features/planning/recurring_candidate_store.dart';
import 'package:payse/features/planning/recurring_candidates_screen.dart';
import 'package:payse/shared/design/payse_theme.dart';
import 'package:payse/shared/design/primary_button.dart';

import '../../data/connection/plan_write_test_utils.dart';
import '../connection/connection_test_support.dart';

typedef _Host = ({
  FlakyRepository flaky,
  RecurringCandidateStore store,
  PlanSession session,
});

/// 2026-12-15: 가짜 서버에 연결한 계획 탭을 그린다. [prepare]가 있으면 그리기 전에 저장소로 먼저 결정해 둔다.
Future<_Host> _pump(
  WidgetTester tester, {
  AnalysisApi? api,
  Future<FinancialSnapshot> Function(PlanSession session)? prepare,
}) async {
  tester.view.physicalSize = const Size(390, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final session = (await tester.runAsync(() => connectPlan(planSource())))!;
  final start = prepare == null
      ? session.snapshot
      : (await tester.runAsync(() => prepare(session)))!;
  final flaky = FlakyRepository(session.repository);
  final state = ValueNotifier<OverviewState>((
    calculation: computeHomeCalculation(start),
    history: null,
  ));
  addTearDown(state.dispose);
  late final RecurringCandidateStore store;
  final writer = (
    repository: flaky,
    policy: instantPolicy(),
    onSessionInvalid: () {},
    onSnapshot: (FinancialSnapshot s) {
      state.value = (calculation: computeHomeCalculation(s), history: null);
      store.update(s);
    },
  );
  store = RecurringCandidateStore(writer: writer, api: api);
  addTearDown(store.dispose);
  store.update(start);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPayseTheme(),
      home: Scaffold(
        body: PlanScreen(
          links: OverviewLinks(state: state, writer: writer, recurring: store),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (flaky: flaky, store: store, session: session);
}

/// 2026-12-15: 지금 목록의 후보.
List<RecurringCandidateView> _items(RecurringCandidateStore store) =>
    (store.value! as RecurringCandidatesReady).items;

/// 2026-12-15: 계획 탭 줄로 목록을 열고 [candidate] 행을 눌러 등록 화면을 연다.
Future<void> _openRegister(
  WidgetTester tester,
  RecurringCandidateView candidate,
) async {
  await tester.tap(find.byKey(const ValueKey('plan-recurring')));
  await tester.pumpAndSettle();
  final row = find.byKey(ValueKey('recurring-row-${candidate.candidateKey}'));
  if (candidate.section == RecurringCandidateSection.other) {
    final header = find.byKey(const ValueKey('recurring-section-other'));
    await tester.scrollUntilVisible(header, 200);
    await tester.tap(header);
    await tester.pumpAndSettle();
  }
  await tester.scrollUntilVisible(row, 200);
  await tester.tap(row);
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('계획 탭 줄은 확인할 후보 수를 보이고, 목록은 구역별로 이름·매달 날짜·횟수·금액을 보인다', (
    tester,
  ) async {
    final host = await _pump(tester);
    final items = _items(host.store);
    expect(items, isNotEmpty);
    expect(find.text('반복 지출 후보'), findsOneWidget);
    expect(
      find.text('${items.where((c) => c.registrable).length}개 확인 필요'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('plan-recurring')));
    await tester.pumpAndSettle();
    final first = items.firstWhere((c) => c.registrable);
    final row = find.byKey(ValueKey('recurring-row-${first.candidateKey}'));
    expect(row, findsOneWidget);
    expect(
      find.descendant(of: row, matching: find.text(first.originalName)),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: row,
        matching: find.textContaining('${first.evidence.length}번 나갔어요'),
      ),
      findsOneWidget,
    );
    for (final section in RecurringCandidateSection.values) {
      final count = items.where((c) => c.section == section).length;
      expect(
        find.byKey(ValueKey('recurring-section-${section.name}')),
        count == 0 ? findsNothing : findsOneWidget,
      );
    }
  });

  testWidgets('용도를 모르는 후보: 이름 칸에 원래 거래명, 규칙 문장, 등록하면 목록에서 빠지고 알림', (
    tester,
  ) async {
    final host = await _pump(tester);
    final before = _items(host.store);
    final candidate = before.firstWhere((c) => c.registrable);
    await _openRegister(tester, candidate);

    final field = find.descendant(
      of: find.byKey(const ValueKey('recurring-name')),
      matching: find.byType(TextField),
    );
    expect(
      tester.widget<TextField>(field).controller!.text,
      candidate.originalName,
    );
    expect(find.text('원래 거래명: ${candidate.originalName}'), findsOneWidget);
    expect(find.byKey(const ValueKey('recurring-rule')), findsOneWidget);
    expect(find.text('계산에 넣을 첫 달'), findsOneWidget);

    await tester.enterText(field, '');
    await tester.pump();
    expect(find.text('이름을 입력해 주세요.'), findsOneWidget);
    expect(
      tester
          .widget<PrimaryButton>(
            find.byKey(const ValueKey('recurring-register')),
          )
          .onPressed,
      isNull,
    );
    await tester.enterText(field, '  헬스장  ');
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('recurring-register')));
    await tester.pumpAndSettle();

    final (op, _, body) = host.flaky.calls.single;
    expect(op, 'recurring-decision');
    final json = body! as Map<String, Object?>;
    expect(json['decision'], 'approved');
    expect(json['normalizedName'], '헬스장');
    expect((json['plan']! as Map)['label'], '헬스장');
    expect(json['evidenceTransactionIds'], candidate.evidenceIds);

    expect(find.byKey(const ValueKey('recurring-approved')), findsOneWidget);
    expect(
      find.byKey(ValueKey('recurring-row-${candidate.candidateKey}')),
      findsNothing,
    );
    expect(host.store.openCount, before.where((c) => c.registrable).length - 1);
  });

  testWidgets('용도를 알아본 후보: 이름 칸에 용도 표시명, 아래 원래 거래명, 규칙 문장 없음', (tester) async {
    final host = await _pump(tester);
    final c = _items(host.store).firstWhere((c) => c.registrable);
    final interpreted = RecurringCandidateView(
      candidateKey: c.candidateKey,
      sourceVersion: c.sourceVersion,
      originalName: c.originalName,
      meaningLabel: '통신 요금',
      amountKrw: c.amountKrw,
      monthlyDay: c.monthlyDay,
      firstMonth: c.firstMonth,
      firstMonthNote: RecurringFirstMonthNote.paidThisMonth,
      block: c.block,
      section: c.section,
      paidThisMonth: true,
      withdrawalAccountId: c.withdrawalAccountId,
      evidence: c.evidence,
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPayseTheme(),
        home: RecurringRegisterScreen(
          store: host.store,
          snapshot: host.store.basis!,
          candidate: interpreted,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final field = find.descendant(
      of: find.byKey(const ValueKey('recurring-name')),
      matching: find.byType(TextField),
    );
    expect(tester.widget<TextField>(field).controller!.text, '통신 요금');
    expect(find.text('원래 거래명: ${c.originalName}'), findsOneWidget);
    expect(find.byKey(const ValueKey('recurring-rule')), findsNothing);
    expect(find.text('이번 달은 이미 나가서 다음 달부터 계산해요.'), findsOneWidget);
  });

  testWidgets('카드 구매 후보는 등록하기 없이 이유와 제외만 보인다', (tester) async {
    final host = await _pump(tester);
    final card = _items(host.store)
        .firstWhere((c) => c.block == RecurringRegisterBlock.cardPurchase);
    await _openRegister(tester, card);
    expect(find.byKey(const ValueKey('recurring-register')), findsNothing);
    expect(find.byKey(const ValueKey('recurring-blocked')), findsOneWidget);
    expect(find.byKey(const ValueKey('recurring-exclude')), findsOneWidget);
    expect(find.text('계산에 넣을 첫 달'), findsNothing);
  });

  testWidgets('반복 지출이 아니에요: 제외 요청 후 목록 알림', (tester) async {
    final host = await _pump(tester);
    final candidate = _items(host.store).first;
    await _openRegister(tester, candidate);
    await tester.tap(find.byKey(const ValueKey('recurring-exclude')));
    await tester.pumpAndSettle();

    final json = host.flaky.calls.single.$3! as Map<String, Object?>;
    expect(json['decision'], 'excluded');
    expect(json['plan'], isNull);
    expect(json['normalizedName'], candidate.initialName);
    expect(find.text('후보에서 뺐어요. 다시 제안하지 않아요.'), findsOneWidget);
    expect(
      find.byKey(ValueKey('recurring-row-${candidate.candidateKey}')),
      findsNothing,
    );
  });

  testWidgets('서버가 거절하면 저장 실패 띠를 보이고 후보는 남는다', (tester) async {
    final host = await _pump(tester);
    final candidate = _items(host.store).firstWhere((c) => c.registrable);
    final before = host.store.openCount;
    await _openRegister(tester, candidate);
    host.flaky.scripted.add(
      const FinancialInvalid(status: 409, code: 'RELATION_CONFLICT'),
    );
    await tester.tap(find.byKey(const ValueKey('recurring-register')));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('recurring-band-rejected')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('recurring-name')), findsOneWidget);
    expect(host.store.openCount, before);
  });

  testWidgets('응답을 잃으면 결과 불명 띠, 다시 누르면 같은 작업 키로 한 번만 저장된다', (tester) async {
    final host = await _pump(tester);
    final candidate = _items(host.store).firstWhere((c) => c.registrable);
    await _openRegister(tester, candidate);
    host.flaky.lose = 1;
    await tester.tap(find.byKey(const ValueKey('recurring-register')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('recurring-band-unknown')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('recurring-register')));
    await tester.pumpAndSettle();
    final keys = [for (final c in host.flaky.calls) c.$2.idempotencyKey];
    expect(keys, hasLength(2));
    expect(keys.toSet(), hasLength(1));
    expect(find.byKey(const ValueKey('recurring-approved')), findsOneWidget);
  });

  testWidgets('자료가 바뀌었으면 저장하지 않고 목록으로 돌아가 알린다', (tester) async {
    final host = await _pump(tester);
    final candidate = _items(host.store).firstWhere((c) => c.registrable);
    await _openRegister(tester, candidate);
    host.flaky.scripted.add(const FinancialStaleData());
    await tester.tap(find.byKey(const ValueKey('recurring-register')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('recurring-stale')), findsOneWidget);
    expect(find.byKey(const ValueKey('recurring-name')), findsNothing);
    expect(
      find.byKey(ValueKey('recurring-row-${candidate.candidateKey}')),
      findsOneWidget,
    );
  });

  testWidgets('확인할 후보가 0개면 계획 탭에 줄을 두지 않는다', (tester) async {
    await _pump(
      tester,
      prepare: (session) async {
        var snapshot = session.snapshot;
        while (true) {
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
          if (items.isEmpty) return snapshot;
          final c = items.first;
          final saved = await session.repository.decideRecurring(
            RecurringDecisionInput(
              candidateKey: c.candidateKey,
              sourceVersion: c.sourceVersion,
              evidenceTransactionIds: c.evidenceIds,
              normalizedName: c.initialName,
            ),
            writeOf(snapshot, 'exclude-${c.candidateKey.hashCode}'),
          );
          snapshot = FinancialSnapshot.fromJson(
            (saved as FinancialOk<WriteSuccess>).value.snapshot,
          );
        }
      },
    );
    expect(find.byKey(const ValueKey('plan-tab-scheduled')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-recurring')), findsNothing);
  });

  testWidgets('등록할 수 없는 후보만 남으면 계획 탭은 N개 보기, 목록은 그 밖의 반복 지출을 펼쳐 연다', (
    tester,
  ) async {
    final host = await _pump(tester);
    final all = _items(host.store);
    final blocked = all.where((c) => !c.registrable).toList();
    expect(blocked, isNotEmpty);
    for (final c in all.where((c) => c.registrable)) {
      final current = _items(host.store)
          .firstWhere((i) => i.candidateKey == c.candidateKey);
      await tester.runAsync(() => host.store.exclude(current));
      await tester.pumpAndSettle();
    }
    expect(host.store.openCount, 0);
    expect(find.text('${blocked.length}개 보기'), findsOneWidget);
    expect(find.textContaining('확인 필요'), findsNothing);

    await tester.tap(find.byKey(const ValueKey('plan-recurring')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(ValueKey('recurring-row-${blocked.first.candidateKey}')),
      findsOneWidget,
    );
  });
}

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/analysis/analysis_wait_session.dart';
import 'package:payse/data/analysis/recurring_candidates.dart';
import 'package:payse/features/connection/analysis_wait_screen.dart';
import 'package:payse/features/planning/recurring_candidate_store.dart';
import 'package:payse/shared/design/payse_theme.dart';

import '../../data/connection/plan_write_test_utils.dart';
import 'connection_test_support.dart';

/// 2026-12-15: 끝난 분석 결과(후보 [count]개, [outcome])로 분석 대기 화면을 띄운다. '확인하기'를 누른 횟수는 [reviews]에 남는다.
Future<void> _pump(
  WidgetTester tester, {
  required int count,
  int others = 0,
  RecurringCandidateStore? store,
  List<int>? reviews,
  AnalysisOutcome outcome = AnalysisOutcome.interpreted,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final state = ValueNotifier<AnalysisWaitState>(
    AnalysisFinished(
      transactionCount: 1284,
      candidateCount: count,
      otherCount: others,
      outcome: outcome,
    ),
  );
  addTearDown(state.dispose);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPayseTheme(),
      home: AnalysisWaitScreen(
        state: state,
        onRetry: () {},
        onNext: () {},
        candidates: store,
        onReview: reviews == null ? null : () => reviews.add(1),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 1500));
}

/// 2026-12-15: 가짜 서버에 연결한 후보 상태를 만들고 목록을 다 만들 때까지 기다린다.
Future<RecurringCandidateStore> _store(WidgetTester tester) async {
  final session = (await tester.runAsync(() => connectPlan(planSource())))!;
  final store = RecurringCandidateStore(
    writer: (
      repository: session.repository,
      policy: instantPolicy(),
      onSessionInvalid: () {},
      onSnapshot: (_) {},
    ),
  );
  addTearDown(store.dispose);
  store.update(session.snapshot);
  await tester.runAsync(() async {
    while (store.value == null) {
      await Future<void>.delayed(Duration.zero);
    }
  });
  return store;
}

void main() {
  testWidgets('A-1: 반복 후보 줄 끝의 확인하기를 누르면 목록 열기를 요청한다', (tester) async {
    final reviews = <int>[];
    await _pump(tester, count: 3, reviews: reviews);
    expect(find.text('반복 후보 3개를 찾았어요'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('analysis-review')));
    expect(reviews, [1]);
  });

  testWidgets('A-1: 분석을 마치지 못했으면 확인하기 대신 다시 시도', (tester) async {
    await _pump(tester, count: 3, reviews: [], outcome: AnalysisOutcome.failed);
    expect(find.byKey(const ValueKey('analysis-review')), findsNothing);
    expect(find.byKey(const ValueKey('analysis-retry')), findsOneWidget);
  });

  testWidgets('A-1: 목록을 연 뒤에는 아직 확인하지 않은 후보 수, 등록 불가 후보까지 모두 결정하면 줄을 지운다', (
    tester,
  ) async {
    final store = await _store(tester);
    final open = store.openCount!;
    await _pump(tester, count: open + 1, store: store, reviews: []);
    expect(find.text('반복 후보 $open개를 찾았어요'), findsOneWidget);

    await tester.runAsync(() async {
      while (true) {
        final items = (store.value! as RecurringCandidatesReady).items;
        if (items.isEmpty) break;
        final result = await store.exclude(items.first);
        expect(result, RecurringDecideResult.saved);
        while (store.value is! RecurringCandidatesReady ||
            (store.value! as RecurringCandidatesReady).items.contains(
              items.first,
            )) {
          await Future<void>.delayed(Duration.zero);
        }
      }
    });
    await tester.pump();
    expect(find.byKey(const ValueKey('analysis-row-candidates')), findsNothing);
    expect(find.text('거래 1,284건을 확인했어요'), findsOneWidget);
    expect(find.text('첫 계산이 준비됐어요'), findsOneWidget);
  });

  testWidgets('A-1: 등록할 수 없는 후보만 있으면 매달 반복되는 지출이 있어요 · N개 보기', (tester) async {
    final reviews = <int>[];
    await _pump(tester, count: 0, others: 3, reviews: reviews);
    expect(find.text('매달 반복되는 지출이 있어요'), findsOneWidget);
    expect(find.text('3개 보기'), findsOneWidget);
    expect(find.textContaining('찾지 못했어요'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('analysis-review')));
    expect(reviews, [1]);
  });

  testWidgets('A-1: 등록 기능 공개 전(목록 열기 없음)에는 등록 불가 후보만 있어도 버튼이 없다', (
    tester,
  ) async {
    await _pump(tester, count: 0, others: 3);
    expect(find.text('매달 반복되는 지출이 있어요'), findsOneWidget);
    expect(find.byKey(const ValueKey('analysis-review')), findsNothing);
  });

  testWidgets('A-1: 후보가 하나도 없으면 찾지 못했어요', (tester) async {
    await _pump(tester, count: 0, reviews: []);
    expect(find.textContaining('찾지 못했어요'), findsOneWidget);
    expect(find.byKey(const ValueKey('analysis-review')), findsNothing);
  });

  testWidgets('A-1: 등록할 수 없는 후보만 있다가 모두 제외하면 결과 줄을 숨긴다', (tester) async {
    final store = await _store(tester);
    await tester.runAsync(() async {
      while (true) {
        final items = (store.value! as RecurringCandidatesReady).items;
        if (items.isEmpty) break;
        await store.exclude(items.first);
        while (store.value is! RecurringCandidatesReady ||
            (store.value! as RecurringCandidatesReady).items.contains(
              items.first,
            )) {
          await Future<void>.delayed(Duration.zero);
        }
      }
    });
    await _pump(tester, count: 0, others: 3, store: store, reviews: []);
    expect(find.byKey(const ValueKey('analysis-row-candidates')), findsNothing);
    expect(find.textContaining('찾지 못했어요'), findsNothing);
  });
}

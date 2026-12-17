import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/data/analysis/fake_analysis_api.dart';
import 'package:payse/data/analysis/recurring_candidate_seen_store.dart';
import 'package:payse/data/analysis/recurring_candidates.dart';
import 'package:payse/data/financial_snapshot.dart';
import 'package:payse/features/planning/recurring_candidate_store.dart';
import 'package:payse/features/planning/recurring_candidates_screen.dart';
import 'package:payse/features/planning/recurring_entry_row.dart';
import 'package:payse/shared/design/payse_theme.dart';

import '../../data/connection/plan_write_test_utils.dart';
import '../connection/connection_test_support.dart';

/// 2026-12-15: 저장 실패를 흉내 내는 확인 기록 저장소.
class _FailingSeenStore extends MemoryRecurringSeenStore {
  @override
  Future<bool> save(String userId, Set<String> ids) async => false;
}

/// 2026-12-15: 읽기가 늦는 확인 기록 저장소.
class _SlowSeenStore extends MemoryRecurringSeenStore {
  var _reads = 0;

  @override
  Future<Set<String>> read(String userId) async {
    if (_reads++ > 0) {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    }
    return super.read(userId);
  }
}

Future<(RecurringCandidateStore, FinancialSnapshot)> _store(
  WidgetTester tester,
  RecurringSeenStore seen,
) async {
  final session = (await tester.runAsync(() => connectPlan(planSource())))!;
  final store = RecurringCandidateStore(
    writer: (
      repository: session.repository,
      policy: instantPolicy(),
      onSessionInvalid: () {},
      onSnapshot: (FinancialSnapshot s) {},
    ),
    seen: seen,
  );
  addTearDown(store.dispose);
  store.update(session.snapshot);
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 200)),
  );
  return (store, session.snapshot);
}

void main() {
  testWidgets('목록을 보기 전에는 등록할 수 있는 후보 수만큼 새 후보다', (tester) async {
    final (store, _) = await _store(tester, MemoryRecurringSeenStore());
    final open = store.openCandidates!;
    expect(open, isNotEmpty);
    expect(store.unseenCount, open.map((c) => c.noticeId).toSet().length);
  });

  testWidgets('목록을 확인하면 새 후보가 0이 되고 앱을 다시 켜도(새 store) 유지된다', (tester) async {
    final seen = MemoryRecurringSeenStore();
    final (store, snapshot) = await _store(tester, seen);
    await tester.runAsync(store.markSeen);
    expect(store.unseenCount, 0);
    expect(store.openCount, greaterThan(0));

    final (again, _) = await _store(tester, seen);
    expect(again.unseenCount, 0);
    expect(again.openCount, store.openCount);
    expect(snapshot.userId, isNotEmpty);
  });

  testWidgets('다른 사용자의 확인 기록은 섞이지 않는다', (tester) async {
    final seen = MemoryRecurringSeenStore();
    final (store, _) = await _store(tester, seen);
    await tester.runAsync(store.markSeen);
    final user = store.basis!.userId;
    expect(await tester.runAsync(() => seen.read('other-$user')), isEmpty);
  });

  testWidgets('저장하지 못해도 이번 실행에서는 확인 상태를 유지한다', (tester) async {
    final (store, _) = await _store(tester, _FailingSeenStore());
    await tester.runAsync(store.markSeen);
    expect(store.unseenCount, 0);
  });

  testWidgets('등록할 수 없는 후보는 새 후보 수·확인 기록에 들어가지 않는다', (tester) async {
    final seen = MemoryRecurringSeenStore();
    final (store, _) = await _store(tester, seen);
    final all = (store.value! as RecurringCandidatesReady).items;
    final blocked = all.where((c) => !c.registrable).map((c) => c.noticeId);
    await tester.runAsync(store.markSeen);
    final saved = await tester.runAsync(() => seen.read(store.basis!.userId));
    expect(saved!.intersection(blocked.toSet()), isEmpty);
    expect(store.openCount, all.where((c) => c.registrable).length);
  });

  testWidgets('홈 띠는 새 후보가 있으면 보이고, 목록을 열어 보면 사라진다', (tester) async {
    tester.view.physicalSize = const Size(390, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final (store, _) = await _store(tester, MemoryRecurringSeenStore());
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPayseTheme(),
        home: Scaffold(body: RecurringHomeBand(store: store)),
      ),
    );
    expect(find.byKey(const ValueKey('home-recurring-band')), findsOneWidget);
    expect(find.textContaining('새 반복 지출 후보'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('home-recurring-open')));
    await tester.pumpAndSettle();
    expect(find.byType(RecurringCandidatesScreen), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('recurring-back')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-recurring-band')), findsNothing);
  });

  testWidgets('AI 결과 조회에서 세션이 끝나면 후보를 보이지 않고 공통 세션 만료로 넘긴다', (tester) async {
    final session = (await tester.runAsync(() => connectPlan(planSource())))!;
    final api = FakeAnalysisServer().api('token')..close();
    var ended = 0;
    final store = RecurringCandidateStore(
      writer: (
        repository: session.repository,
        policy: instantPolicy(),
        onSessionInvalid: () => ended++,
        onSnapshot: (FinancialSnapshot s) {},
      ),
      api: api,
    );
    addTearDown(store.dispose);
    await tester.runAsync(() async {
      // v4 더미여야 AI 결과 조회까지 간다(v3 계획 원본은 조회 입력을 만들지 않음).
      store.update(
        FinancialSnapshot.fromJson(
          jsonDecode(
            File('../api/fixtures/generated-v4/snapshots/demo-life.json')
                .readAsStringSync(),
          ) as Map<String, Object?>,
        ),
      );
      for (var i = 0; i < 200 && ended == 0 && store.value == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    expect(store.value, isNull, reason: '${store.value}');
    expect(ended, 1);
    expect(store.value, isNull);
  });

  testWidgets('확인 기록을 읽는 중에 화면이 닫혀도 오류가 나지 않는다', (tester) async {
    final session = (await tester.runAsync(() => connectPlan(planSource())))!;
    final store = RecurringCandidateStore(
      writer: (
        repository: session.repository,
        policy: instantPolicy(),
        onSessionInvalid: () {},
        onSnapshot: (FinancialSnapshot s) {},
      ),
      seen: _SlowSeenStore(),
    );
    await tester.runAsync(() async {
      store.update(session.snapshot);
      while (store.value == null) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      final pending = store.markSeen();
      store.dispose();
      await pending;
    });
  });
}

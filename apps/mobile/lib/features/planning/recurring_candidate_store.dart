import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';

import '../../data/analysis/analysis_api.dart';
import '../../data/analysis/recurring_candidate_seen_store.dart';
import '../../data/analysis/recurring_candidates.dart';
import '../../data/auth/random_id.dart';
import '../../data/connection/financial_api.dart';
import '../../data/connection/transaction_history.dart';
import '../../data/financial_snapshot.dart';
import '../overview/accounts_screen.dart' show AccountsWriter;
import 'obligation_edit_controller.dart' show refreshLatest;

/// 2026-12-15: 반복 후보 등록 기능(분석 완료 '확인하기'·홈 띠·계획 탭 줄)을 사용자에게 보일지. 등록한 계획을 쓸 수 있는 돈에
/// 넣는 계산 반영(ⓒ)이 회차 저장·정산 연결을 기다려 보류 중이라 기본은 꺼짐이다. 개발·시연에서는
/// `--dart-define=PAYSE_RECURRING_REGISTRATION=true`로 켠다.
const bool recurringRegistrationReleased = bool.fromEnvironment(
  'PAYSE_RECURRING_REGISTRATION',
);

/// 2026-12-15: 반복 후보 등록·제외 결과. [saved]만 성공이다.
enum RecurringDecideResult {
  /// 저장했고 최신 Snapshot을 앱에 반영했다.
  saved,

  /// 자료가 바뀌어 저장하지 않았다. 최신 Snapshot으로 후보를 다시 만들었다.
  stale,

  /// 서버가 거절했다(같은 후보를 이미 결정함·계좌 불일치·권한·형식).
  rejected,

  /// 저장됐는지 모른다. 다시 누르면 같은 요청을 보낸다.
  unknown,

  /// 세션이 끝나 신규 로그인으로 넘겼다.
  sessionEnded,
}

/// 2026-12-15: 결과를 모르는 요청. 다시 보낼 때 같은 작업 키를 쓴다.
typedef _Pending = ({RecurringDecisionInput input, WriteContext write});

/// 2026-12-15: 04-1·04-2가 함께 보는 반복 후보 상태. 계획 탭 진입 줄·후보 목록·등록 화면과 처음 연결의 분석 완료 화면이 같은
/// 규칙으로 쓴다. Snapshot이 바뀔 때마다([update]) 거래 전체를 확보해 반복 탐지를 하고, 저장된 AI 의미 결과를 조회(새 분석 접수·
/// 모델 호출 없음)해 후보를 만든다. 금액·날짜는 calc 결과 그대로다. [value]가 null이면 아직 만드는 중이다.
class RecurringCandidateStore extends ChangeNotifier {
  /// 2026-12-15: 저장 연결 [writer]와 AI 결과 조회 [api](없으면 모든 후보를 해석하지 못한 후보로 둔다)로 만든다.
  RecurringCandidateStore({
    required this.writer,
    this.api,
    Random? random,
    RecurringSeenStore? seen,
  }) : _random = random ?? Random.secure(),
       _seen = seen ?? MemoryRecurringSeenStore();

  final AccountsWriter writer;
  final AnalysisApi? api;
  final Random _random;
  final RecurringSeenStore _seen;

  /// 2026-12-15: 사용자가 목록에서 이미 본 후보의 안내용 식별값. 기기 저장소에서 읽기 전에는 [_seenLoaded]가 false다.
  final Set<String> _seenIds = {};
  bool _seenLoaded = false;
  String? _seenUser;

  FinancialSnapshot? _requested;
  FinancialSnapshot? _basis;
  TransactionHistoryReady? _history;
  RecurringCandidates? _value;
  int _run = 0;
  bool _disposed = false;
  final Map<String, _Pending> _pending = {};
  final Set<String> _busy = {};

  /// 2026-12-15: 지금 후보 목록. null이면 만드는 중이다. 만드는 중에도 직전 목록이 있으면 그대로 둔다.
  RecurringCandidates? get value => _value;

  /// 2026-12-15: 지금 목록을 만든 Snapshot. 계좌 이름과 저장 기준에 쓴다. 아직 없으면 null이다.
  FinancialSnapshot? get basis => _basis;

  /// 2026-12-15: 아직 등록·제외하지 않은, 등록할 수 있는 후보. 목록을 만들지 못했거나 만드는 중이면 null이다.
  List<RecurringCandidateView>? get openCandidates => switch (_value) {
    RecurringCandidatesReady(:final items) => [
      for (final item in items)
        if (item.registrable) item,
    ],
    _ => null,
  };

  /// 2026-12-15: 확인 필요 수(등록할 수 있는 미결정 후보). 등록할 수 없는 후보는 세지 않는다. 목록을 만들지 못했거나 만드는
  /// 중이면 null이다(0개로 보이지 않는다).
  int? get openCount => openCandidates?.length;

  /// 2026-12-15: 홈 띠에 알릴 새 후보 수(등록할 수 있고 목록에서 아직 보지 않은 후보). 목록이나 확인 기록을 아직 읽지 못했으면
  /// null이다(0개로 보이지 않는다).
  int? get unseenCount {
    final open = openCandidates;
    if (open == null || !_seenLoaded) return null;
    return {
      for (final item in open)
        if (!_seenIds.contains(item.noticeId)) item.noticeId,
    }.length;
  }

  /// 2026-12-15: 지금 목록의 등록할 수 있는 후보를 모두 확인한 것으로 기록한다. 목록이 정상으로 보일 때만 부른다. 저장하지 못해도
  /// 이번 실행에서는 메모리로 유지한다.
  Future<void> markSeen() async {
    final open = openCandidates;
    final user = _basis?.userId ?? _requested?.userId;
    if (open == null || user == null || _disposed) return;
    await _readSeen(user);
    if (_disposed || _seenUser != user) return;
    final before = _seenIds.length;
    _seenIds.addAll([for (final item in open) item.noticeId]);
    if (_seenIds.length == before) return;
    notifyListeners();
    await _seen.save(user, {..._seenIds});
  }

  /// 2026-12-15: 사용자 [user]의 확인 기록을 읽어 합친다. 다른 사용자로 바뀌면 이전 기록을 버린다.
  Future<void> _readSeen(String user) async {
    if (_seenUser != user) {
      _seenUser = user;
      _seenIds.clear();
      _seenLoaded = false;
    }
    final stored = await _seen.read(user);
    if (_disposed || _seenUser != user) return;
    _seenIds.addAll(stored);
    if (!_seenLoaded) {
      _seenLoaded = true;
      notifyListeners();
    }
  }

  /// 2026-12-15: 후보 [candidateKey]를 저장 중이면 true다.
  bool isBusy(String candidateKey) => _busy.contains(candidateKey);

  /// 2026-12-15: [snapshot](과 같은 Snapshot으로 받은 거래 전체 [history])으로 후보를 다시 만든다. 같은 Snapshot이면 아무것도 하지
  /// 않는다. 홈은 기다리지 않는다.
  void update(FinancialSnapshot snapshot, {TransactionHistoryReady? history}) {
    if (history != null && identical(history.snapshot, snapshot)) {
      _history = history;
    }
    unawaited(_readSeen(snapshot.userId));
    if (identical(snapshot, _requested)) return;
    _requested = snapshot;
    final run = ++_run;
    unawaited(_load(snapshot, run));
  }

  /// 2026-12-15: 거래 전체를 확보하고 탐지·의미 조회·결합을 한다. 늦게 끝난 이전 실행은 버린다.
  Future<void> _load(FinancialSnapshot snapshot, int run) async {
    final history = await _complete(snapshot);
    if (_disposed || run != _run) return;
    if (history == null) {
      _set(const RecurringCandidatesUnavailable());
      return;
    }
    final basis = history.snapshot;
    final detection = detectOpenRecurring(
      snapshot: basis,
      transactions: history.transactions,
      coverage: history.coverage,
    );
    final query = api;
    final meanings =
        query == null || detection == null || detection.candidates.isEmpty
        ? const <String, AnalysisMeaningItem>{}
        : await queryRecurringMeanings(
            api: query,
            snapshot: basis,
            detection: detection,
            transactions: history.transactions,
          );
    if (_disposed || run != _run) return;
    if (meanings == null) {
      writer.onSessionInvalid();
      return;
    }
    _basis = basis;
    _set(
      buildRecurringCandidates(
        detection: detection,
        meanings: meanings,
        complete: true,
      ),
    );
  }

  /// 2026-12-15: [snapshot]의 거래 전체. 같은 Snapshot·같은 원천 버전으로 받은 내역이 있으면 다시 받지 않는다. 받지 못하면 null이다.
  Future<TransactionHistoryReady?> _complete(FinancialSnapshot snapshot) async {
    final known = _history;
    if (known != null &&
        (identical(known.snapshot, snapshot) ||
            (known.snapshot.userId == snapshot.userId &&
                known.snapshot.sourceVersion == snapshot.sourceVersion))) {
      return identical(known.snapshot, snapshot)
          ? known
          : TransactionHistoryReady(
              snapshot: snapshot,
              transactions: known.transactions,
              coverage: snapshot.coverage,
            );
    }
    if (snapshot.nextTransactionCursor == null) {
      return TransactionHistoryReady(
        snapshot: snapshot,
        transactions: snapshot.transactions ?? const [],
        coverage: snapshot.coverage,
      );
    }
    final collected = await TransactionHistoryCollector(writer.repository)
        .collect(snapshot);
    switch (collected) {
      case TransactionHistoryReady():
        _history = collected;
        return collected;
      case TransactionHistorySessionInvalid():
        writer.onSessionInvalid();
        return null;
      case TransactionHistoryFailed():
        return null;
    }
  }

  /// 2026-12-15: 후보 [candidate]를 이름 [label]로 예정 지출에 등록한다. 등록할 수 없는 후보면 [RecurringDecideResult.rejected]다.
  Future<RecurringDecideResult> register(
    RecurringCandidateView candidate,
    String label,
  ) {
    final day = candidate.monthlyDay;
    final month = candidate.firstMonth;
    final account = candidate.withdrawalAccountId;
    if (!candidate.registrable ||
        day == null ||
        month == null ||
        account == null) {
      return Future.value(RecurringDecideResult.rejected);
    }
    return _decide(
      candidate,
      label.trim(),
      RecurringPlanInput(
        firstOccurrenceMonth: month,
        label: label.trim(),
        amountKrw: candidate.amountKrw,
        monthlyDay: day,
        withdrawalAccountId: account,
      ),
    );
  }

  /// 2026-12-15: 후보 [candidate]를 반복 지출이 아니라고 제외한다. 다시 제안하지 않는다.
  Future<RecurringDecideResult> exclude(RecurringCandidateView candidate) =>
      _decide(candidate, candidate.initialName, null);

  /// 2026-12-15: 확인한 이름 [name](등록은 사용자가 고친 이름, 제외는 화면에 보인 이름)으로 결정을 보내고 결과에 맞게 후보를
  /// 다시 만든다. 결과를 모르면 요청을 남겨 다음에 같은 작업 키로 보낸다.
  Future<RecurringDecideResult> _decide(
    RecurringCandidateView candidate,
    String name,
    RecurringPlanInput? plan,
  ) async {
    final key = candidate.candidateKey;
    final basis = _basis;
    if (basis == null || _busy.contains(key)) {
      return RecurringDecideResult.rejected;
    }
    final input = RecurringDecisionInput(
      candidateKey: key,
      sourceVersion: candidate.sourceVersion,
      evidenceTransactionIds: candidate.evidenceIds,
      normalizedName: name,
      plan: plan,
    );
    final kept = _pending[key];
    final request = kept != null && _same(kept.input, input)
        ? kept
        : (
            input: input,
            write: WriteContext(
              expectedDataVersion: basis.dataVersion,
              ruleVersion: basis.ruleVersion,
              idempotencyKey: randomUuidV4(_random),
            ),
          );
    _busy.add(key);
    _changed();
    final outcome = await writer.repository.decideRecurring(
      request.input,
      request.write,
    );
    _busy.remove(key);
    if (_disposed) return RecurringDecideResult.unknown;
    final RecurringDecideResult result;
    switch (outcome) {
      case FinancialOk(:final value):
        final next = _parse(value.snapshot);
        if (next == null) {
          _pending[key] = request;
          result = RecurringDecideResult.unknown;
        } else {
          _pending.remove(key);
          writer.onSnapshot(next);
          update(next);
          result = RecurringDecideResult.saved;
        }
      case FinancialNetworkFailure() || FinancialUnavailable():
        _pending[key] = request;
        result = RecurringDecideResult.unknown;
      case FinancialStaleData() || FinancialRuleVersionMismatch():
        _pending.remove(key);
        final next = await refreshLatest(writer);
        if (!_disposed && next != null) update(next);
        result = RecurringDecideResult.stale;
      case FinancialInvalid() ||
          FinancialForbidden() ||
          FinancialIdempotencyConflict():
        _pending.remove(key);
        result = RecurringDecideResult.rejected;
      case FinancialSessionInvalid():
        _pending.remove(key);
        writer.onSessionInvalid();
        result = RecurringDecideResult.sessionEnded;
    }
    _changed();
    return result;
  }

  /// 2026-12-15: 두 요청 본문이 같으면 true다.
  static bool _same(RecurringDecisionInput a, RecurringDecisionInput b) =>
      jsonEncode(a.toJson()) == jsonEncode(b.toJson());

  /// 2026-12-15: 응답 JSON [json]을 Snapshot으로 읽는다. 형식이 맞지 않으면 null이다.
  static FinancialSnapshot? _parse(Map<String, Object?> json) {
    try {
      return FinancialSnapshot.fromJson(json);
    } on SnapshotFormatException {
      return null;
    }
  }

  /// 2026-12-15: 목록을 [next]로 바꾸고 알린다.
  void _set(RecurringCandidates next) {
    _value = next;
    _changed();
  }

  /// 2026-12-15: 상태 변화를 알린다.
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// 2026-12-15: 늦게 끝난 조회·저장이 상태를 바꾸지 않게 표시한다.
  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

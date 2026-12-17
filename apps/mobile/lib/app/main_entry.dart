import 'package:flutter/material.dart';

import '../data/analysis/analysis_wait_session.dart';
import '../data/coachmark_record_store.dart';
import '../data/connection/financial_api.dart';
import '../data/connection/transaction_history.dart';
import '../data/connection/user_snapshot_repository.dart';
import '../data/financial_snapshot.dart';
import '../data/financial_snapshot_repository.dart';
import '../data/first_calc_record_store.dart';
import '../data/http/api_transport.dart';
import '../data/salary_notice_api.dart';
import '../features/connection/analysis_wait_screen.dart';
import '../features/connection/connection_flow.dart';
import '../features/connection/connection_illustration.dart';
import '../features/connection/connection_page.dart';
import '../features/connection/connection_presentation_policy.dart';
import '../features/my_info/my_info_screen.dart' show AppVersionReader;
import '../features/overview/home_screen.dart' show HomeRefresh;
import '../features/overview/pull_refresh.dart';
import '../features/overview/slide_switch.dart';
import '../data/analysis/recurring_candidate_seen_store.dart';
import '../features/planning/recurring_candidate_store.dart';
import '../shared/design/ko_text.dart';
import '../shared/design/payse_tokens.dart';
import '../shared/design/primary_button.dart';
import 'app_shell.dart';

/// 진입 조회 중 로딩 원 아래 문구. 홈 새로고침 로딩과 같은 말이다(Q-31).
///
/// @created 2026-12-02
/// @usedBy _MainEntryState._loaded
const String entryLoadingMessage = '금융 정보를 불러오고 있어요';

/// 2026-10-21: PIN 확인 뒤 들어오는 첫 화면. 스냅샷을 다시 조회해 금융사 미연결이면 연결 자리(#26),
/// 연결됨이면 하단 탭 홈을 보인다.
/// 2026-10-22: 스냅샷은 로그인한 사용자의 저장 상태를 따른다(첫 가입 여부로 고정하지 않음).
/// 2026-10-23: 연결 자리 대신 금융사 연결 흐름(12-1~01-2)을 띄운다. 진입 판단·흐름 저장·완료 후 재조회는
/// 모두 같은 세션 저장소를 쓴다.
class MainEntry extends StatefulWidget {
  /// 2026-10-21: 개발 진입 위젯 생성 [devEntryBuilder](릴리스에서는 null 반환)로 만든다.
  /// 2026-10-22: 바뀌면 다시 조회할 [reloadKey], 세션 무효 콜백 [onSessionInvalid]를 받는다.
  /// 2026-10-23: 세션 금융 저장소 [financial]과 연결 표시 정책 [policy], 진입 로딩 제목의 사용자 이름 [userName]을 받는다.
  /// 2026-10-27: [firstCalcRecords]는 01-3 첫 계산 기록 저장소다. 앱이 넘기며, 없으면 이 화면 동안만 쓰는 메모리 저장소다.
  /// 2026-10-28: [coachmarkRecords]는 02-1a 코치마크 기록 저장소다. 없으면 코치마크를 띄우지 않는다.
  /// 2026-11-02: [onLogout]은 내 정보 탭의 로그아웃이다(성공이면 null, 실패면 안내 문구). 없으면 버튼을 두지 않는다.
  /// 2026-11-01: [salaryNoticeApi]는 이 세션의 급여 안내 API다. 없으면 회차를 아는 안내도 조회·저장하지 않는다(실패로 처리).
  /// 2026-11-04: [startAnalysis]는 01-2 뒤 첫 분석 추적 시작이다. 없으면 분석 대기 화면 없이 01-3으로 간다.
  /// 2026-11-05: [analysis]로 바꿨다. 앱을 다시 켰을 때 '다음'을 누르지 않은 첫 분석 기록이 있으면 홈 대신 분석 대기
  /// 화면부터 이어 보인다.
  const MainEntry({
    super.key,
    required this.financial,
    required this.policy,
    required this.reloadKey,
    required this.devEntryBuilder,
    required this.onSessionInvalid,
    this.userName,
    this.firstCalcRecords,
    this.coachmarkRecords,
    this.salaryNoticeApi,
    this.onLogout,
    this.appVersion,
    this.onChangePin,
    this.analysis,
  });

  final UserFinancialRepository financial;
  final ConnectionPresentationPolicy policy;
  final Object reloadKey;
  final Widget? Function(BuildContext) devEntryBuilder;
  final VoidCallback onSessionInvalid;
  final String? userName;
  final FirstCalcRecordStore? firstCalcRecords;
  final CoachmarkRecordStore? coachmarkRecords;
  final SalaryNoticeApi? salaryNoticeApi;
  final Future<String?> Function()? onLogout;

  /// 2026-11-03: 내 정보 탭의 설치된 앱 버전 읽기. 없으면 버전 줄을 두지 않는다.
  final AppVersionReader? appVersion;

  /// 2026-11-04: 내 정보의 앱 비밀번호 바꾸기 열기(#213). 없으면 줄을 두지 않는다.
  final Future<bool> Function(BuildContext context)? onChangePin;

  final AnalysisLauncher? analysis;

  /// 2026-10-21: 조회 상태 객체를 반환한다.
  @override
  State<MainEntry> createState() => _MainEntryState();
}

/// 2026-10-23: 조회에 성공한 Snapshot으로 정한 첫 화면. [unreadable]은 연결됐는데 계좌 묶음이 없는 응답이다.
enum EntryDestination { connect, chooseAccounts, home, unreadable }

/// 2026-10-23: [snapshot]의 첫 화면을 반환한다. 연결 기관 0곳 → 12-1, 연결 기관이 있고 포함 계좌 0개 → 01-1,
/// 포함 계좌가 있으면 홈이다. 계좌 묶음 누락은 0개로 보지 않고 [EntryDestination.unreadable]로 돌려준다.
EntryDestination entryDestination(FinancialSnapshot snapshot) {
  if (snapshot.institutionLinkCount == 0) return EntryDestination.connect;
  final accounts = snapshot.accounts;
  if (accounts == null) return EntryDestination.unreadable;
  return accounts.any((a) => a.included)
      ? EntryDestination.home
      : EntryDestination.chooseAccounts;
}

/// 2026-10-21: 스냅샷 조회 결과를 보관한다.
/// 2026-10-23: 조회할 때마다 연결 흐름을 새로 만들어 이전 흐름의 상태·늦은 응답을 버린다.
/// 2026-10-26: 홈 새로고침은 진입 조회와 따로 관리한다. 새로고침 중에도 홈(탭)을 유지하고, 성공하면 새 스냅샷,
/// 실패하면 이전 스냅샷을 그대로 둔다. 세션 무효·다른 진입 화면이면 그 결과를 따른다.
/// 2026-10-27: 조회한 사용자의 01-3 기록을 함께 읽어 홈 셸에 넘긴다.
/// 2026-10-28: 02-1a 코치마크 기록도 같은 때 읽는다.
class _MainEntryState extends State<MainEntry> {
  late final FirstCalcRecordStore _records =
      widget.firstCalcRecords ?? MemoryFirstCalcRecordStore();
  FirstCalcRecord? _record;
  late final CoachmarkRecordStore? _coachmarks = widget.coachmarkRecords;
  CoachmarkRecord? _coachmark;
  SalaryNoticeController? _salaryNotices;
  late Future<SnapshotLoadResult> _result = _load();
  int _loads = 0;
  FinancialSnapshot? _refreshed;
  HomeRefresh _refresh = HomeRefresh.idle;
  SnapshotLoadResult? _override;
  int _refreshes = 0;
  TransactionHistoryReady? _history;
  Future<PullRefreshResult>? _pulling;
  bool _analysisPending = false;

  /// 2026-10-21: 현재 스냅샷을 조회한다.
  /// 2026-10-22: 예상하지 못한 예외는 Flutter 오류로 보고한 뒤 다시 던져 다시 시도 화면을 보인다.
  /// 2026-10-23: 세션 저장소에서 읽는다. 개발용 미리보기 스냅샷은 쓰지 않는다.
  /// 2026-10-27: 성공하면 그 사용자의 01-3 기록도 읽는다.
  Future<SnapshotLoadResult> _load() async {
    _loads++;
    try {
      final result = await UserSnapshotRepository(widget.financial)
          .loadSnapshot();
      if (result is SnapshotLoaded) {
        _record = await _records.read(result.snapshot.userId);
        _coachmark = await _coachmarks?.read(result.snapshot.userId);
        _analysisPending =
            await widget.analysis?.pending(result.snapshot.userId) ?? false;
        _salaryNoticesFor(result.snapshot.userId);
      }
      return result;
    } catch (error, stack) {
      FlutterError.reportError(
        FlutterErrorDetails(exception: error, stack: stack, library: 'payse'),
      );
      rethrow;
    }
  }

  /// 2026-10-21: 스냅샷 출처가 바뀌면 다시 조회한다.
  @override
  void didUpdateWidget(covariant MainEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.reloadKey != widget.reloadKey) {
      _salaryNotices?.dispose();
      _salaryNotices = null;
      _resetRefresh();
      _result = _load();
    }
  }

  /// 2026-10-23: 다시 조회한다. 다시 시도와 01-2 확인 뒤 재조회에 쓴다.
  void _reload() {
    setState(() {
      _resetRefresh();
      _result = _load();
    });
  }

  /// 2026-10-27: 01-2가 끝났다. 01-2가 보여 준 스냅샷 [snapshot]을 다시 조회하지 않고 그대로 써서 01-2 → 01-3 → 홈이
  /// 같은 스냅샷 계산을 쓰게 한다. '나중에 확인하고 홈으로'([deferred])면 보완 미룸을 기록한다.
  Future<void> _finishReview(
    FinancialSnapshot snapshot, {
    required bool deferred,
  }) async {
    if (deferred) {
      await _records.save(snapshot.userId, FirstCalcRecord.deferred);
    }
    final record = await _records.read(snapshot.userId);
    final coachmark = await _coachmarks?.read(snapshot.userId);
    if (!mounted) return;
    _salaryNoticesFor(snapshot.userId);
    setState(() {
      _resetRefresh();
      _record = record;
      _coachmark = coachmark;
      _override = SnapshotLoaded(snapshot);
    });
  }

  /// 2026-10-27: 01-3 기록 [record]를 사용자 [userId]로 남긴다.
  Future<void> _saveRecord(String userId, FirstCalcRecord record) async {
    await _records.save(userId, record);
    if (mounted) setState(() => _record = record);
  }

  /// 2026-10-29: 계좌 탭에서 저장에 성공해 받은 [snapshot]을 홈 셸의 스냅샷으로 삼는다. 진행 중 새로고침 응답은 버린다.
  /// 2026-10-30: 당겨서 새로고침 응답도 버린다. 거래 내역은 새 자료 버전으로 화면이 다시 받는다.
  void _applySaved(FinancialSnapshot snapshot) {
    if (!mounted) return;
    setState(() {
      _refreshes++;
      _refresh = HomeRefresh.idle;
      _refreshed = snapshot;
    });
  }

  /// 2026-10-30: 아래로 당겨 새로고침(29-2 명세 '새로고침 반영 기준'). 진행 중이면 같은 요청을 기다린다.
  Future<PullRefreshResult> _pullRefresh() =>
      _pulling ??= _pull().whenComplete(() => _pulling = null);

  /// 2026-10-30: Snapshot과 그 자료 버전의 거래 페이지를 끝까지 받은 뒤에만 홈·계좌 관리·거래 내역에 한 번에 반영한다.
  /// 하나라도 실패하면 아무것도 바꾸지 않는다. 인위적인 대기는 두지 않는다. 진행 중 홈 새로고침 응답은 버리고, 반영 전에
  /// 저장 결과가 먼저 오면 이 응답을 버린다. 세션 무효·연결 상태 변경은 진입 처리([_applyRefresh])를 따른다.
  Future<PullRefreshResult> _pull() async {
    final id = ++_refreshes;
    if (_refresh == HomeRefresh.loading) {
      setState(() => _refresh = HomeRefresh.idle);
    }
    final SnapshotLoadResult loaded;
    try {
      loaded = await _load();
    } catch (_) {
      return const PullRefreshFailed();
    }
    if (!mounted || id != _refreshes) return const PullRefreshSkipped();
    final FinancialSnapshot snapshot;
    switch (loaded) {
      case SnapshotLoaded(snapshot: final s)
          when entryDestination(s) == EntryDestination.home:
        snapshot = s;
      case SnapshotLoaded(snapshot: final s)
          when entryDestination(s) == EntryDestination.unreadable:
        return const PullRefreshFailed();
      case SnapshotLoaded():
      case SnapshotLoadFailed(:final error)
          when error is FinancialLoadError && error.sessionInvalid:
        setState(() => _applyRefresh(loaded));
        return const PullRefreshSkipped();
      case SnapshotLoadFailed() || SnapshotFormatInvalid():
        return const PullRefreshFailed();
    }
    final collected = snapshot.nextTransactionCursor == null
        ? TransactionHistoryReady(
            snapshot: snapshot,
            transactions: snapshot.transactions ?? const [],
            coverage: snapshot.coverage,
          )
        : await TransactionHistoryCollector(widget.financial).collect(snapshot);
    if (!mounted || id != _refreshes) return const PullRefreshSkipped();
    switch (collected) {
      case TransactionHistoryReady():
        setState(() {
          _refreshed = collected.snapshot;
          _history = collected;
          _refresh = HomeRefresh.idle;
        });
        return PullRefreshDone(collected);
      case TransactionHistorySessionInvalid():
        widget.onSessionInvalid();
        return const PullRefreshSkipped();
      case TransactionHistoryFailed():
        return const PullRefreshFailed();
    }
  }

  /// 2026-11-01: 사용자 [userId]의 이 세션 급여 안내 상태를 준비한다. 같은 세션이면 기존 상태를 두고 새 Snapshot을 알리며,
  /// 다른 사용자면 이전 상태를 버린다.
  void _salaryNoticesFor(String userId) {
    final current = _salaryNotices;
    if (current != null && current.userId == userId) {
      current.refresh();
      return;
    }
    current?.dispose();
    _salaryNotices = SalaryNoticeController(
      api: widget.salaryNoticeApi ?? const UnavailableSalaryNoticeApi(),
      userId: userId,
      onSessionInvalid: widget.onSessionInvalid,
    );
  }

  /// 2026-11-01: 급여 안내 상태를 폐기해 늦은 응답을 버린다.
  @override
  void dispose() {
    _salaryNotices?.dispose();
    super.dispose();
  }

  /// 2026-10-28: 코치마크 기록 [record]를 사용자 [userId]로 남긴다.
  Future<void> _saveCoachmark(String userId, CoachmarkRecord record) async {
    await _coachmarks?.save(userId, record);
    if (mounted) setState(() => _coachmark = record);
  }

  /// 2026-10-26: 홈 새로고침 상태를 비우고 진행 중인 새로고침 응답을 버린다.
  void _resetRefresh() {
    _refreshes++;
    _refreshed = null;
    _history = null;
    _override = null;
    _refresh = HomeRefresh.idle;
  }

  /// 2026-10-26: 홈 새로고침. 진행 중이면 중복 요청하지 않는다. 늦게 온 이전 응답은 버린다.
  /// 2026-10-28: 응답이 빨라도 로딩을 최소 3초 보인 뒤 결과(성공·실패)를 반영한다.
  void _refreshHome() {
    if (_refresh == HomeRefresh.loading) return;
    final id = ++_refreshes;
    setState(() => _refresh = HomeRefresh.loading);
    (_load(), widget.policy.refreshMinimum()).wait.then(
      (done) {
        final (result, _) = done;
        if (!mounted || id != _refreshes) return;
        setState(() => _applyRefresh(result));
      },
      onError: (Object _) {
        if (!mounted || id != _refreshes) return;
        setState(() => _refresh = HomeRefresh.failed);
      },
    );
  }

  /// 2026-10-26: 새로고침 결과 [result]를 반영한다. 홈 스냅샷이면 바꾸고, 조회 실패·형식 오류·계좌 묶음 누락이면
  /// 이전 스냅샷을 유지한 채 실패로 표시한다. 세션 무효나 홈이 아닌 진입 화면이면 그 결과로 화면을 바꾼다.
  void _applyRefresh(SnapshotLoadResult result) {
    switch (result) {
      case SnapshotLoaded(:final snapshot):
        switch (entryDestination(snapshot)) {
          case EntryDestination.home:
            _refreshed = snapshot;
            _refresh = HomeRefresh.idle;
          case EntryDestination.unreadable:
            _refresh = HomeRefresh.failed;
          case EntryDestination.connect || EntryDestination.chooseAccounts:
            _override = result;
            _refresh = HomeRefresh.idle;
        }
      case SnapshotLoadFailed(:final error)
          when error is FinancialLoadError && error.sessionInvalid:
        _override = result;
        _refresh = HomeRefresh.idle;
      case SnapshotLoadFailed() || SnapshotFormatInvalid():
        _refresh = HomeRefresh.failed;
    }
  }

  /// 2026-10-21: 조회 중·실패·미연결·연결됨에 맞는 화면을 반환한다. 실패를 빈 자료로 바꾸지 않는다.
  /// 2026-10-22: 조회가 예외로 끝나도 계속 로딩하지 않고 다시 시도 화면을 보인다.
  /// 2026-10-23: 성공한 Snapshot만 [entryDestination]으로 나눈다. 01-2 확인 뒤에는 응답 Snapshot을 쓰지 않고
  /// 다시 조회해 판단하며, 재조회가 실패하면 홈 대신 다시 시도 화면을 보인다. 다시 조회하는 동안에는 이전 결과
  /// (이전 세션 Snapshot 포함)로 화면을 만들지 않고 로딩을 보인다.
  /// 2026-10-26: 홈에 들어온 뒤의 새로고침 결과([_override])가 있으면 그것을 먼저 보인다.
  /// 2026-10-27: 01-2 확인 뒤에는 다시 조회하지 않고 01-2가 보여 준 스냅샷으로 홈 셸을 만든다(01-2에서 이미 다시
  /// 불러오기를 제공한다).
  /// 2026-10-28: 01-2가 끝나면 그 스냅샷 결과를 바로 쓰고(로딩 화면 없이), 연결 흐름에서 01-3·홈으로 바뀔 때
  /// 새 화면이 오른쪽에서 들어온다([slideSwitch]).
  @override
  Widget build(BuildContext context) {
    final override = _override;
    return slideSwitch(
      context,
      override != null
          ? KeyedSubtree(
              key: const ValueKey('entry-override'),
              child: _fromResult(context, override),
            )
          : _loaded(context),
    );
  }

  /// 진입 조회 결과 화면. 조회 중이면 로딩 원과 기다리는 내용, 실패하면 다시 시도다.
  ///
  /// @created 2026-10-28
  /// @usedBy _MainEntryState.build
  /// @modified 2026-12-02 - 로딩 원 아래에 '금융 정보를 불러오고 있어요'를 보임(Q-31)
  Widget _loaded(BuildContext context) {
    return FutureBuilder<SnapshotLoadResult>(
      key: const ValueKey('entry-load'),
      future: _result,
      builder: (context, snapshot) {
        if (snapshot.connectionState != ConnectionState.done) {
          return const Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(),
                  SizedBox(height: PayseSpace.x4),
                  KoText(
                    entryLoadingMessage,
                    key: ValueKey('entry-loading-message'),
                    style: PayseTypography.caption,
                    textAlign: TextAlign.center,
                  ),
                ],
              ),
            ),
          );
        }
        if (snapshot.hasError) return _LoadError(onRetry: _reload);
        return _fromResult(context, snapshot.requireData);
      },
    );
  }

  /// 2026-10-26: 조회 결과 [result]에 맞는 화면을 반환한다. 홈은 새로고침으로 받은 스냅샷이 있으면 그것을 쓴다.
  Widget _fromResult(BuildContext context, SnapshotLoadResult result) {
    return switch (result) {
      SnapshotLoaded(:final snapshot) => switch (entryDestination(snapshot)) {
        EntryDestination.home
            when _analysisPending && widget.analysis != null =>
          AnalysisWaitHost(
            key: ValueKey(('analysis-resume', snapshot.userId)),
            session: () => widget.analysis!.start(snapshot),
            userName: widget.userName,
            candidates: !recurringRegistrationReleased
                ? null
                : () => RecurringCandidateStore(
                    writer: (
                      repository: widget.financial,
                      policy: widget.policy,
                      onSessionInvalid: widget.onSessionInvalid,
                      onSnapshot: _applySaved,
                    ),
                    api: widget.analysis!.api,
                    seen: DeviceRecurringSeenStore(),
                  )..update(snapshot),
            onNext: () => setState(() => _analysisPending = false),
          ),
        EntryDestination.home => Builder(
          builder: (context) => AppShell(
            key: ValueKey(('app-shell', snapshot.userId)),
            snapshot: _refreshed ?? snapshot,
            onReload: _refreshHome,
            refresh: _refresh,
            onPullRefresh: _pullRefresh,
            history: _history,
            devEntry: widget.devEntryBuilder(context),
            firstCalcRecord: _record,
            onFirstCalcRecord: (record) => _saveRecord(snapshot.userId, record),
            coachmarkRecord: _coachmark,
            onCoachmarkRecord: _coachmarks == null
                ? null
                : (record) => _saveCoachmark(snapshot.userId, record),
            accountsWriter: (
              repository: widget.financial,
              policy: widget.policy,
              onSessionInvalid: widget.onSessionInvalid,
              onSnapshot: _applySaved,
            ),
            salaryNotices: _salaryNotices,
            onLogout: widget.onLogout,
            userName: widget.userName,
            appVersion: widget.appVersion,
            onChangePin: widget.onChangePin,
            analysisApi: widget.analysis?.api,
          ),
        ),
        EntryDestination.connect || EntryDestination.chooseAccounts => Builder(
          builder: (context) => ConnectionFlow(
            key: ValueKey(('connection-flow', _loads)),
            repository: widget.financial,
            snapshot: snapshot,
            policy: widget.policy,
            onFinished: _finishReview,
            onSessionInvalid: widget.onSessionInvalid,
            devEntry: widget.devEntryBuilder(context),
            userName: widget.userName,
            startAnalysis: widget.analysis?.start,
            analysisApi: widget.analysis?.api,
          ),
        ),
        EntryDestination.unreadable => _LoadError(onRetry: _reload),
      },
      SnapshotLoadFailed(:final error)
          when error is FinancialLoadError && error.sessionInvalid =>
        _SessionEnded(onContinue: widget.onSessionInvalid),
      SnapshotLoadFailed(:final error) => _LoadError(
        onRetry: _reload,
        offline:
            error is FinancialLoadError &&
            error.outcome is FinancialNetworkFailure,
        secureConnection:
            error is FinancialLoadError &&
            switch (error.outcome) {
              FinancialNetworkFailure(error: final cause) =>
                connectionProblemOf(cause) ==
                    ConnectionProblem.secureConnection,
              _ => false,
            },
      ),
      SnapshotFormatInvalid() => _LoadError(onRetry: _reload),
    };
  }
}

/// 2026-10-22: 금융 조회에서 세션 무효(401)를 받았다. 로컬 PIN으로 우회하지 않고 신규 로그인으로 보낸다.
class _SessionEnded extends StatefulWidget {
  /// 2026-10-22: 신규 로그인으로 넘기는 [onContinue]로 만든다.
  const _SessionEnded({required this.onContinue});

  final VoidCallback onContinue;

  /// 2026-10-22: 화면이 그려진 뒤 한 번만 넘기는 상태 객체를 반환한다.
  @override
  State<_SessionEnded> createState() => _SessionEndedState();
}

/// 2026-10-22: 첫 프레임 뒤 [_SessionEnded.onContinue]를 한 번 부른다.
class _SessionEndedState extends State<_SessionEnded> {
  /// 2026-10-22: 빌드 중 상위 상태를 바꾸지 않도록 다음 프레임에 넘긴다.
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onContinue();
    });
  }

  /// 2026-10-22: 넘어가기 전 빈 화면을 반환한다.
  @override
  Widget build(BuildContext context) => const Scaffold();
}

/// 2026-10-21: 금융 원본 조회 실패(09-3). 0원·빈 목록으로 대체하지 않고 다시 시도를 준다.
/// 2026-10-23: 시안 C·D. 인터넷 연결 실패([offline])와 그 밖의 실패·형식 오류를 나눠 할 수 있는 일을 안내하고,
/// 고른 금융사나 저장된 정보가 바뀌지 않았음을 알린다.
class _LoadError extends StatelessWidget {
  /// 2026-10-21: 다시 시도 [onRetry]로 만든다.
  /// 2026-10-23: 인터넷 연결 실패면 [offline]이 true다.
  /// 2026-11-02: 그중 보안 연결(서버 인증서·기기 인증서 등록) 실패면 [secureConnection]도 true이며 인터넷 확인 대신 인증서 확인을 안내한다.
  const _LoadError({
    required this.onRetry,
    this.offline = false,
    this.secureConnection = false,
  });

  final VoidCallback onRetry;
  final bool offline;
  final bool secureConnection;

  /// 실패 안내와 다시 시도 버튼을 반환한다.
  ///
  /// @created 2026-10-21
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  /// @modified 2026-12-01 - 문구를 UX 라이팅 기준(docs/ux-writing.md)에 맞춤
  @override
  Widget build(BuildContext context) {
    if (secureConnection) {
      return ConnectionPage(
        key: const ValueKey('load-error-secure-connection'),
        body: const ConnectionHeading(
          '보안 연결을\n확인하지 못했어요',
          subtitle: '서버 인증서 또는 이 기기의 인증서 등록 상태를 확인해 주세요.',
        ),
        bottom: PrimaryButton(label: '다시 시도', onPressed: onRetry),
      );
    }
    return ConnectionPage(
      key: ValueKey(offline ? 'load-error-offline' : 'load-error-unavailable'),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ConnectionHeading(
            offline ? '금융 정보를\n불러오지 못했어요' : '지금은 금융 정보를\n받을 수 없어요',
            subtitle: offline
                ? '인터넷 연결을 확인한 뒤 다시 시도해 주세요.'
                : '잠시 후 다시 시도해 주세요.',
          ),
          Expanded(
            child: Center(
              child: ConnectionIllustration(
                state: offline
                    ? ConnectionIllustrationState.offline
                    : ConnectionIllustrationState.unavailable,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              PayseSpace.screenHorizontal,
              0,
              PayseSpace.screenHorizontal,
              PayseSpace.x6,
            ),
            child: KoText(
              offline ? '' : '계속 안 되면 앱을 닫았다가 다시 열어 주세요.',
              style: const TextStyle(
                fontSize: 13,
                height: 19 / 13,
                color: PayseColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
      bottom: PrimaryButton(label: '다시 시도', onPressed: onRetry),
    );
  }
}

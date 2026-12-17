import 'package:flutter/material.dart';
import 'package:payse_calculation/payse_calculation.dart' as calc;

import '../../shared/design/ko_text.dart';
import '../../data/calculation_input_adapter.dart';
import '../../data/financial_snapshot.dart';
import '../../data/statement_relations.dart';
import '../../shared/design/amount_format.dart';
import '../../shared/design/payse_tokens.dart';
import '../connection/connection_review.dart' show accountById;
import '../overview/accounts_cards_screen.dart' show InnerTab;
import '../overview/calculation_detail_screen.dart'
    show SnapshotNames, StatusLabel, md, mdText;
import '../overview/home_calculation.dart';
import '../overview/home_screen.dart' show asOfLabel;
import '../overview/overview_links.dart';
import '../overview/pull_refresh.dart';
import '../overview/transaction_sheets.dart' show showPayseSheet;
import 'card_bill_screen.dart';
import 'obligation_edit.dart' show obligationFacts;
import 'obligation_edit_screen.dart';
import 'plan_period_sheet.dart';
import 'plan_periods.dart';
import 'recurring_entry_row.dart';
import 'reserve_edit_screen.dart';

/// 2026-11-02: 하단 '계획' 탭(29-3, 읽기 전용). 안쪽 탭 '예정 지출 / 남겨둘 돈'. 예정 지출은 위에서 기간(월급 기간 또는 달력 월)을
/// 고르고 그 기간에 예정일이 든 '앞으로 나갈 돈 → 이미 나간 돈(접힘) → 계산에서 뺀 계좌(접힘)'를 보인다. 남겨둘 돈은 현재
/// 설정이다. 금액·기간·위치는 홈 계산 결과를 그대로 쓰고 화면에서 새로 계산하지 않는다. 다른 하단 탭에 다녀와도 안쪽 탭·
/// 기간·펼침·스크롤을 유지한다.
/// 2026-11-03: 저장 연결이 있으면 기간 아래 '예정 지출 추가'와, 직접 만든 예정 지출·저장된 반복 회차 행의 수정 진입을 둔다(29-5a).
/// 카드 청구 행은 지금처럼 카드 결제 상세로 간다.
/// 2026-12-15: 기간 아래에 확인할 반복 지출 후보가 있으면 '반복 지출 후보' 줄을 둔다(04-1, 후보가 없거나 못 만들면 줄 없음).
class PlanScreen extends StatefulWidget {
  /// 2026-11-02: 화면 사이 연결 [links](현재 계산·받은 거래·새로고침)로 만든다.
  /// 2026-11-03: [focus]가 알리면 그 안쪽 탭을 지금 월급 기간·맨 위로 연다(홈 행·계산 내역에서 들어올 때만).
  const PlanScreen({required this.links, this.focus, super.key});

  final OverviewLinks links;
  final PlanFocus? focus;

  /// 2026-11-02: 상태 객체를 반환한다.
  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

/// 2026-11-02: 고른 안쪽 탭·기간·펼친 구역을 가진다.
class _PlanScreenState extends State<PlanScreen> {
  PlanTab _tab = PlanTab.scheduled;
  PlanPeriod? _period;
  bool _doneOpen = false;
  bool _excludedOpen = false;

  /// 2026-11-03: 남겨둘 돈의 '계산에서 뺀 계좌' 펼침. null이면 기본값(계산에 포함한 남겨둘 돈이 없을 때만 펼침)이다.
  bool? _excludedReservesOpen;

  /// 2026-11-03: 방금 저장한 예정일. 다음 그리기에서 그 날짜가 든 기간으로 옮긴 뒤 지운다.
  String? _moveTo;

  final ScrollController _scheduledScroll = ScrollController();
  final ScrollController _reserveScroll = ScrollController();

  /// 2026-11-03: 계획 탭 열기 요청을 듣는다.
  @override
  void initState() {
    super.initState();
    widget.focus?.addListener(_onFocus);
  }

  /// 2026-11-03: 요청 객체가 바뀌면 다시 듣는다.
  @override
  void didUpdateWidget(PlanScreen old) {
    super.didUpdateWidget(old);
    if (old.focus != widget.focus) {
      old.focus?.removeListener(_onFocus);
      widget.focus?.addListener(_onFocus);
    }
  }

  /// 2026-11-03: 듣기를 멈추고 스크롤을 폐기한다.
  @override
  void dispose() {
    widget.focus?.removeListener(_onFocus);
    _scheduledScroll.dispose();
    _reserveScroll.dispose();
    super.dispose();
  }

  /// 2026-11-03: 요청한 안쪽 탭으로 바꾸고 기간을 지금 월급 기간(없으면 이번 달)으로 되돌린 뒤 맨 위로 올린다. 펼침은 그대로 둔다.
  void _onFocus() {
    final focus = widget.focus;
    if (focus == null || !mounted) return;
    setState(() {
      _tab = focus.tab;
      _period = null;
      _moveTo = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final c in [_scheduledScroll, _reserveScroll]) {
        if (c.hasClients) c.jumpTo(0);
      }
    });
  }

  /// 예정 지출 편집을 열고, 저장·취소에 성공하면 알림을 보인다. 추가·수정한 날짜가 보고 있던 기간 밖이면 그 기간으로
  /// 옮긴다.
  ///
  /// @created 2026-11-03
  /// @usedBy _PlanScreenState._scheduled
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  Future<void> _edit(
    FinancialSnapshot snapshot,
    PlanPeriod viewing, {
    String? obligationId,
  }) async {
    final writer = widget.links.writer;
    if (writer == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await openObligationEditor(
      context,
      snapshot: snapshot,
      writer: writer,
      obligationId: obligationId,
      viewing: viewing,
    );
    if (result == null || !mounted) return;
    final due = result.dueDate;
    final moved =
        due != null &&
        !viewing.contains(calc.BusinessDate.parse(due, 'dueDate'));
    if (moved) setState(() => _moveTo = due);
    final done = result.cancelled
        ? '예정 지출을 취소했어요.'
        : obligationId == null
        ? '예정 지출을 저장했어요.'
        : '예정 지출을 수정했어요.';
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const ValueKey('plan-edit-saved'),
          content: KoText(
            moved ? '$done ${mdText(due)}이 있는 기간으로 이동했어요.' : done,
          ),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(
            PayseSpace.x4,
            0,
            PayseSpace.x4,
            PayseSpace.x3,
          ),
        ),
      );
  }

  /// 남겨둘 돈 편집을 열고, 저장·취소에 성공하면 알림을 보인다(29-5b).
  ///
  /// @created 2026-11-03
  /// @usedBy _PlanScreenState._reserves
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  Future<void> _editReserve(
    FinancialSnapshot snapshot, {
    String? reserveId,
  }) async {
    final writer = widget.links.writer;
    if (writer == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    final result = await openReserveEditor(
      context,
      snapshot: snapshot,
      writer: writer,
      reserveId: reserveId,
    );
    if (result == null || !mounted) return;
    final done = result.cancelled
        ? '남겨둘 돈을 취소했어요.'
        : reserveId == null
        ? '남겨둘 돈을 저장했어요.'
        : '남겨둘 돈을 수정했어요.';
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const ValueKey('plan-reserve-saved'),
          content: KoText(done),
          behavior: SnackBarBehavior.floating,
          margin: const EdgeInsets.fromLTRB(
            PayseSpace.x4,
            0,
            PayseSpace.x4,
            PayseSpace.x3,
          ),
        ),
      );
  }

  /// 제목·안쪽 탭·화면을 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return SafeArea(
      bottom: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(
              PayseSpace.screenHorizontal,
              PayseSpace.x6,
              PayseSpace.screenHorizontal,
              0,
            ),
            child: KoText(
              '계획',
              style: TextStyle(
                fontSize: 24,
                height: 1.42,
                fontWeight: FontWeight.w700,
                color: PayseColors.textPrimary,
              ),
            ),
          ),
          const SizedBox(height: PayseSpace.x3),
          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: PayseSpace.screenHorizontal,
            ),
            decoration: const BoxDecoration(
              border: Border(bottom: BorderSide(color: PayseColors.border)),
            ),
            child: Row(
              children: [
                for (final (i, (t, label)) in const [
                  (PlanTab.scheduled, '예정 지출'),
                  (PlanTab.reserves, '남겨둘 돈'),
                ].indexed) ...[
                  if (i > 0) const SizedBox(width: PayseSpace.x6),
                  InnerTab(
                    key: ValueKey('plan-tab-${t.name}'),
                    label: label,
                    selected: _tab == t,
                    onTap: () => setState(() => _tab = t),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: ValueListenableBuilder<OverviewState>(
              valueListenable: widget.links.state,
              builder: (context, state, _) => IndexedStack(
                index: _tab.index,
                children: [_scheduled(state), _reserves(state)],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 예정 지출 탭. 계산 결과가 없으면 안내만 보인다.
  ///
  /// @created 2026-11-02
  /// @usedBy _PlanScreenState.build
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  /// @modified 2026-12-01 - 문구를 UX 라이팅 기준(docs/ux-writing.md)에 맞춤
  Widget _scheduled(OverviewState state) {
    final calculation = state.calculation;
    final lines = calculation is HomeCalculationReady
        ? calculation.result.obligationLines
        : null;
    if (calculation is! HomeCalculationReady || lines == null) {
      return _Message(
        key: const ValueKey('plan-unavailable'),
        text: calculation is HomeCalculationReady
            ? '예정 지출 정보를 받지 못했어요.'
            : '계획을 불러오지 못했어요.',
      );
    }
    final snapshot = calculation.snapshot;
    final result = calculation.result;
    final today = result.context.businessDate;
    final inputs = _inputs(snapshot);
    final salaryList = salaryPeriods(
      cycle: result.salaryCycle,
      salary: inputs?.salary,
      frames: projectionFrames(
        today: today,
        ledger: inputs?.ledger,
        salary: inputs?.salary,
      ),
    );
    final months = calendarMonths(today, [
      for (final l in lines)
        if (planGroup(l) != null) l.dueDate,
    ]);
    final period = _resolve(salaryList, months, today);
    final list = period.kind == PlanPeriodKind.salary
        ? salaryList!.periods
        : months;
    final index = list.indexOf(period);
    final current =
        period.role == SalaryRole.current ||
        (period.kind == PlanPeriodKind.month && period == monthOf(today));
    final groups = linesIn(period, lines);
    final carry = current
        ? carriedOver(period, lines)
        : const <calc.ObligationLine>[];
    final end = labelEnd(salaryList);
    final history = state.history;
    final view = _LineView(
      snapshot: snapshot,
      relations: StatementRelations(
        snapshot,
        transactions: history != null && identical(history.snapshot, snapshot)
            ? history.transactions
            : const [],
      ),
      today: today,
      labelEnd: end,
      onOpenBill: (id) => openCardBill(
        context,
        snapshot: snapshot,
        statementId: id,
        transactions: history != null && identical(history.snapshot, snapshot)
            ? history.transactions
            : const [],
      ),
      onEdit: widget.links.writer == null
          ? null
          : (id) => _edit(snapshot, period, obligationId: id),
    );
    final upcoming = groups[PlanGroup.upcoming]!;
    final done = groups[PlanGroup.done]!;
    final excluded = groups[PlanGroup.excluded]!;
    final slot = [...upcoming, ...done, ...excluded].any(view.linked);
    final awaiting = current
        ? upcoming
              .where(
                (l) => l.placement == calc.ObligationPlacement.awaitingSalary,
              )
              .length
        : 0;
    return PullRefreshScrollView(
      scrollKey: const ValueKey('plan-list'),
      controller: _scheduledScroll,
      onRefresh: widget.links.onRefresh,
      slivers: [
        if (awaiting > 0)
          SliverToBoxAdapter(
            child: PlanInfoBand(
              key: const ValueKey('plan-awaiting'),
              title: '월급 입금 확인 전이에요',
              body:
                  '아래 $awaiting건은 입금이 확인되면 쓸 수 있는 돈에서 빼요. '
                  '지금 홈 계산에는 넣지 않았어요.',
            ),
          ),
        SliverToBoxAdapter(
          child: _PeriodHeader(
            period: period,
            asOf: asOfLabel(snapshot.asOf),
            onPrevious: index > 0
                ? () => setState(() => _period = list[index - 1])
                : null,
            onNext: index < list.length - 1
                ? () => setState(() => _period = list[index + 1])
                : null,
            onPick: () async {
              final picked = await showPayseSheet<PlanPeriod>(
                context,
                PlanPeriodSheet(
                  salary: salaryList?.periods,
                  months: months,
                  current: period,
                  today: today,
                ),
              );
              if (picked != null && mounted) {
                setState(() => _period = picked);
              }
            },
          ),
        ),
        if (widget.links.recurring case final store?)
          SliverToBoxAdapter(child: RecurringEntryRow(store: store)),
        if (widget.links.writer != null)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                PayseSpace.screenHorizontal,
                PayseSpace.x4,
                PayseSpace.screenHorizontal,
                0,
              ),
              child: SizedBox(
                height: PayseSize.touchMin,
                child: OutlinedButton.icon(
                  key: const ValueKey('plan-add'),
                  onPressed: () => _edit(snapshot, period),
                  icon: const Icon(Icons.add, size: 18),
                  label: const KoText('예정 지출 추가'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: PayseColors.textPrimary,
                    side: const BorderSide(color: PayseColors.borderStrong),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(PayseRadius.sm),
                    ),
                    textStyle: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
        if (salaryList == null)
          SliverToBoxAdapter(
            child: _InfoBand(
              key: const ValueKey('plan-no-salary'),
              text: inputs?.salary == null
                  ? '월급 정보를 설정하면 월급 기간별로 볼 수 있어요.'
                  : '월급 입금을 확인하지 못해 이번 달 기준으로 보여 드려요.',
            ),
          ),
        if (snapshot.obligationsRestricted)
          const SliverToBoxAdapter(
            child: _InfoBand(
              key: ValueKey('plan-obligations-restricted'),
              text: '연결하지 않은 계좌의 예정 지출은 보이지 않아요.',
            ),
          ),
        if (carry.isNotEmpty)
          SliverToBoxAdapter(
            child: _CarryBand(
              count: carry.length,
              totalKrw: carry.fold<int>(0, (s, l) => s + l.remainingKrw),
              note: carryNote(carry),
              onTap: () => showPayseSheet<void>(
                context,
                _CarrySheet(view: view, lines: carry),
              ),
            ),
          ),
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            PayseSpace.screenHorizontal,
            0,
            PayseSpace.screenHorizontal,
            PayseSpace.x8,
          ),
          sliver: SliverList.list(
            children: [
              if (upcoming.isEmpty && done.isEmpty && excluded.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 72),
                  child: KoText(
                    snapshot.obligationsRestricted
                        ? '이 기간에 보여 드릴 수 있는 예정 지출이 없어요.'
                        : '이 기간에 예정된 지출이 없어요.',
                    key: const ValueKey('plan-empty'),
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 15,
                      color: PayseColors.textSecondary,
                    ),
                  ),
                )
              else ...[
                _SectionTitle(
                  title: '앞으로 나갈 돈',
                  count: upcoming.length,
                  total: snapshot.obligationsRestricted
                      ? null
                      : formatKrw(
                          upcoming.fold<int>(0, (s, l) => s + l.remainingKrw),
                        ),
                ),
                if (upcoming.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: PayseSpace.x4),
                    child: KoText(
                      '이 기간에 남은 예정 지출이 없어요.',
                      style: PayseTypography.caption,
                    ),
                  ),
                for (final l in upcoming)
                  view.row(l, PlanGroup.upcoming, slot: slot),
                if (done.isNotEmpty) ...[
                  _Fold(
                    key: const ValueKey('plan-fold-done'),
                    title: '이미 나간 돈',
                    count: done.length,
                    open: _doneOpen,
                    onTap: () => setState(() => _doneOpen = !_doneOpen),
                  ),
                  if (_doneOpen)
                    for (final l in done)
                      view.row(l, PlanGroup.done, slot: slot),
                ],
                if (excluded.isNotEmpty) ...[
                  _Fold(
                    key: const ValueKey('plan-fold-excluded'),
                    title: '계산에서 뺀 계좌',
                    count: excluded.length,
                    open: _excludedOpen,
                    onTap: () => setState(() => _excludedOpen = !_excludedOpen),
                  ),
                  if (_excludedOpen)
                    for (final l in excluded)
                      view.row(l, PlanGroup.excluded, slot: slot),
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }

  /// 2026-11-02: 고른 기간이 지금 목록에 있으면 그 기간, 없으면(처음·새로고침 뒤 사라짐) 기본 기간이다. 기본은 현재 월급 기간,
  /// 월급 기간을 정할 수 없으면 이번 달이다.
  PlanPeriod _resolve(
    SalaryPeriods? salary,
    List<PlanPeriod> months,
    calc.BusinessDate today,
  ) {
    final target = _moveTo;
    if (target != null) {
      _moveTo = null;
      final due = calc.BusinessDate.parse(target, 'dueDate');
      final fit = [...?salary?.periods]
          .where((p) => p.contains(due))
          .firstOrNull;
      _period = fit ?? monthOf(due);
    }
    final picked = _period;
    if (picked != null) {
      final list = picked.kind == PlanPeriodKind.salary
          ? salary?.periods ?? const <PlanPeriod>[]
          : months;
      for (final p in list) {
        if (p == picked) return p;
      }
    }
    if (salary != null) return salary.periods[salary.currentIndex];
    return monthOf(today);
  }

  /// 2026-11-02: 홈 계산과 같은 계산 입력(장부·월급). 만들 수 없으면 null이다.
  static CalculationInputs? _inputs(FinancialSnapshot snapshot) {
    try {
      return calculationInputsFromSnapshot(snapshot);
    } on Exception {
      return null;
    }
  }

  /// 남겨둘 돈 탭(현재 설정, 기간 선택 없음).
  ///
  /// @created 2026-11-02
  /// @usedBy _PlanScreenState.build
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  /// @modified 2026-12-01 - 문구를 UX 라이팅 기준(docs/ux-writing.md)에 맞춤
  Widget _reserves(OverviewState state) {
    final snapshot = state.calculation.snapshot;
    final reserves = [
      for (final r in snapshot.reserves ?? const <Reserve>[])
        if (r.cancelledAt == null) r,
    ];
    final names = SnapshotNames(snapshot);
    final allocations = snapshot.allocations;
    final calculation = state.calculation;
    final result = calculation is HomeCalculationReady
        ? calculation.result
        : null;
    final lines = result?.reserveLines;
    final rEff = result?.rEff;
    final allocationsRestricted = snapshot.isRestricted(
      'response',
      null,
      'allocations',
    );
    // 계산은 계산에 포함한 계좌의 남겨둘 돈만 R에 넣는다(제외 계좌 잔액은 B에서 이미 빠짐).
    bool counted(Reserve r) =>
        accountById(snapshot, r.accountId)?.included ?? true;
    final included = [
      for (final r in reserves)
        if (counted(r)) r,
    ];
    final excluded = [
      for (final r in reserves)
        if (!counted(r)) r,
    ];
    final excludedOpen = _excludedReservesOpen ?? included.isEmpty;
    List<Allocation>? linksOf(Reserve r) => allocations == null
        ? null
        : [
            for (final a in allocations)
              if (a.reserveId == r.reserveId && unreleasedKrw(a) > 0) a,
          ];
    _ReserveBlock block(Reserve r, {required bool excluded}) => _ReserveBlock(
      key: ValueKey('plan-reserve-${r.reserveId}'),
      reserve: r,
      names: names,
      allocations: linksOf(r),
      line: lines?.where((l) => l.reserveId == r.reserveId).firstOrNull,
      restricted: allocationsRestricted,
      excluded: excluded,
      onTap: widget.links.writer == null
          ? null
          : () => _editReserve(snapshot, reserveId: r.reserveId),
      noSalary:
          result?.insufficient.any(
            (r) =>
                r == calc.InsufficientReason.salarySettingsMissing ||
                r == calc.InsufficientReason.salaryDayMissing,
          ) ??
          false,
    );
    return PullRefreshScrollView(
      scrollKey: const ValueKey('plan-reserve-list'),
      controller: _reserveScroll,
      onRefresh: widget.links.onRefresh,
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(
            PayseSpace.screenHorizontal,
            PayseSpace.x3,
            PayseSpace.screenHorizontal,
            PayseSpace.x8,
          ),
          sliver: SliverList.list(
            children: [
              KoText(asOfLabel(snapshot.asOf), style: PayseTypography.caption),
              if (widget.links.writer != null && snapshot.reserves != null)
                Padding(
                  padding: const EdgeInsets.only(top: PayseSpace.x4),
                  child: SizedBox(
                    height: PayseSize.touchMin,
                    child: OutlinedButton.icon(
                      key: const ValueKey('plan-reserve-add'),
                      onPressed: () => _editReserve(snapshot),
                      icon: const Icon(Icons.add, size: 18),
                      label: const KoText('남겨둘 돈 추가'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: PayseColors.textPrimary,
                        side: const BorderSide(color: PayseColors.borderStrong),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(PayseRadius.sm),
                        ),
                        textStyle: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
              if (snapshot.reserves == null)
                const _Message(text: '남겨둘 돈 정보를 받지 못했어요.')
              else ...[
                _SectionTitle(
                  title: '남겨둘 돈',
                  count: included.length,
                  total: snapshot.reservesRestricted
                      ? null
                      : rEff == null
                      ? '계산 불가'
                      : formatKrw(rEff),
                ),
                if (snapshot.reservesRestricted)
                  const Padding(
                    padding: EdgeInsets.only(top: PayseSpace.x3),
                    child: KoText(
                      '연결하지 않은 계좌의 남겨둘 돈은 보이지 않아요.',
                      key: ValueKey('plan-reserve-restricted'),
                      style: PayseTypography.caption,
                    ),
                  ),
                if (reserves.isNotEmpty && included.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: PayseSpace.x6),
                    child: KoText(
                      '계산에 포함한 남겨둘 돈이 없어요.',
                      key: ValueKey('plan-reserve-none-counted'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 14,
                        color: PayseColors.textSecondary,
                      ),
                    ),
                  ),
                if (reserves.isEmpty && !snapshot.reservesRestricted)
                  const Padding(
                    padding: EdgeInsets.only(top: 72),
                    child: KoText(
                      '남겨둘 돈이 없어요.',
                      key: ValueKey('plan-reserve-empty'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        color: PayseColors.textSecondary,
                      ),
                    ),
                  ),
                if (allocationsRestricted)
                  const Padding(
                    padding: EdgeInsets.only(top: PayseSpace.x3),
                    child: KoText(
                      '연결하지 않은 계좌의 예정 지출과의 연결은 보이지 않을 수 있어요.',
                      key: ValueKey('plan-allocations-restricted'),
                      style: PayseTypography.caption,
                    ),
                  ),
                for (final r in included) block(r, excluded: false),
                if (excluded.isNotEmpty) ...[
                  _Fold(
                    key: const ValueKey('plan-fold-reserve-excluded'),
                    title: '계산에서 뺀 계좌',
                    count: excluded.length,
                    open: excludedOpen,
                    onTap: () =>
                        setState(() => _excludedReservesOpen = !excludedOpen),
                  ),
                  if (excludedOpen) ...[
                    const Padding(
                      padding: EdgeInsets.only(top: PayseSpace.x2),
                      child: KoText(
                        '계산에서 뺀 계좌에 있어 홈 계산과 위 합계에 넣지 않아요.',
                        style: PayseTypography.caption,
                      ),
                    ),
                    for (final r in excluded) block(r, excluded: true),
                  ],
                ],
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// 2026-11-02: 예정 지출 한 줄을 그리는 데 필요한 공통 값과 줄 생성.
class _LineView {
  /// 2026-11-02: [snapshot], 관계 조회 [relations], 기준일 [today], 날짜 라벨 범위 끝 [labelEnd], 청구 상세 열기 [onOpenBill]로
  /// 만든다.
  _LineView({
    required this.snapshot,
    required this.relations,
    required this.today,
    required this.labelEnd,
    required this.onOpenBill,
    this.onEdit,
  }) : names = SnapshotNames(snapshot),
       _obligations = {
         for (final o in snapshot.obligations ?? const <Obligation>[])
           o.obligationId: o,
       };

  final FinancialSnapshot snapshot;
  final StatementRelations relations;
  final calc.BusinessDate today;
  final calc.BusinessDate? labelEnd;
  final ValueChanged<String> onOpenBill;

  /// 2026-11-03: 예정 지출 수정 열기. 없으면(저장 연결 없음) 수정 진입을 두지 않는다.
  final ValueChanged<String>? onEdit;
  final SnapshotNames names;
  final Map<String, Obligation> _obligations;

  /// 2026-11-02: [line]이 공개된 청구를 대표하면 그 청구 ID, 아니면 null이다.
  String? statementOf(calc.ObligationLine line) {
    final o = _obligations[line.obligationId];
    if (o == null) return null;
    final s = relations.statementOf(o);
    return s is LinkedStatement ? s.statement.statementId : null;
  }

  /// 2026-11-02: [line]을 누르면 청구 상세로 가면 true다.
  /// 2026-11-03: 수정 화면으로 가도 true다(화살표를 둔다).
  bool linked(calc.ObligationLine line) =>
      statementOf(line) != null || _editable(line);

  /// 2026-11-03: [line]을 고칠 수 있으면 true다(활성·카드 청구 아님, 저장 연결 있음).
  bool _editable(calc.ObligationLine line) =>
      onEdit != null && obligationFacts(snapshot, line.obligationId) != null;

  /// 2026-11-02: [group] 구역의 줄. [slot]이면 화살표가 없어도 금액 오른쪽에 화살표 자리를 둔다.
  Widget row(calc.ObligationLine line, PlanGroup group, {required bool slot}) {
    final o = _obligations[line.obligationId];
    final due = md(line.dueDate);
    final account = o == null ? '' : names.accountShort(o.withdrawalAccountId);
    final partial = line.settledKrw > 0 && line.remainingKrw > 0;
    final withdrawals = [
      for (final x in relations.validSettlements(line.obligationId))
        relations.transaction(x.transactionId)?.withdrawalDate,
    ];
    final statement = statementOf(line);
    final (amount, caption, sub, detail) = switch (group) {
      PlanGroup.done => (
        line.settledKrw,
        null,
        ['$due 예정', ?names.settlementCaption(line.obligationId)].join(' · '),
        null,
      ),
      _ when partial => (
        line.remainingKrw,
        '남은 금액',
        '$due 예정 · $account',
        withdrawalNote(withdrawals, line.settledKrw, line.amountKrw),
      ),
      _ => (line.remainingKrw, null, '$due 예정 · $account', null),
    };
    return _PlanRow(
      key: ValueKey('plan-row-${line.obligationId}'),
      name: o?.label ?? '예정 지출',
      label: group != PlanGroup.upcoming
          ? null
          : line.placement == calc.ObligationPlacement.awaitingSalary
          ? '입금 확인 후 반영'
          : planDueLabel(line, today, labelEnd),
      sub: sub,
      detail: detail,
      amount: formatKrw(amount),
      amountCaption: caption,
      onTap: statement != null
          ? () => onOpenBill(statement)
          : _editable(line)
          ? () => onEdit!(line.obligationId)
          : null,
      slot: slot,
    );
  }
}

/// 2026-11-02: 배정에서 아직 해제되지 않은 금액(배정 총액 − 해제 누계, 계약상 해제 누계는 배정 총액 이하).
int unreleasedKrw(Allocation a) => a.amountKrw - a.releasedKrw;

/// 2026-11-02: 예정 지출 한 줄. 첫 줄 이름(말줄임)+회색 날짜 라벨, 둘째 줄 예정일·계좌, 필요하면 셋째 줄(예정·출금), 오른쪽 금액과
/// 보조 문구(2026-11-03부터 금액 위 '남은 금액'), 청구 상세로 가면 화살표. 같은 목록에 화살표가 하나라도 있으면([slot]) 화살표 자리를 둬 금액 끝선을 맞춘다.
class _PlanRow extends StatelessWidget {
  /// 2026-11-02: 이름 [name], 날짜 라벨 [label], 둘째 줄 [sub], 셋째 줄 [detail], 금액 [amount], 금액 아래 [amountCaption],
  /// 누르기 [onTap](없으면 누를 수 없음), 화살표 자리 [slot]으로 만든다.
  const _PlanRow({
    required this.name,
    required this.label,
    required this.sub,
    required this.detail,
    required this.amount,
    required this.amountCaption,
    required this.onTap,
    required this.slot,
    super.key,
  });

  final String name;
  final String? label;
  final String sub;
  final String? detail;
  final String amount;
  final String? amountCaption;
  final VoidCallback? onTap;
  final bool slot;

  /// 줄을 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final content = Container(
      constraints: const BoxConstraints(minHeight: 76),
      padding: const EdgeInsets.symmetric(vertical: PayseSpace.x4),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: PayseColors.dividerRow)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    KoText(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 22 / 15,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                    if (label case final label?) StatusLabel(text: label),
                  ],
                ),
                const SizedBox(height: 2),
                KoText(sub, style: PayseTypography.caption),
                if (detail case final detail?)
                  KoText(
                    detail,
                    style: PayseTypography.caption.copyWith(
                      color: PayseColors.textPrimary,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: PayseSpace.x3),
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (amountCaption case final caption?)
                KoText(caption, style: PayseTypography.caption),
              KoText(
                amount,
                style: PayseTypography.ledgerAmount.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          if (onTap != null)
            const Padding(
              padding: EdgeInsets.only(left: 4),
              child: Icon(
                Icons.chevron_right,
                size: 16,
                color: PayseColors.textSecondary,
              ),
            )
          else if (slot)
            const SizedBox(width: 20),
        ],
      ),
    );
    return onTap == null
        ? content
        : Semantics(
            button: true,
            child: InkWell(onTap: onTap, child: content),
          );
  }
}

/// 2026-11-02: 기간 머리('‹ 제목 ▾ ›'와 범위·기준 시각). 끝에서는 화살표가 꺼진다.
class _PeriodHeader extends StatelessWidget {
  /// 2026-11-02: 기간 [period], 기준 시각 문구 [asOf], 앞뒤 이동 [onPrevious]·[onNext](null이면 비활성), 시트 열기 [onPick]으로
  /// 만든다.
  const _PeriodHeader({
    required this.period,
    required this.asOf,
    required this.onPrevious,
    required this.onNext,
    required this.onPick,
  });

  final PlanPeriod period;
  final String asOf;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onPick;

  /// 머리를 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final month = period.kind == PlanPeriodKind.month;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PayseSpace.screenHorizontal,
        PayseSpace.x3,
        PayseSpace.screenHorizontal,
        0,
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconButton(
                key: const ValueKey('plan-prev'),
                tooltip: month ? '이전 달 보기' : '이전 기간 보기',
                color: PayseColors.textPrimary,
                onPressed: onPrevious,
                icon: const Icon(Icons.chevron_left),
              ),
              Flexible(
                child: TextButton(
                  key: const ValueKey('plan-period'),
                  onPressed: onPick,
                  style: TextButton.styleFrom(
                    foregroundColor: PayseColors.textPrimary,
                    minimumSize: const Size(48, PayseSize.touchMin),
                    textStyle: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(child: KoText(period.title)),
                      const Icon(Icons.expand_more, size: 18),
                    ],
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('plan-next'),
                tooltip: month ? '다음 달 보기' : '다음 기간 보기',
                color: PayseColors.textPrimary,
                onPressed: onNext,
                icon: const Icon(Icons.chevron_right),
              ),
            ],
          ),
          KoText(
            '${period.caption} · $asOf',
            key: const ValueKey('plan-range'),
            textAlign: TextAlign.center,
            style: PayseTypography.caption,
          ),
        ],
      ),
    );
  }
}

/// 2026-11-02: 구역 제목과 건수.
class _SectionTitle extends StatelessWidget {
  /// 2026-11-02: 제목 [title]과 건수 [count]로 만든다.
  /// 2026-11-03: 합계 [total]('n원' 또는 '계산 불가')이 있으면 건수 뒤에 강조해 붙인다(홈 금액과 같은 기준, 일부만 보이면 null).
  const _SectionTitle({required this.title, required this.count, this.total});

  final String title;
  final int count;
  final String? total;

  /// 제목 줄을 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: PayseSpace.section),
      padding: const EdgeInsets.only(bottom: PayseSpace.x2),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: PayseColors.dividerSection)),
      ),
      child: Row(
        children: [
          Expanded(
            child: KoText(
              title,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: PayseColors.textPrimary,
              ),
            ),
          ),
          Text.rich(
            TextSpan(
              children: [
                TextSpan(text: '$count건'),
                if (total case final total?) ...[
                  const TextSpan(text: ' · '),
                  TextSpan(
                    text: total,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      color: PayseColors.textPrimary,
                    ),
                  ),
                ],
              ],
            ),
            key: ValueKey('plan-section-$title'),
            style: PayseTypography.caption.copyWith(
              fontFeatures: PayseTypography.tabular,
            ),
          ),
        ],
      ),
    );
  }
}

/// 2026-11-02: 접고 펴는 구역 머리(이미 나간 돈·계산에서 뺀 계좌).
class _Fold extends StatelessWidget {
  /// 2026-11-02: 제목 [title], 건수 [count], 펼침 [open], 누르기 [onTap]으로 만든다.
  const _Fold({
    required this.title,
    required this.count,
    required this.open,
    required this.onTap,
    super.key,
  });

  final String title;
  final int count;
  final bool open;
  final VoidCallback onTap;

  /// 머리를 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      expanded: open,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 56),
          margin: const EdgeInsets.only(top: PayseSpace.x5),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: PayseColors.dividerSection),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: KoText(
                  title,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: PayseColors.textPrimary,
                  ),
                ),
              ),
              KoText('$count건', style: PayseTypography.caption),
              Icon(
                open ? Icons.expand_less : Icons.expand_more,
                size: 18,
                color: PayseColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 2026-11-02: 아이콘과 한 줄 문구만 있는 회색 안내 띠(월급 정보 없음).
class _InfoBand extends StatelessWidget {
  /// 2026-11-02: 문구 [text]로 만든다.
  const _InfoBand({required this.text, super.key});

  final String text;

  /// 띠를 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(top: PayseSpace.x4),
      padding: const EdgeInsets.symmetric(
        horizontal: PayseSpace.screenHorizontal,
        vertical: PayseSpace.x4,
      ),
      color: PayseColors.insufficientNoticeSurface,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.info_outline,
            size: 18,
            color: PayseColors.textSecondary,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: KoText(
              text,
              style: const TextStyle(
                fontSize: 13,
                height: 19 / 13,
                color: PayseColors.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 2026-11-02: '이전 기간에서 남은 지출 n건' 안내. 누르면 해당 항목 전체 시트를 연다. 실제 출금 여부를 단정하지 않는다.
class _CarryBand extends StatelessWidget {
  /// 2026-11-02: 건수 [count]와 누르기 [onTap]으로 만든다.
  /// 2026-11-03: 남은 금액 합 [totalKrw]와 실제 계산 상태에 맞는 설명 [note]를 더했다(홈 예정 지출과의 차이 설명).
  const _CarryBand({
    required this.count,
    required this.totalKrw,
    required this.note,
    required this.onTap,
  });

  final int count;
  final int totalKrw;
  final String note;
  final VoidCallback onTap;

  /// 안내를 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        key: const ValueKey('plan-carry'),
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.only(top: PayseSpace.x4),
          padding: const EdgeInsets.symmetric(
            horizontal: PayseSpace.screenHorizontal,
            vertical: PayseSpace.x4,
          ),
          color: PayseColors.insufficientNoticeSurface,
          child: Row(
            children: [
              const Icon(
                Icons.error_outline,
                size: 18,
                color: PayseColors.textSecondary,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KoText(
                      '이전 기간에서 남은 지출 $count건 · ${formatKrw(totalKrw)}',
                      style: const TextStyle(
                        fontSize: 14,
                        height: 20 / 14,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    KoText(
                      note,
                      style: const TextStyle(
                        fontSize: 13,
                        height: 19 / 13,
                        color: PayseColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.chevron_right,
                size: 16,
                color: PayseColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 2026-11-02: 이전 기간에서 남은 지출 전체(예정일순) 시트.
class _CarrySheet extends StatelessWidget {
  /// 2026-11-02: 줄 생성 [view]와 항목 [lines]로 만든다.
  const _CarrySheet({required this.view, required this.lines});

  final _LineView view;
  final List<calc.ObligationLine> lines;

  /// 시트를 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final slot = lines.any(view.linked);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: PayseSpace.x2),
        Center(
          child: Container(
            width: 36,
            height: 4,
            decoration: BoxDecoration(
              color: PayseColors.dividerSection,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(
            PayseSpace.screenHorizontal,
            PayseSpace.x2,
            PayseSpace.x2,
            0,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(top: PayseSpace.x2),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      KoText(
                        '이전 기간에서 남은 지출 ${lines.length}건',
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: PayseColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 4),
                      const KoText(
                        '받은 정보 기준으로 남은 금액이 있는 예정 지출이에요.',
                        style: PayseTypography.caption,
                      ),
                    ],
                  ),
                ),
              ),
              IconButton(
                tooltip: '닫기',
                onPressed: () => Navigator.of(context).pop(),
                icon: const Icon(Icons.close, size: 22),
              ),
            ],
          ),
        ),
        Flexible(
          child: ListView(
            key: const ValueKey('plan-carry-list'),
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(
              PayseSpace.screenHorizontal,
              PayseSpace.x4,
              PayseSpace.screenHorizontal,
              34,
            ),
            children: [
              const Divider(height: 1, color: PayseColors.dividerSection),
              for (final l in lines)
                view.row(l, PlanGroup.upcoming, slot: slot),
            ],
          ),
        ),
      ],
    );
  }
}

/// 2026-11-02: 남겨둘 돈 한 묶음(이름·보호 계좌·설정액). 실제 적립액을 만들지 않는다.
/// 2026-11-03: 홈→계획 직접 이동(v96 확정). 이번 계산에서 예정 지출과 겹친 금액([line]의 overlaps)을 하위 행 '└ 예정 지출 이름
/// −금액'으로 보이고 구분선 아래 '남겨둘 금액'(effectiveKrw)을 둔다. 겹친 연결이 없으면 설정액만이다. 겹친 금액을 모르면 미해제
/// 연결 [allocations]을 부호 없이 보이고 남겨둘 금액은 '계산 불가'다. 금액은 계산 결과 그대로이며 화면에서 다시 셈하지 않는다.
class _ReserveBlock extends StatelessWidget {
  /// 2026-11-02: 남겨둘 돈 [reserve], 이름 조회 [names], 미해제 배정 [allocations]로 만든다.
  /// 2026-11-03: [allocations]가 null이면 배정 정보를 받지 못한 것이다(29-3 문구 유지). [line]은 이 남겨둘 돈의 계산 결과(없으면
  /// 계산 불가)다.
  const _ReserveBlock({
    required this.reserve,
    required this.names,
    required this.allocations,
    required this.line,
    required this.restricted,
    required this.excluded,
    required this.noSalary,
    this.onTap,
    super.key,
  });

  /// 2026-11-03: 누르면 수정 화면을 연다(저장 연결이 없으면 null, 화살표도 없음).
  final VoidCallback? onTap;

  /// 2026-11-03: 계산에서 뺀 계좌의 남겨둘 돈이면 true다. 연결을 부호 없이 보이고 '남겨둘 금액' 줄을 두지 않는다.
  final bool excluded;

  /// 2026-11-03: 계산 결과의 부족 사유가 월급 설정·월급일 없음이면 true다(계산 불가 이유 문구를 고른다).
  final bool noSalary;

  final Reserve reserve;
  final SnapshotNames names;
  final List<Allocation>? allocations;
  final calc.ReserveLine? line;

  /// 2026-11-03: 응답의 배정 일부가 접근 제한으로 생략됐다(연결이 없다고 단정하지 않는다).
  final bool restricted;

  /// 묶음을 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final overlaps = excluded ? null : line?.overlaps;
    final subs = overlaps != null
        ? [
            for (final o in overlaps)
              if (o.unreleasedKrw > 0)
                _ReserveSub(
                  name: names.obligationLabel(o.obligationId),
                  detail:
                      '${names.obligationDue(o.obligationId)} 예정 · '
                      '${reserve.label}에서 ${formatKrw(o.unreleasedKrw)} 사용 예정',
                  amount: formatKrw(-o.unreleasedKrw),
                ),
          ]
        : [
            for (final a in allocations ?? const <Allocation>[])
              _ReserveSub(
                name: names.obligationLabel(a.obligationId),
                detail:
                    '${names.obligationDue(a.obligationId)} 예정 · '
                    '${reserve.label}에서 ${formatKrw(unreleasedKrw(a))} 사용 예정',
                amount: formatKrw(unreleasedKrw(a)),
              ),
          ];
    final effective = line?.effectiveKrw;
    final block = Container(
      padding: const EdgeInsets.symmetric(vertical: PayseSpace.x4),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: PayseColors.dividerRow)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KoText(
                      reserve.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 22 / 15,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                    KoText(
                      names.accountShort(reserve.accountId),
                      style: PayseTypography.caption,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: PayseSpace.x3),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  KoText(
                    formatKrw(reserve.amountKrw),
                    style: PayseTypography.ledgerAmount.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const KoText('설정액', style: PayseTypography.caption),
                ],
              ),
              if (onTap != null) ...[
                const SizedBox(width: PayseSpace.x1),
                const Icon(
                  Icons.chevron_right,
                  size: 16,
                  color: PayseColors.textSecondary,
                ),
              ],
            ],
          ),
          if (allocations == null || (subs.isEmpty && restricted))
            Padding(
              padding: const EdgeInsets.only(top: PayseSpace.x2),
              child: KoText(
                allocations == null ? '연결 정보를 받지 못했어요' : '보여 드릴 수 있는 연결이 없어요',
                key: ValueKey('plan-reserve-links-${reserve.reserveId}'),
                style: PayseTypography.caption,
              ),
            ),
          if (subs.isNotEmpty) ...[
            const SizedBox(height: PayseSpace.x2),
            ...subs,
          ],
          if (subs.isNotEmpty && !excluded) ...[
            Container(
              key: ValueKey('plan-reserve-net-${reserve.reserveId}'),
              margin: const EdgeInsets.only(top: 6),
              padding: const EdgeInsets.only(top: PayseSpace.x2),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: PayseColors.dividerRow)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  const Expanded(
                    child: KoText(
                      '남겨둘 금액',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                  ),
                  KoText(
                    effective == null ? '계산 불가' : formatKrw(effective),
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: effective == null
                          ? FontWeight.w400
                          : FontWeight.w700,
                      color: effective == null
                          ? PayseColors.textSecondary
                          : PayseColors.textPrimary,
                      fontFeatures: PayseTypography.tabular,
                    ),
                  ),
                ],
              ),
            ),
            if (effective == null)
              Padding(
                padding: const EdgeInsets.only(top: PayseSpace.x1),
                child: KoText(
                  noSalary
                      ? '월급 정보가 없어 이번 기간에 겹치는지 알 수 없어요.'
                      : '이번 계산에서 겹치는 금액을 알 수 없어요.',
                  style: PayseTypography.caption,
                ),
              ),
          ],
        ],
      ),
    );
    return onTap == null
        ? block
        : InkWell(
            key: ValueKey('plan-reserve-open-${reserve.reserveId}'),
            onTap: onTap,
            child: block,
          );
  }
}

/// 2026-11-03: 남겨둘 돈 아래 하위 행. 꺾인 선 → 예정 지출 이름(보조 줄 [detail]) … 금액 [amount].
class _ReserveSub extends StatelessWidget {
  /// 2026-11-03: 이름 [name], 보조 줄 [detail], 금액 [amount]로 만든다.
  const _ReserveSub({
    required this.name,
    required this.detail,
    required this.amount,
  });

  final String name;
  final String detail;
  final String amount;

  /// 하위 행을 반환한다.
  ///
  /// @created 2026-11-03
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: PayseSpace.x1),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 12,
            height: 12,
            margin: const EdgeInsets.fromLTRB(2, 3, 6, 0),
            decoration: const BoxDecoration(
              border: Border(
                left: BorderSide(color: PayseColors.borderStrong, width: 1.5),
                bottom: BorderSide(color: PayseColors.borderStrong, width: 1.5),
              ),
            ),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KoText(
                  name,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 21 / 14,
                    color: PayseColors.textPrimary,
                  ),
                ),
                KoText(
                  detail,
                  style: const TextStyle(
                    fontSize: 12,
                    height: 18 / 12,
                    color: PayseColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: PayseSpace.x3),
          KoText(
            amount,
            style: const TextStyle(
              fontSize: 14,
              height: 21 / 14,
              color: PayseColors.textPrimary,
              fontFeatures: PayseTypography.tabular,
            ),
          ),
        ],
      ),
    );
  }
}

/// 2026-11-02: 가운데 안내 문구.
class _Message extends StatelessWidget {
  /// 2026-11-02: 문구 [text]로 만든다.
  const _Message({required this.text, super.key});

  final String text;

  /// 문구를 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 72),
      child: KoText(
        text,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 15, color: PayseColors.textSecondary),
      ),
    );
  }
}

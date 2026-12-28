import 'package:flutter/material.dart';
import 'package:payse_calculation/payse_calculation.dart' as calc;

import '../../data/analysis/recurring_candidates.dart';
import '../../data/financial_snapshot.dart';
import '../../shared/design/amount_format.dart';
import '../../shared/design/floating_notice.dart';
import '../../shared/design/ko_text.dart';
import '../../shared/design/payse_text_field.dart';
import '../../shared/design/payse_tokens.dart';
import '../../shared/design/primary_button.dart';
import '../../shared/design/status_notice.dart';
import '../../shared/design/underlined_text.dart';
import '../connection/connection_review.dart' show accountById, accountLabel;
import 'recurring_candidate_store.dart';

/// 2026-12-15: 04-1 후보 목록을 연다. 계획 탭·분석 완료 화면이 같은 [store]로 연다.
Future<void> openRecurringCandidates(
  BuildContext context, {
  required RecurringCandidateStore store,
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) => RecurringCandidatesScreen(store: store),
  ),
);

/// 2026-12-15: 04-1 반복 지출 후보 목록. 이번 달 아직 나가지 않은 계좌 출금 후보를 위에('이번 달 나갈 것 같은 돈'), 나머지를
/// 아래에('확인이 더 필요한 돈') 둔다. 금액은 마지막으로 나간 금액이며 화면에서 다시 계산하지 않는다. 후보를 누르면 04-2 등록을
/// 열고, 등록·제외하고 돌아오면 알림을 보인다.
class RecurringCandidatesScreen extends StatelessWidget {
  /// 2026-12-15: 후보 상태 [store]로 만든다.
  const RecurringCandidatesScreen({required this.store, super.key});

  final RecurringCandidateStore store;

  /// 2026-12-15: 후보 [candidate]의 등록 화면을 열고, 결정하고 돌아오면 알림을 보인다.
  Future<void> _open(
    BuildContext context,
    FinancialSnapshot snapshot,
    RecurringCandidateView candidate,
  ) async {
    final done = await Navigator.of(context).push<RecurringChoice>(
      MaterialPageRoute(
        builder: (_) => RecurringRegisterScreen(
          store: store,
          snapshot: snapshot,
          candidate: candidate,
        ),
      ),
    );
    if (done == null || !context.mounted) return;
    showFloatingNotice(
      context,
      done == RecurringChoice.excluded
          ? '후보에서 뺐어요. 다시 제안하지 않아요.'
          : '예정 지출로 등록했어요.',
      key: ValueKey('recurring-${done.name}'),
    );
  }

  /// 2026-12-15: 앱바·안내문·두 구역을 반환한다.
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: PayseColors.background,
      appBar: recurringAppBar(context, '반복 지출 후보'),
      body: ListenableBuilder(
        listenable: store,
        builder: (context, _) => switch (store.value) {
          null => const Center(
            key: ValueKey('recurring-loading'),
            child: CircularProgressIndicator(color: PayseColors.charcoal),
          ),
          RecurringCandidatesUnavailable() => const _Message(
            key: ValueKey('recurring-unavailable'),
            text: '반복 지출 후보를 불러오지 못했어요. 잠시 후 다시 확인해 주세요.',
          ),
          RecurringCandidatesReady(:final items) when items.isEmpty =>
            const _Message(
              key: ValueKey('recurring-empty'),
              text: '지금 확인할 반복 지출 후보가 없어요.',
            ),
          final RecurringCandidatesReady ready => _list(context, ready),
        },
      ),
    );
  }

  /// 2026-12-15: 후보가 있는 구역만 그린다.
  Widget _list(BuildContext context, RecurringCandidatesReady ready) {
    final snapshot = store.basis;
    WidgetsBinding.instance.addPostFrameCallback((_) => store.markSeen());
    return ListView(
      key: const ValueKey('recurring-list'),
      padding: const EdgeInsets.only(bottom: PayseSpace.x8),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(
            PayseSpace.screenHorizontal,
            PayseSpace.x1,
            PayseSpace.screenHorizontal,
            0,
          ),
          child: KoText(
            '최근 3개월 동안 매달 비슷하게 나간 돈이에요. 등록하면 예정 지출로 쓸 수 있는 돈 계산에 넣어요. '
            '금액은 마지막으로 나간 금액이에요.',
            style: TextStyle(
              fontSize: 13,
              height: 1.55,
              color: PayseColors.textSecondary,
            ),
          ),
        ),
        for (final (section, title) in const [
          (RecurringCandidateSection.thisMonth, '이번 달 나갈 것 같은 돈'),
          (RecurringCandidateSection.needsCheck, '확인이 더 필요한 돈'),
        ])
          if (ready.inSection(section) case final items
              when items.isNotEmpty) ...[
            _SectionHeader(
              key: ValueKey('recurring-section-${section.name}'),
              title: title,
              count: items.length,
            ),
            for (final item in items)
              _CandidateRow(
                key: ValueKey('recurring-row-${item.candidateKey}'),
                candidate: item,
                onTap: snapshot == null
                    ? null
                    : () => _open(context, snapshot, item),
              ),
          ],
        if (ready.inSection(RecurringCandidateSection.other) case final items
            when items.isNotEmpty)
          _OtherSection(
            items: items,
            initiallyOpen: ready.items.every((c) => !c.registrable),
            onOpen: snapshot == null
                ? null
                : (item) => _open(context, snapshot, item),
          ),
      ],
    );
  }
}

/// 2026-12-15: '그 밖의 반복 지출' 구역. 바로 등록할 수 없는 후보를 기본 접힘(이 구역만 있으면 펼침)으로 따로 묶고 확인 필요 수에는 넣지 않는다.
class _OtherSection extends StatefulWidget {
  /// 2026-12-15: 후보 [items]와 누름 [onOpen]으로 만든다.
  const _OtherSection({
    required this.items,
    required this.initiallyOpen,
    this.onOpen,
  });

  final List<RecurringCandidateView> items;

  /// 2026-12-15: 등록할 수 있는 후보가 없어 이 구역만 있으면 펼친 채로 연다.
  final bool initiallyOpen;
  final void Function(RecurringCandidateView item)? onOpen;

  /// 2026-12-15: 펼침 상태를 만든다.
  @override
  State<_OtherSection> createState() => _OtherSectionState();
}

class _OtherSectionState extends State<_OtherSection> {
  late bool _open = widget.initiallyOpen;

  /// 2026-12-15: 접힌 머리줄과 펼친 후보 줄을 반환한다.
  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            key: const ValueKey('recurring-section-other'),
            onTap: () => setState(() => _open = !_open),
            child: Row(
              children: [
                Expanded(
                  child: _SectionHeader(
                    title: '그 밖의 반복 지출',
                    count: widget.items.length,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(
                    right: PayseSpace.screenHorizontal,
                    top: 22,
                  ),
                  child: Icon(
                    _open ? Icons.expand_less : Icons.expand_more,
                    size: 20,
                    color: PayseColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ),
        if (_open)
          for (final item in widget.items)
            _CandidateRow(
              key: ValueKey('recurring-row-${item.candidateKey}'),
              candidate: item,
              onTap: widget.onOpen == null ? null : () => widget.onOpen!(item),
            ),
      ],
    );
  }
}

/// 2026-12-15: 등록 화면이 돌려주는 결정. 목록 알림 문구를 고른다.
enum RecurringChoice { approved, excluded }

/// 2026-12-15: 04-1·04-2 공통 앱바(뒤로·제목).
PreferredSizeWidget recurringAppBar(
  BuildContext context,
  String title, {
  VoidCallback? onBack,
}) => AppBar(
  backgroundColor: PayseColors.background,
  surfaceTintColor: PayseColors.background,
  foregroundColor: PayseColors.textPrimary,
  centerTitle: false,
  titleSpacing: 0,
  leading: IconButton(
    key: const ValueKey('recurring-back'),
    tooltip: '뒤로',
    icon: const Icon(Icons.chevron_left, size: 28),
    onPressed: onBack ?? () => Navigator.of(context).maybePop(),
  ),
  title: KoText(
    title,
    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
  ),
);

/// 2026-12-15: 구역 제목과 후보 수. 아래에 구역 선을 긋는다.
class _SectionHeader extends StatelessWidget {
  /// 2026-12-15: 제목 [title]과 후보 수 [count]로 만든다.
  const _SectionHeader({required this.title, required this.count, super.key});

  final String title;
  final int count;

  /// 2026-12-15: 제목 줄을 반환한다.
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        PayseSpace.screenHorizontal,
        22,
        PayseSpace.screenHorizontal,
        0,
      ),
      padding: const EdgeInsets.only(bottom: PayseSpace.x2),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: PayseColors.dividerSection)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: KoText(
              title,
              style: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: PayseColors.textPrimary,
              ),
            ),
          ),
          KoText(
            '$count개',
            style: const TextStyle(
              fontSize: 13,
              color: PayseColors.textSecondary,
            ),
          ),
        ],
      ),
    );
  }
}

/// 2026-12-15: 후보 한 줄. 이름(용도 표시명 → 원래 거래명), 아래 줄(용도를 알면 원래 거래명 · 매달 N일쯤 · N번 나갔어요),
/// 오른쪽에 마지막으로 나간 금액. 이번 달 이미 나간 후보는 이름 옆에 회색 라벨을 둔다.
class _CandidateRow extends StatelessWidget {
  /// 2026-12-15: 후보 [candidate]와 누름 [onTap]으로 만든다.
  const _CandidateRow({required this.candidate, this.onTap, super.key});

  final RecurringCandidateView candidate;
  final VoidCallback? onTap;

  /// 2026-12-15: 한 줄을 반환한다.
  @override
  Widget build(BuildContext context) {
    final c = candidate;
    final sub = [
      if (c.interpreted) c.originalName,
      if (c.monthlyDay case final day?) '매달 $day일쯤',
      '${c.evidence.length}번 나갔어요',
    ].join(' · ');
    return Semantics(
      button: onTap != null,
      child: InkWell(
        onTap: onTap,
        child: Container(
          margin: const EdgeInsets.symmetric(
            horizontal: PayseSpace.screenHorizontal,
          ),
          padding: const EdgeInsets.symmetric(vertical: 13),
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
                      runSpacing: 2,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        KoText(
                          c.initialName,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: PayseColors.textPrimary,
                          ),
                        ),
                        if (c.paidThisMonth) const _Label('이번 달 이미 나감'),
                      ],
                    ),
                    const SizedBox(height: 2),
                    KoText(
                      sub,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.5,
                        color: PayseColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: PayseSpace.x2),
              KoText(
                formatKrw(c.amountKrw),
                style: const TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: PayseColors.textPrimary,
                  fontFeatures: PayseTypography.tabular,
                ),
              ),
              const SizedBox(width: PayseSpace.x2),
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

/// 2026-12-15: 회색 상태 라벨(12/500, 바탕 surfaceMuted).
class _Label extends StatelessWidget {
  /// 2026-12-15: 글자 [text]로 만든다.
  const _Label(this.text);

  final String text;

  /// 2026-12-15: 라벨을 반환한다.
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
      decoration: BoxDecoration(
        color: PayseColors.surfaceMuted,
        borderRadius: BorderRadius.circular(8),
      ),
      child: KoText(
        text,
        style: const TextStyle(
          fontSize: 12,
          height: 1.5,
          fontWeight: FontWeight.w500,
          color: PayseColors.textPrimary,
        ),
      ),
    );
  }
}

/// 2026-12-15: 가운데 안내 한 줄.
class _Message extends StatelessWidget {
  /// 2026-12-15: 글자 [text]로 만든다.
  const _Message({required this.text, super.key});

  final String text;

  /// 2026-12-15: 안내를 반환한다.
  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: PayseSpace.screenHorizontal,
        ),
        child: KoText(
          text,
          textAlign: TextAlign.center,
          style: const TextStyle(
            fontSize: 15,
            height: 1.5,
            color: PayseColors.textSecondary,
          ),
        ),
      ),
    );
  }
}

/// 2026-12-15: 04-2 예정 지출로 등록. 이름만 고칠 수 있고(용도 표시명 → 원래 거래명으로 미리 채움) 금액·나가는 날·계산에 넣을
/// 첫 달·나가는 계좌는 후보 값 그대로 보인다. 아래에 근거 거래를 보이고, 용도를 모르는 후보면 찾은 규칙 문장을 더한다.
/// 등록하거나 제외하면 결정을 돌려주며 닫는다. 실패·결과 불명은 화면에 남아 띠로 알린다.
class RecurringRegisterScreen extends StatefulWidget {
  /// 2026-12-15: 후보 상태 [store], 계좌 이름에 쓸 [snapshot], 후보 [candidate]로 만든다.
  const RecurringRegisterScreen({
    required this.store,
    required this.snapshot,
    required this.candidate,
    super.key,
  });

  final RecurringCandidateStore store;
  final FinancialSnapshot snapshot;
  final RecurringCandidateView candidate;

  /// 2026-12-15: 상태 객체를 반환한다.
  @override
  State<RecurringRegisterScreen> createState() =>
      _RecurringRegisterScreenState();
}

/// 2026-12-15: 이름 입력과 마지막 저장 결과를 가진다.
class _RecurringRegisterScreenState extends State<RecurringRegisterScreen> {
  late final TextEditingController _name = TextEditingController(
    text: widget.candidate.initialName,
  );
  RecurringDecideResult? _last;
  bool _excluding = false;
  bool _edited = false;

  /// 2026-12-15: 입력을 폐기한다.
  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  /// 2026-12-15: 이름 오류. 비었거나 80자를 넘으면 그 안내, 아니면 null이다.
  String? get _nameError {
    final n = _name.text.trim().characters.length;
    if (n == 0) return '이름을 입력해 주세요.';
    if (n > 80) return '80자 이내로 입력해 주세요.';
    return null;
  }

  /// 2026-12-15: 등록하거나([exclude]가 false) 제외한다. 저장하면 결정을 돌려주며 닫고, 자료가 바뀌었으면 목록으로 돌아간다.
  Future<void> _decide({required bool exclude}) async {
    FocusScope.of(context).unfocus();
    final store = widget.store;
    setState(() => _excluding = exclude);
    final result = exclude
        ? await store.exclude(widget.candidate)
        : await store.register(widget.candidate, _name.text);
    if (!mounted) return;
    switch (result) {
      case RecurringDecideResult.saved:
        Navigator.of(context)
            .pop(exclude ? RecurringChoice.excluded : RecurringChoice.approved);
      case RecurringDecideResult.stale:
        showFloatingNotice(
          context,
          '그사이 정보가 바뀌어 저장하지 않았어요. 최신 후보를 다시 확인해 주세요.',
          key: const ValueKey('recurring-stale'),
        );
        Navigator.of(context).pop();
      case RecurringDecideResult.sessionEnded:
        return;
      case RecurringDecideResult.rejected || RecurringDecideResult.unknown:
        setState(() => _last = result);
    }
  }

  /// 2026-12-15: 실패·결과 불명 띠. 없으면 null이다.
  Widget? _band() {
    final what = _excluding ? '제외' : '등록';
    return switch (_last) {
      RecurringDecideResult.unknown => StatusNotice(
        key: const ValueKey('recurring-band-unknown'),
        kind: StatusNoticeKind.warning,
        title: '$what 결과를 확인하지 못했어요',
        message: '요청 결과를 받지 못했어요. 다시 시도해 주세요. 이미 저장됐다면 다시 저장하지 않아요.',
      ),
      RecurringDecideResult.rejected => StatusNotice(
        key: const ValueKey('recurring-band-rejected'),
        kind: StatusNoticeKind.saveFailed,
        title: '이 후보를 $what할 수 없어요',
        message: '이미 결정한 후보이거나 정보가 바뀌었어요. 목록에서 다시 확인해 주세요.',
      ),
      _ => null,
    };
  }

  /// 2026-12-15: 이름·읽기 전용 항목·근거·버튼을 반환한다.
  @override
  Widget build(BuildContext context) {
    final c = widget.candidate;
    final busy = widget.store.isBusy(c.candidateKey);
    final account = c.withdrawalAccountId == null
        ? null
        : accountById(widget.snapshot, c.withdrawalAccountId!);
    final band = _band();
    final error = _nameError;
    return Scaffold(
      backgroundColor: PayseColors.background,
      appBar: recurringAppBar(
        context,
        c.registrable ? '예정 지출로 등록' : '반복 지출 후보',
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              key: const ValueKey('recurring-register-scroll'),
              padding: const EdgeInsets.only(bottom: PayseSpace.x6),
              children: [
                ?band,
                if (c.registrable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      PayseSpace.screenHorizontal,
                      18,
                      PayseSpace.screenHorizontal,
                      0,
                    ),
                    child: PayseTextField(
                      key: const ValueKey('recurring-name'),
                      label: '이름',
                      controller: _name,
                      enabled: !busy,
                      textInputAction: TextInputAction.done,
                      onChanged: (_) => setState(() => _edited = true),
                      errorText: _edited ? error : null,
                      helperText: '원래 거래명: ${c.originalName}',
                    ),
                  ),
                _Facts(
                  rows: [
                    (
                      '금액',
                      formatKrw(c.amountKrw),
                      '마지막으로 나간 금액(${_md(c.lastDate)})',
                    ),
                    if (c.monthlyDay case final day?)
                      ('나가는 날', '매달 $day일', null),
                    if (c.firstMonth case final month?)
                      (
                        '계산에 넣을 첫 달',
                        _yearMonth(month),
                        c.firstMonthNote ==
                                RecurringFirstMonthNote.paidThisMonth
                            ? '이번 달은 이미 나가서 다음 달부터 계산해요.'
                            : c.firstMonthNote ==
                                  RecurringFirstMonthNote.dayPassed
                            ? '예상일이 지났지만 아직 출금 내역이 없어 이번 달부터 계산해요.'
                            : null,
                      ),
                    if (account != null)
                      ('나가는 계좌', accountLabel(widget.snapshot, account), null),
                  ],
                ),
                _Evidence(candidate: c),
                if (!c.registrable)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      PayseSpace.screenHorizontal,
                      PayseSpace.x4,
                      PayseSpace.screenHorizontal,
                      0,
                    ),
                    child: KoText(
                      key: const ValueKey('recurring-blocked'),
                      c.block == RecurringRegisterBlock.cardPurchase
                          ? '지금은 계좌에서 직접 나가는 돈만 예정 지출로 등록할 수 있어요.'
                          : '매달 언제 나가는지 아직 알기 어려워요. 나가는 날이 정해져야 등록할 수 있어요.',
                      style: const TextStyle(
                        fontSize: 13,
                        height: 1.5,
                        color: PayseColors.textSecondary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                PayseSpace.screenHorizontal,
                PayseSpace.x4,
                PayseSpace.screenHorizontal,
                PayseSpace.x2,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (c.registrable)
                    PrimaryButton(
                      key: const ValueKey('recurring-register'),
                      label: busy && !_excluding ? '등록하는 중' : '등록하기',
                      onPressed: busy || error != null
                          ? null
                          : () => _decide(exclude: false),
                    ),
                  TextButton(
                    key: const ValueKey('recurring-exclude'),
                    onPressed: busy ? null : () => _decide(exclude: true),
                    style: TextButton.styleFrom(
                      minimumSize: const Size.fromHeight(PayseSize.touchMin),
                      foregroundColor: PayseColors.textPrimary,
                    ),
                    child: UnderlinedText(
                      busy && _excluding ? '제외하는 중' : '반복 지출이 아니에요',
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 2026-12-15: 읽기 전용 항목 목록. 각 행은 (이름, 값, 값 아래 작은 설명)이다.
class _Facts extends StatelessWidget {
  /// 2026-12-15: 행 [rows]로 만든다.
  const _Facts({required this.rows});

  final List<(String, String, String?)> rows;

  /// 2026-12-15: 목록을 반환한다.
  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('recurring-facts'),
      margin: const EdgeInsets.fromLTRB(
        PayseSpace.screenHorizontal,
        22,
        PayseSpace.screenHorizontal,
        0,
      ),
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: PayseColors.dividerSection)),
      ),
      child: Column(
        children: [
          for (final (name, value, note) in rows)
            Container(
              constraints: const BoxConstraints(minHeight: 48),
              padding: const EdgeInsets.symmetric(vertical: PayseSpace.x2),
              decoration: const BoxDecoration(
                border: Border(
                  bottom: BorderSide(color: PayseColors.dividerRow),
                ),
              ),
              child: Row(
                children: [
                  KoText(
                    name,
                    style: const TextStyle(
                      fontSize: 15,
                      color: PayseColors.textSecondary,
                    ),
                  ),
                  const SizedBox(width: PayseSpace.x3),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        KoText(
                          value,
                          textAlign: TextAlign.end,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: PayseColors.textPrimary,
                            fontFeatures: PayseTypography.tabular,
                          ),
                        ),
                        if (note != null)
                          KoText(
                            note,
                            textAlign: TextAlign.end,
                            style: const TextStyle(
                              fontSize: 12,
                              height: 1.5,
                              color: PayseColors.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 2026-12-15: '이렇게 찾았어요'. 용도를 모르는 후보면 찾은 규칙 문장을 더하고, 근거 거래(날짜·금액)를 왼쪽 세로선과 함께 보인다.
class _Evidence extends StatelessWidget {
  /// 2026-12-15: 후보 [candidate]로 만든다.
  const _Evidence({required this.candidate});

  final RecurringCandidateView candidate;

  /// 2026-12-15: 근거 구역을 반환한다.
  @override
  Widget build(BuildContext context) {
    final c = candidate;
    const small = TextStyle(
      fontSize: 12.5,
      height: 1.6,
      color: PayseColors.textSecondary,
    );
    const cell = TextStyle(
      fontSize: 13.5,
      height: 1.6,
      color: PayseColors.textPrimary,
      fontFeatures: PayseTypography.tabular,
    );
    return Padding(
      key: const ValueKey('recurring-evidence'),
      padding: const EdgeInsets.fromLTRB(
        PayseSpace.screenHorizontal,
        PayseSpace.x4,
        PayseSpace.screenHorizontal,
        0,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const KoText(
            '이렇게 찾았어요',
            style: TextStyle(
              fontSize: 12.5,
              height: 1.6,
              fontWeight: FontWeight.w600,
              color: PayseColors.textPrimary,
            ),
          ),
          const SizedBox(height: 6),
          if (!c.interpreted) ...[
            KoText(
              key: const ValueKey('recurring-rule'),
              c.monthlyDay == null
                  ? '매달 비슷한 금액이 나가서 반복 지출로 찾았어요.'
                  : '매달 ${c.monthlyDay}일쯤 비슷한 금액이 나가서 반복 지출로 찾았어요.',
              style: small,
            ),
            const SizedBox(height: PayseSpace.x2),
          ],
          Container(
            padding: const EdgeInsets.only(left: PayseSpace.x3),
            decoration: const BoxDecoration(
              border: Border(
                left: BorderSide(color: PayseColors.dividerSection, width: 2),
              ),
            ),
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              columnWidths: const {0: IntrinsicColumnWidth()},
              children: [
                for (final e in c.evidence)
                  TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(
                          right: PayseSpace.x4,
                          bottom: PayseSpace.x1,
                        ),
                        child: KoText(_md(e.date), style: cell),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: PayseSpace.x1),
                        child: KoText(
                          formatKrw(e.amountKrw),
                          textAlign: TextAlign.end,
                          style: cell.copyWith(fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 2026-12-15: 'M월 D일'.
String _md(calc.BusinessDate date) => '${date.month}월 ${date.day}일';

/// 2026-12-15: 'YYYY-MM'을 'YYYY년 M월'로 바꾼다.
String _yearMonth(String month) {
  final [year, m] = month.split('-');
  return '$year년 ${int.parse(m)}월';
}

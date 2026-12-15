import 'package:flutter/material.dart';
import 'package:payse_calculation/payse_calculation.dart' as calc;

import '../../data/financial_snapshot.dart';
import '../../shared/design/amount_format.dart';
import '../../shared/design/ko_text.dart';
import '../../shared/design/notice_band.dart';
import '../../shared/design/payse_tokens.dart';
import '../connection/connection_review.dart';
import 'home_screen.dart' show asOfLabel;
import 'transaction_query.dart';
import 'transaction_rules.dart';
import 'transactions_screen.dart' show TxLabel, openTransactionDetail;

/// 02-4 전체 거래 목적 안내 아래 '최근 1년 소비 · [일부 내역] 금액 ›' 한 줄(최소 48dp). 누르면 02-7 월별 소비를 연다.
/// 금액은 계산 결과를 그대로 쓰고, 금액이 없으면 '확인 불가'다. 날짜 범위는 02-7 맨 위에서 보인다.
///
/// @created 2026-12-11
/// @usedBy _TransactionsScreenState.build
class AnnualSpendingSummaryRow extends StatelessWidget {
  /// 집계 결과 [spending]과 누르기 [onTap]으로 만든다.
  ///
  /// @created 2026-12-11
  /// @usedBy _TransactionsScreenState.build
  const AnnualSpendingSummaryRow({
    required this.spending,
    required this.onTap,
    super.key,
  });

  final calc.AnnualSpending spending;
  final VoidCallback onTap;

  /// 한 줄 요약을 반환한다.
  ///
  /// @created 2026-12-11
  /// @usedBy Flutter 위젯 트리
  @override
  Widget build(BuildContext context) {
    final net = spending.netKrw;
    final partial = _Uncertainty.ofYear(spending).labeled;
    final amount = net == null ? '확인 불가' : formatKrw(net);
    return Semantics(
      button: true,
      label:
          '최근 1년 소비${partial ? ', 일부 내역' : ''}, '
          '${net == null ? '확인 불가' : spokenKrw(net)}',
      excludeSemantics: true,
      onTap: onTap,
      child: InkWell(
        key: const ValueKey('annual-summary'),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: PayseSize.touchMin),
          padding: const EdgeInsets.symmetric(
            horizontal: PayseSpace.screenHorizontal,
          ),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: PayseColors.dividerSection),
            ),
          ),
          child: Row(
            children: [
              const Expanded(
                child: KoText(
                  '최근 1년 소비',
                  maxLines: 1,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: PayseColors.textPrimary,
                  ),
                ),
              ),
              if (partial) ...[
                const TxLabel('일부 내역', key: ValueKey('annual-summary-partial')),
                const SizedBox(width: PayseSpace.x2 - 2),
              ],
              KoText(
                amount,
                key: const ValueKey('annual-summary-amount'),
                style: TextStyle(
                  fontSize: 15,
                  fontWeight: net == null ? FontWeight.w500 : FontWeight.w700,
                  color: net == null
                      ? PayseColors.textSecondary
                      : PayseColors.textPrimary,
                  fontFeatures: PayseTypography.tabular,
                ),
              ),
              const SizedBox(width: PayseSpace.x1),
              const Icon(
                Icons.chevron_right,
                size: 20,
                color: PayseColors.textSecondary,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 02-7 월별 소비. 연결한 계좌·카드 전체 고정이며 필터가 없다. 최근 1년 합계·대상·기간·기준 시각·계산 방식과 최근 달이
/// 위인 달별 장부, 아래에 소비 합계에서 뺀 '분류 확인 필요'를 보인다. 일부 자료만 받았으면 맨 위 안내 띠를 둔다. 금액은
/// [spending]을 그대로 쓰고 화면에서 더하거나 빼지 않는다. 달을 누르면 그 달 'YYYY-MM'으로 닫는다(02-4가 기간을 맞춤).
///
/// @created 2026-12-11
/// @usedBy _TransactionsScreenState._openAnnual
class AnnualSpendingScreen extends StatelessWidget {
  /// 집계 결과 [spending], 같은 수집 결과의 Snapshot [snapshot]과 거래 전체 [transactions]로 만든다.
  ///
  /// @created 2026-12-11
  /// @usedBy _TransactionsScreenState._openAnnual
  const AnnualSpendingScreen({
    required this.spending,
    required this.snapshot,
    required this.transactions,
    super.key,
  });

  final calc.AnnualSpending spending;
  final FinancialSnapshot snapshot;
  final List<SourceTransaction> transactions;

  /// 화면을 반환한다.
  ///
  /// @created 2026-12-11
  /// @usedBy Flutter 위젯 트리
  @override
  Widget build(BuildContext context) {
    final uncertainty = _Uncertainty.ofYear(spending);
    final partial = spending.completeness == calc.SpendingCompleteness.partial;
    final net = spending.netKrw;
    final instruments = spending.instrumentIds.toSet();
    final accounts = (snapshot.accounts ?? const <Account>[])
        .where((a) => instruments.contains(a.accountId))
        .length;
    final cards = (snapshot.cards ?? const <PaymentCard>[])
        .where((c) => instruments.contains(c.cardId))
        .length;
    final first = spending.startExclusive.addDays(1).toString();
    final last = spending.endInclusive.toString();
    final range = QueryBounds(
      first,
      last,
    ).rangeText(const PeriodSelection(PeriodKind.recent1y));
    const caption = TextStyle(
      fontSize: 12,
      height: 18 / 12,
      color: PayseColors.textSecondary,
    );

    return Scaffold(
      backgroundColor: PayseColors.background,
      appBar: AppBar(
        backgroundColor: PayseColors.background,
        surfaceTintColor: PayseColors.background,
        foregroundColor: PayseColors.textPrimary,
        centerTitle: false,
        titleSpacing: 0,
        title: const KoText(
          '월별 소비',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
        ),
      ),
      body: ListView(
        key: const ValueKey('annual-list'),
        children: [
          if (uncertainty.any)
            NoticeBand(
              key: const ValueKey('annual-band-partial'),
              title: uncertainty.gaps
                  ? '일부 거래 내역만 확인할 수 있어요'
                  : uncertainty.original
                  ? '일부 거래의 원래 결제 내역을 확인할 수 없어요'
                  : '일부 거래의 처리 상태나 날짜를 확인할 수 없어요',
              body: _bandText(uncertainty),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              PayseSpace.screenHorizontal,
              PayseSpace.x5,
              PayseSpace.screenHorizontal,
              0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const KoText(
                      '최근 1년 소비',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                    if (uncertainty.labeled) ...[
                      const SizedBox(width: PayseSpace.x2),
                      const TxLabel('일부 내역', key: ValueKey('annual-partial')),
                    ],
                  ],
                ),
                const SizedBox(height: 6),
                _HeroAmount(net),
                if (net != null && net < 0)
                  Padding(
                    padding: const EdgeInsets.only(top: PayseSpace.x1),
                    child: KoText(
                      partial
                          ? '이 기간에 확인된 내역에서는 쓴 돈보다 돌려받은 돈이 많아요.'
                          : '이 기간에는 쓴 돈보다 돌려받은 돈이 많아요.',
                      key: const ValueKey('annual-negative'),
                      style: caption,
                    ),
                  ),
                const SizedBox(height: PayseSpace.x2),
                KoText(
                  '연결한 계좌 $accounts개·카드 $cards개',
                  key: const ValueKey('annual-target'),
                  style: caption,
                ),
                KoText(
                  range,
                  key: const ValueKey('annual-range'),
                  style: caption,
                ),
                KoText(
                  asOfLabel(spending.context.asOf),
                  key: const ValueKey('annual-basis'),
                  style: caption,
                ),
                const SizedBox(height: 14),
                const KoText(
                  '이용한 달의 소비에 포함하고, 환불받은 금액은 돌려받은 달의 소비에서 빼요.\n'
                  '내 계좌 간 이체와 카드대금 납부는 제외해요.',
                  key: ValueKey('annual-rule'),
                  style: TextStyle(
                    fontSize: 12.5,
                    height: 1.55,
                    color: PayseColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 18),
                const Divider(
                  height: 1,
                  thickness: 1,
                  color: PayseColors.dividerSection,
                ),
                for (final m in spending.months.reversed)
                  _MonthRow(
                    month: m,
                    divider:
                        !(identical(m, spending.months.first) &&
                            spending.unclassifiedCount > 0),
                    onTap: () => Navigator.of(context)
                        .pop('${m.year}-${m.month.toString().padLeft(2, '0')}'),
                  ),
                if (spending.unclassifiedCount > 0) ...[
                  const SizedBox(height: PayseSpace.x5),
                  _Unclassified(
                    spending: spending,
                    snapshot: snapshot,
                    transactions: transactions,
                  ),
                ],
                const SizedBox(height: PayseSpace.x8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 안내 띠 설명. 받지 못한 구간이 있으면 수단별 기간을 한 줄씩 쓰고, 원거래 미확보·날짜·상태 미확인은 제목에 쓰지 않은
  /// 원인만 한 문장씩 덧붙인다. 분류 확인 필요는 띠에 쓰지 않는다(아래 줄에서 설명).
  ///
  /// @created 2026-12-11
  /// @usedBy AnnualSpendingScreen.build
  /// @modified 2026-12-11 - 일부 내역 원인(받지 못한 구간·원거래 미확보·날짜·상태 미확인)별 문구로 나눔
  String _bandText(_Uncertainty u) {
    final parts = <String>[];
    if (u.gaps) {
      final byInstrument = <String, List<calc.SpendingGap>>{};
      for (final g in spending.gaps) {
        byInstrument.putIfAbsent(g.instrumentId, () => []).add(g);
      }
      parts.add('금융사에서 아래 기간의 거래 내역을 받지 못했어요. 받은 내역으로만 계산했어요.');
      for (final MapEntry(key: id, value: gaps) in byInstrument.entries) {
        final ranges = [
          for (final g in gaps)
            QueryBounds(
              g.from.toString(),
              g.through.toString(),
            ).rangeText(const PeriodSelection(PeriodKind.recent1y)),
        ];
        parts.add('${_instrumentName(id)}: ${ranges.join(', ')}');
      }
    } else {
      parts.add('확인된 내역으로만 계산했어요.');
    }
    if (u.original && u.gaps) {
      parts.add('일부 거래의 원래 결제 내역도 확인할 수 없어요.');
    }
    if (u.status && (u.gaps || u.original)) {
      parts.add('일부 거래의 처리 상태나 날짜도 확인할 수 없어요.');
    }
    return parts.join('\n');
  }

  /// 수단 [id]의 이름('은행명 계좌 이름 ····끝 4자리' 또는 '카드 상품명 ····끝 4자리').
  ///
  /// @created 2026-12-11
  /// @usedBy AnnualSpendingScreen._bandText
  String _instrumentName(String id) {
    final account = accountById(snapshot, id);
    if (account != null) {
      return '${institutionName(snapshot, account.institutionCode)} '
          '${account.nickname ?? account.productName} '
          '····${lastFour(account.maskedNumber)}';
    }
    final card = cardById(snapshot, id);
    return card == null
        ? '연결한 수단'
        : '${card.productName} ····${lastFour(card.maskedNumber)}';
  }
}

/// 02-7 맨 위 큰 금액('18,420,300원', 음수는 '−'). 금액이 없으면 '확인 불가'다.
///
/// @created 2026-12-11
/// @usedBy AnnualSpendingScreen.build
class _HeroAmount extends StatelessWidget {
  /// 원 단위 금액 [net](null이면 확인 불가)으로 만든다.
  ///
  /// @created 2026-12-11
  /// @usedBy AnnualSpendingScreen.build
  const _HeroAmount(this.net);

  final int? net;

  /// 금액을 반환한다.
  ///
  /// @created 2026-12-11
  /// @usedBy Flutter 위젯 트리
  @override
  Widget build(BuildContext context) {
    final value = net;
    if (value == null) {
      return const KoText(
        '확인 불가',
        key: ValueKey('annual-amount'),
        style: TextStyle(
          fontSize: 28,
          fontWeight: FontWeight.w700,
          color: PayseColors.textSecondary,
        ),
      );
    }
    return Semantics(
      label: spokenKrw(value),
      excludeSemantics: true,
      child: Text.rich(
        key: const ValueKey('annual-amount'),
        TextSpan(
          children: [
            TextSpan(text: formatKrwDigits(value)),
            const TextSpan(
              text: '원',
              style: TextStyle(fontSize: 38 * 0.52, letterSpacing: 0),
            ),
          ],
        ),
        style: const TextStyle(
          fontSize: 38,
          height: 1.12,
          fontWeight: FontWeight.w800,
          letterSpacing: -1.5,
          color: PayseColors.textPrimary,
          fontFeatures: PayseTypography.tabular,
        ),
      ),
    );
  }
}

/// 달별 장부 한 줄. 달 이름(양 끝 달은 'N일부터'·'N일까지')·'일부 내역' 라벨·금액(없으면 '확인 불가')과 ›. 금액이 음수면
/// 아래 한 줄로 이유를 쓴다. 누르면 그 달 거래 목록으로 간다.
///
/// @created 2026-12-11
/// @usedBy AnnualSpendingScreen.build
class _MonthRow extends StatelessWidget {
  /// 달 결과 [month]와 누르기 [onTap]으로 만든다.
  ///
  /// @created 2026-12-11
  /// @usedBy AnnualSpendingScreen.build
  const _MonthRow({
    required this.month,
    required this.onTap,
    this.divider = true,
  });

  final calc.MonthlySpending month;
  final VoidCallback onTap;

  /// 아래 구분선을 그릴지 여부. 바로 아래에 구역 선이 오면 false다.
  final bool divider;

  /// 줄을 반환한다.
  ///
  /// @created 2026-12-11
  /// @usedBy Flutter 위젯 트리
  @override
  Widget build(BuildContext context) {
    final m = month;
    final id = '${m.year}-${m.month.toString().padLeft(2, '0')}';
    final net = m.netKrw;
    final partial = m.completeness == calc.SpendingCompleteness.partial;
    final labeled = _Uncertainty.of(
      m.gaps,
      m.reviews,
      m.entries,
      m.completeness,
    ).labeled;
    final note = !m.partialMonth
        ? null
        : m.firstDate.day != 1
        ? '${m.firstDate.day}일부터'
        : '${m.lastDate.day}일까지';
    final negative = net != null && net < 0
        ? (partial
              ? '이 달에 확인된 내역에서는 쓴 돈보다 돌려받은 돈이 많아요.'
              : '이 달에는 쓴 돈보다 돌려받은 돈이 많아요.')
        : null;
    return InkWell(
      key: ValueKey('annual-month-$id'),
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: PayseSize.touchMin),
        padding: const EdgeInsets.symmetric(vertical: PayseSpace.x6),
        decoration: BoxDecoration(
          border: divider
              ? const Border(bottom: BorderSide(color: PayseColors.dividerRow))
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Row(
              children: [
                Expanded(
                  child: Wrap(
                    spacing: PayseSpace.x2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      KoText(
                        '${m.year}년 ${m.month}월',
                        style: const TextStyle(
                          fontSize: 15,
                          color: PayseColors.textPrimary,
                        ),
                      ),
                      if (note != null)
                        KoText(
                          note,
                          key: ValueKey('annual-month-note-$id'),
                          style: const TextStyle(
                            fontSize: 12,
                            color: PayseColors.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: PayseSpace.x3),
                if (labeled) ...[
                  TxLabel('일부 내역', key: ValueKey('annual-month-partial-$id')),
                  const SizedBox(width: 6),
                ],
                KoText(
                  net == null ? '확인 불가' : formatKrw(net),
                  key: ValueKey('annual-month-amount-$id'),
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: net == null ? FontWeight.w500 : FontWeight.w600,
                    color: net == null
                        ? PayseColors.textSecondary
                        : PayseColors.textPrimary,
                    fontFeatures: PayseTypography.tabular,
                  ),
                ),
                const SizedBox(width: PayseSpace.x1),
                const Icon(
                  Icons.chevron_right,
                  size: 20,
                  color: PayseColors.textSecondary,
                ),
              ],
            ),
            if (negative != null)
              Padding(
                padding: const EdgeInsets.only(top: PayseSpace.x1, right: 24),
                child: KoText(
                  negative,
                  key: ValueKey('annual-month-negative-$id'),
                  textAlign: TextAlign.end,
                  style: const TextStyle(
                    fontSize: 12,
                    color: PayseColors.textSecondary,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// '분류 확인 필요 N건 · 금액'. 분류 없는 계좌 출금이라 소비 합계에 넣지 않은 거래이며, 누르면 그 거래들을 펼치고 거래를
/// 누르면 기존 02-5 거래 상세를 연다. 건수·금액은 계산 결과(unclassifiedCount·unclassifiedKrw)를 그대로 쓴다.
///
/// @created 2026-12-11
/// @usedBy AnnualSpendingScreen.build
class _Unclassified extends StatefulWidget {
  /// 집계 결과 [spending], Snapshot [snapshot], 같은 수집 결과의 거래 [transactions]로 만든다.
  ///
  /// @created 2026-12-11
  /// @usedBy AnnualSpendingScreen.build
  const _Unclassified({
    required this.spending,
    required this.snapshot,
    required this.transactions,
  });

  final calc.AnnualSpending spending;
  final FinancialSnapshot snapshot;
  final List<SourceTransaction> transactions;

  /// 상태 객체를 반환한다.
  ///
  /// @created 2026-12-11
  /// @usedBy Flutter State 수명주기
  @override
  State<_Unclassified> createState() => _UnclassifiedState();
}

/// 펼침 여부를 가진다.
///
/// @created 2026-12-11
/// @usedBy _Unclassified.createState
class _UnclassifiedState extends State<_Unclassified> {
  bool _open = false;

  /// 머리 줄과 펼친 거래 목록을 반환한다.
  ///
  /// @created 2026-12-11
  /// @usedBy Flutter 위젯 트리
  @override
  Widget build(BuildContext context) {
    final s = widget.spending;
    final all = [
      ...widget.transactions,
      ...?widget.snapshot.relatedTransactions,
    ];
    SourceTransaction? find(String id) {
      for (final t in all) {
        if (t.transactionId == id) return t;
      }
      return null;
    }

    final rows = [
      for (final r in s.reviews)
        if (r.reason == calc.SpendingReviewReason.unclassified) r,
    ]..sort(_newestFirst);
    return DecoratedBox(
      decoration: const BoxDecoration(
        border: Border(top: BorderSide(color: PayseColors.dividerSection)),
      ),
      child: Column(
        children: [
          Semantics(
            button: true,
            expanded: _open,
            child: InkWell(
              key: const ValueKey('annual-unclassified'),
              onTap: () => setState(() => _open = !_open),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 13),
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: PayseColors.dividerRow),
                  ),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          KoText(
                            '분류 확인 필요',
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: PayseColors.textPrimary,
                            ),
                          ),
                          KoText(
                            '아직 분류되지 않은 출금이에요. 소비 합계에는 포함하지 않았어요.',
                            style: TextStyle(
                              fontSize: 12,
                              color: PayseColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: PayseSpace.x3),
                    KoText(
                      '${s.unclassifiedCount}건 · ${formatKrw(s.unclassifiedKrw)}',
                      key: const ValueKey('annual-unclassified-total'),
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                        fontFeatures: PayseTypography.tabular,
                      ),
                    ),
                    const SizedBox(width: PayseSpace.x1),
                    Icon(
                      _open ? Icons.expand_less : Icons.expand_more,
                      size: 20,
                      color: PayseColors.textSecondary,
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_open)
            for (final r in rows)
              _UnclassifiedRow(
                review: r,
                transaction: find(r.transactionId),
                snapshot: widget.snapshot,
                onOpen: (t) =>
                    openTransactionDetail(context, widget.snapshot, all, t),
              ),
        ],
      ),
    );
  }
}

/// 펼친 확인 항목 순서. 최근 날짜가 위, 날짜 없는 항목은 맨 아래, 같으면 거래 ID 순이다.
///
/// @created 2026-12-11
/// @usedBy _UnclassifiedState.build
int _newestFirst(calc.SpendingReview a, calc.SpendingReview b) {
  final da = a.date;
  final db = b.date;
  if (da != null && db != null) {
    final byDate = db.compareTo(da);
    if (byDate != 0) return byDate;
  } else if (da != db) {
    return da == null ? 1 : -1;
  }
  return a.transactionId.compareTo(b.transactionId);
}

/// 펼친 '분류 확인 필요' 거래 한 줄(거래처, 'M월 D일 출금 · 계좌', 금액, ›). 원천 거래를 찾지 못하면 누를 수 없다.
///
/// @created 2026-12-11
/// @usedBy _UnclassifiedState.build
class _UnclassifiedRow extends StatelessWidget {
  /// 확인 항목 [review], 원천 거래 [transaction](없으면 null), Snapshot [snapshot], 상세 열기 [onOpen]으로 만든다.
  ///
  /// @created 2026-12-11
  /// @usedBy _UnclassifiedState.build
  const _UnclassifiedRow({
    required this.review,
    required this.transaction,
    required this.snapshot,
    required this.onOpen,
  });

  final calc.SpendingReview review;
  final SourceTransaction? transaction;
  final FinancialSnapshot snapshot;
  final ValueChanged<SourceTransaction> onOpen;

  /// 줄을 반환한다.
  ///
  /// @created 2026-12-11
  /// @usedBy Flutter 위젯 트리
  @override
  Widget build(BuildContext context) {
    final t = transaction;
    final date = review.date;
    final caption = [
      if (date != null) '${date.month}월 ${date.day}일 출금',
      if (t != null) ?meansLabel(snapshot, t),
    ].join(' · ');
    return InkWell(
      key: ValueKey('annual-unclassified-${review.transactionId}'),
      onTap: t == null ? null : () => onOpen(t),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(PayseSpace.x3, 6, 0, 6),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  KoText(
                    t?.merchantName ?? '거래',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13,
                      color: PayseColors.textPrimary,
                    ),
                  ),
                  if (caption.isNotEmpty)
                    KoText(
                      caption,
                      style: const TextStyle(
                        fontSize: 12,
                        color: PayseColors.textSecondary,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: PayseSpace.x3),
            KoText(
              formatKrw(review.amountKrw),
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: PayseColors.textPrimary,
                fontFeatures: PayseTypography.tabular,
              ),
            ),
            const SizedBox(width: PayseSpace.x1),
            Icon(
              Icons.chevron_right,
              size: 20,
              color: t == null ? Colors.transparent : PayseColors.textSecondary,
            ),
          ],
        ),
      ),
    );
  }
}

/// 결과가 일부 내역인 원인. 분류 확인 필요(unclassified)는 거래를 모두 받았고 합계에서 뺀 이유가 아래 줄에 있으므로
/// 원인으로 보지 않는다. 금액은 계산하지 않고 계산 결과의 공백·확인 사유만 읽는다.
///
/// @created 2026-12-11
/// @usedBy AnnualSpendingSummaryRow.build, AnnualSpendingScreen.build, _MonthRow.build
class _Uncertainty {
  /// 받지 못한 조회 구간 [gaps], 원거래 미확보 [original], 날짜·상태 미확인 [status], 계산 결과가 partial인지
  /// [partial]로 만든다.
  ///
  /// @created 2026-12-11
  /// @usedBy _Uncertainty.of
  const _Uncertainty({
    required this.gaps,
    required this.original,
    required this.status,
    required this.partial,
  });

  /// 공백 [gaps], 확인 항목 [reviews], 반영 항목 [entries](미확인 취소가 걸린 원구매 포함)에서 원인을 고른다.
  /// [completeness]는 그 달 또는 연간 결과의 완전성이다.
  ///
  /// @created 2026-12-11
  /// @usedBy _Uncertainty.ofYear, _MonthRow.build
  factory _Uncertainty.of(
    List<calc.SpendingGap> gaps,
    List<calc.SpendingReview> reviews,
    Iterable<calc.SpendingEntry> entries,
    calc.SpendingCompleteness completeness,
  ) {
    bool has(Set<calc.SpendingReviewReason> reasons) =>
        reviews.any((r) => reasons.contains(r.reason));
    return _Uncertainty(
      gaps: gaps.isNotEmpty,
      original: has(const {
        calc.SpendingReviewReason.unresolvedOriginal,
        calc.SpendingReviewReason.unlinkedRefund,
        calc.SpendingReviewReason.unlinkedCancellation,
        calc.SpendingReviewReason.unresolvedPair,
      }),
      status:
          has(const {
            calc.SpendingReviewReason.unknownDate,
            calc.SpendingReviewReason.unknownStatus,
          }) ||
          entries.any((e) => e.unconfirmedIds.isNotEmpty),
      partial: completeness == calc.SpendingCompleteness.partial,
    );
  }

  /// 1년 결과 [spending]의 원인. 날짜 미상 확인 항목은 달에 없고 연간에만 있다.
  ///
  /// @created 2026-12-11
  /// @usedBy AnnualSpendingSummaryRow.build, AnnualSpendingScreen.build
  factory _Uncertainty.ofYear(calc.AnnualSpending spending) => _Uncertainty.of(
    spending.gaps,
    spending.reviews,
    spending.months.expand((m) => m.entries),
    spending.completeness,
  );

  final bool gaps;
  final bool original;
  final bool status;
  final bool partial;

  /// 원인이 하나라도 있으면 true다(안내 띠).
  bool get any => gaps || original || status;

  /// '일부 내역' 라벨을 붙이면 true다. 금액이 있는 partial 결과이고 분류 확인 필요 밖의 원인이 있을 때다.
  bool get labeled => partial && any;
}

import 'package:flutter/material.dart';

import '../../data/connection/financial_api.dart';
import '../../data/financial_snapshot.dart';
import '../../shared/design/amount_format.dart';
import '../../shared/design/confirm_dialog.dart';
import '../../shared/design/ko_text.dart';
import '../../shared/design/payse_tokens.dart';
import '../connection/connection_flow_controller.dart';
import '../connection/connection_presentation_policy.dart';
import '../connection/connection_review.dart';
import '../connection/connection_screens.dart';
import 'account_rename_sheet.dart';
import 'home_calculation.dart';
import 'home_screen.dart' show asOfLabel;
import 'pull_refresh.dart';
import 'salary_notice.dart';
import 'tab_header.dart';

/// 2026-10-29: 계좌 탭에서 저장에 쓰는 세션 연결. 세션 저장소 [repository], 01-1 재사용에 쓰는 표시 정책 [policy],
/// 세션 무효 처리 [onSessionInvalid], 저장 뒤 최신 Snapshot을 앱에 반영하는 [onSnapshot]이다.
typedef AccountsWriter = ({
  UserFinancialRepository repository,
  ConnectionPresentationPolicy policy,
  VoidCallback onSessionInvalid,
  ValueChanged<FinancialSnapshot> onSnapshot,
});

/// 2026-10-29: 01-1을 [snapshot]의 계산 포함 계좌가 고른 상태로 열고, 저장되면 [writer]로 앱에 반영한다. 떠 있는 알림은
/// 닫아 다음 화면의 아래 버튼을 가리지 않게 한다.
/// 2026-11-03: 내 정보 탭도 같은 화면·저장을 쓰도록 계좌 관리 밖으로 꺼냈다(29-4).
Future<void> openAccountSelection(
  BuildContext context,
  FinancialSnapshot snapshot,
  AccountsWriter writer,
) async {
  ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
  final next = await Navigator.of(context).push<FinancialSnapshot>(
    MaterialPageRoute(
      builder: (_) => AccountSelectionPage(snapshot: snapshot, writer: writer),
    ),
  );
  if (next != null) writer.onSnapshot(next);
}

/// 2026-10-29: 월급 정보 줄 설명. [snapshot]의 월급 설정 [salary]에서 저장된 값만 '매월 D일 · 금액 · 기관 ····끝 4자리'로 잇는다.
/// 2026-11-03: 내 정보 탭도 같은 문구를 쓰도록 계좌 관리 밖으로 꺼냈다(29-4).
String salarySummary(FinancialSnapshot snapshot, SalarySetting salary) {
  final id = salary.salaryAccountId;
  final account = id == null ? null : accountById(snapshot, id);
  return [
    if (salary.salaryDay case final day?) '매월 $day일' else '월급일 미입력',
    if (salary.salaryAmountKrw case final amount?)
      formatKrw(amount)
    else
      '금액 미입력',
    if (salary.salaryAccountRestricted)
      '월급 계좌 정보를 볼 수 없어요'
    else if (account != null)
      '${institutionName(snapshot, account.institutionCode)} '
          '····${lastFour(account.maskedNumber)}',
  ].join(' · ');
}

/// 2026-10-29: 02-3 계좌 관리(29-1 단독). 계산에 포함한 계좌 잔액·계좌 수·기준 시각 → '계산에 포함할 계좌 바꾸기' →
/// 금융사별 계좌 목록(이름·끝 4자리·보조 정보·잔액·연필). 계산에서 제외한 계좌도 보이되 흐리게 두고 표시를 붙인다.
/// 잔액 합계는 홈 계산 결과(B)를 그대로 쓰고 화면에서 더하지 않는다. 2026-10-30: '계좌·카드' 탭의 '계좌 관리'로 들어가며
/// 제목은 그 탭이 보인다. 계좌 행을 누르면 그 계좌의 거래 내역을 연다(29-2).
class AccountsScreen extends StatelessWidget {
  /// 2026-10-29: 현재 Snapshot [snapshot], 홈 계산 [calculation], 저장 연결 [writer](없으면 연필·바꾸기 비활성)로 만든다.
  /// 2026-10-30: 계좌 행 누르기 [onOpenAccount](없으면 행을 누를 수 없음)를 더했다.
  /// 2026-10-31: 카드 행 누르기 [onOpenCard](없으면 카드 목록을 두지 않음), 계산 내역 열기 [onOpenCalculation]을 더했다(#163).
  const AccountsScreen({
    super.key,
    required this.snapshot,
    required this.calculation,
    this.writer,
    this.onOpenAccount,
    this.onOpenCard,
    this.onOpenCalculation,
    this.onRefresh,
  });

  final FinancialSnapshot snapshot;
  final HomeCalculation calculation;
  final AccountsWriter? writer;
  final ValueChanged<Account>? onOpenAccount;
  final ValueChanged<PaymentCard>? onOpenCard;
  final VoidCallback? onOpenCalculation;

  /// 2026-10-30: 아래로 당겨 새로고침(시안 R-5·R-6). 없으면 당겨도 새로고침하지 않는다.
  final PullRefresh? onRefresh;

  /// 계좌 [account]의 이름 바꾸기 시트를 열고, 저장되면 앱에 반영한 뒤 알림을 보인다.
  ///
  /// @created 2026-10-29
  /// @usedBy AccountsScreen.build
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  Future<void> _rename(BuildContext context, Account account) async {
    final w = writer;
    if (w == null) return;
    final messenger = ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar();
    final result = await showAccountRenameSheet(
      context,
      repository: w.repository,
      snapshot: snapshot,
      accountId: account.accountId,
      onSessionInvalid: w.onSessionInvalid,
      onSnapshot: w.onSnapshot,
    );
    if (result == null) return;
    w.onSnapshot(result.snapshot);
    messenger
      ?..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          key: const ValueKey('rename-saved'),
          content: KoText(result.reverted ? '원래 이름으로 되돌렸어요.' : '계좌 이름을 바꿨어요.'),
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

  /// 2026-10-29: 월급 정보 편집 화면을 연다. 저장하면 응답 Snapshot으로 앱을 다시 계산한다.
  void _editSalary(BuildContext context) {
    final w = writer;
    if (w == null) return;
    openSalaryEditor(
      context,
      snapshot: snapshot,
      repository: w.repository,
      onSessionInvalid: w.onSessionInvalid,
      onSnapshot: w.onSnapshot,
    );
  }

  /// 잔액 요약·버튼·금융사별 계좌 목록을 반환한다. 계산 포함 계좌가 있는 금융사를 먼저, 묶음 안에서는
  /// 포함 계좌를 먼저 두고 나머지는 데이터 순서를 따른다.
  ///
  /// @created 2026-10-29
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 목적 안내를 새로고침 실패 띠 위에 둠
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final accounts = snapshot.accounts ?? const <Account>[];
    final included = accounts.where((a) => a.included).length;
    final ready = calculation;
    final b = ready is HomeCalculationReady ? ready.result.b : null;
    final groups = [
      for (final i in snapshot.institutions)
        (
          name: i.name,
          accounts: [
            for (final included in [true, false])
              for (final a in accounts)
                if (a.institutionCode == i.code && a.included == included) a,
          ],
        ),
    ].where((g) => g.accounts.isNotEmpty);
    final ordered = [
      ...groups.where((g) => g.accounts.first.included),
      ...groups.where((g) => !g.accounts.first.included),
    ];
    final hasCards =
        onOpenCard != null && (snapshot.cards ?? const []).isNotEmpty;
    return SafeArea(
      bottom: false,
      child: PullRefreshScrollView(
        scrollKey: const ValueKey('accounts-list'),
        onRefresh: onRefresh,
        leading: const [
          SliverToBoxAdapter(
            child: TabPurpose(
              key: ValueKey('accounts-purpose'),
              icon: Icons.account_balance_outlined,
              title: '계산할 계좌 관리',
              description: '계산에 쓸 계좌를 바꾸고 연결 정보를 확인해요.',
            ),
          ),
        ],
        slivers: [
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(
              PayseSpace.screenHorizontal,
              PayseSpace.x4,
              PayseSpace.screenHorizontal,
              PayseSpace.x6,
            ),
            sliver: SliverList.list(
              children: [
                const TabScope('계산에 포함한 계좌 잔액'),
                // 2026-11-02: 잔액 라벨과 금액을 한 덩어리로 붙인다(목적 안내가 위에 생겨 거래 탭과의 줄 맞춤 높이는 쓰지 않음).
                Padding(
                  padding: const EdgeInsets.only(top: PayseSpace.x1),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: b == null
                        ? const KoText(
                            '확인할 수 없어요',
                            key: ValueKey('accounts-total-unknown'),
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: PayseColors.textSecondary,
                            ),
                          )
                        : FittedBox(
                            alignment: Alignment.centerLeft,
                            fit: BoxFit.scaleDown,
                            child: Text.rich(
                              key: const ValueKey('accounts-total'),
                              semanticsLabel: spokenKrw(b),
                              TextSpan(
                                text: formatKrwDigits(b),
                                children: const [
                                  TextSpan(
                                    text: '원',
                                    style: TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: 0,
                                    ),
                                  ),
                                ],
                              ),
                              style: const TextStyle(
                                fontSize: 24,
                                height: 32 / 24,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.48,
                                color: PayseColors.textPrimary,
                                fontFeatures: PayseTypography.tabular,
                              ),
                            ),
                          ),
                  ),
                ),
                KoText(
                  '계좌 $included개 · ${asOfLabel(snapshot.asOf)}',
                  key: const ValueKey('accounts-meta'),
                  style: PayseTypography.caption,
                ),
                const SizedBox(height: PayseSpace.x1),
                if (onOpenCalculation case final open? when b != null) ...[
                  TabLinkRow(
                    key: const ValueKey('accounts-open-calculation'),
                    label: '쓸 수 있는 돈 계산 내역',
                    onTap: open,
                  ),
                  const SizedBox(height: PayseSpace.x2),
                ],
                SizedBox(
                  height: PayseSize.touchMin,
                  child: OutlinedButton(
                    key: const ValueKey('accounts-change-selection'),
                    onPressed: switch (writer) {
                      final w? => () => openAccountSelection(
                        context,
                        snapshot,
                        w,
                      ),
                      null => null,
                    },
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
                    child: const KoText('계산할 계좌 바꾸기'),
                  ),
                ),
                const SizedBox(height: PayseSpace.x5),
                const Divider(height: 1, color: PayseColors.dividerSection),
                if (snapshot.settings?.salary case final salary?)
                  _SalaryRow(
                    text: salarySummary(snapshot, salary),
                    onTap: writer == null ? null : () => _editSalary(context),
                  ),
                for (final (i, g) in ordered.indexed) ...[
                  const SizedBox(height: PayseSpace.x5),
                  Padding(
                    padding: EdgeInsets.zero,
                    child: KoText(
                      g.name,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 22 / 15,
                        fontWeight: FontWeight.w700,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                  ),
                  for (final (j, a) in g.accounts.indexed)
                    _AccountRow(
                      key: ValueKey('account-row-${a.accountId}'),
                      snapshot: snapshot,
                      account: a,
                      divider:
                          j == g.accounts.length - 1 &&
                              (i < ordered.length - 1 || hasCards)
                          ? PayseColors.dividerSection
                          : PayseColors.dividerRow,
                      onRename: writer == null
                          ? null
                          : () => _rename(context, a),
                      onOpen: switch (onOpenAccount) {
                        final open? => () => open(a),
                        null => null,
                      },
                    ),
                ],
                if (onOpenCard case final open?
                    when (snapshot.cards ?? const []).isNotEmpty) ...[
                  const SizedBox(height: PayseSpace.x6),
                  const Padding(
                    padding: EdgeInsets.only(bottom: 2),
                    child: KoText(
                      '카드',
                      style: TextStyle(
                        fontSize: 15,
                        height: 22 / 15,
                        fontWeight: FontWeight.w700,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                  ),
                  for (final c in snapshot.cards!)
                    _CardRow(
                      key: ValueKey('card-row-${c.cardId}'),
                      snapshot: snapshot,
                      card: c,
                      onOpen: () => open(c),
                    ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 2026-10-29: 계좌 한 줄. 이름(별명이 있으면 별명)·월급 계좌·계산에서 제외 라벨 → 보조 줄(별명이면 원래 이름, 끝 4자리,
/// 모아둘 돈, 결제 카드) … 잔액 · 연필(48×48). 아래 선은 [divider](은행 끝이면 진한 선). 2026-10-30: 이름부터 '›'까지가
/// 한 버튼(계좌 거래 내역 열기)이고, 세로 구분선 뒤의 연필은 따로 누른다.
class _AccountRow extends StatelessWidget {
  /// 2026-10-29: Snapshot [snapshot]의 계좌 [account], 이름 바꾸기 [onRename], 거래 내역 열기 [onOpen]으로 만든다.
  const _AccountRow({
    super.key,
    required this.snapshot,
    required this.account,
    required this.divider,
    required this.onRename,
    required this.onOpen,
  });

  final FinancialSnapshot snapshot;
  final Account account;
  final Color divider;
  final VoidCallback? onRename;
  final VoidCallback? onOpen;

  /// 2026-10-29: 보조 줄 조각을 반환한다. 데이터로 확인되는 정보만 쓴다.
  List<String> _details() {
    final a = account;
    final reserves = [
      for (final r in snapshot.reserves ?? const <Reserve>[])
        if (r.accountId == a.accountId && r.cancelledAt == null) r,
    ];
    final cards = [
      for (final c in snapshot.cards ?? const <PaymentCard>[])
        if (c.withdrawalAccountId == a.accountId) c,
    ];
    return [
      '${a.nickname != null ? '${a.productName} ' : ''}····${lastFour(a.maskedNumber)}',
      if (reserves.length == 1) '남겨둘 돈 ${formatKrw(reserves.single.amountKrw)}',
      if (reserves.length > 1) '남겨둘 돈 ${reserves.length}건',
      if (cards.isNotEmpty) '연결 카드 ${cards.length}장',
    ];
  }

  /// 계좌 한 줄을 반환한다.
  ///
  /// @created 2026-10-29
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final a = account;
    final excluded = !a.included;
    // 2026-11-01: 계산 제외는 '계산에서 제외' 표시로만 구분하고 이름·잔액은 흐리게 하지 않는다(조회 가능한 계좌).
    const color = PayseColors.textPrimary;
    final name = a.nickname ?? a.productName;
    final balance = a.balanceKrw;
    final salary = snapshot.settings?.salary.salaryAccountId == a.accountId;
    final details = _details();
    return Container(
      constraints: const BoxConstraints(minHeight: 64),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: divider)),
      ),
      child: Row(
        children: [
          Expanded(
            child: InkWell(
              key: ValueKey('account-open-${a.accountId}'),
              onTap: onOpen,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: PayseSpace.x3),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: PayseSpace.x2,
                            runSpacing: PayseSpace.x1,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              KoText(
                                name,
                                style: TextStyle(
                                  fontSize: 15,
                                  height: 1.47,
                                  fontWeight: FontWeight.w600,
                                  color: color,
                                ),
                              ),
                              if (salary)
                                _Tag(
                                  '월급 계좌',
                                  key: ValueKey(
                                    'account-salary-${a.accountId}',
                                  ),
                                  background: PayseColors.moonYellowSoft,
                                  color: PayseColors.textPrimary,
                                ),
                              if (excluded)
                                _Tag(
                                  '계산에서 제외',
                                  key: ValueKey(
                                    'account-excluded-${a.accountId}',
                                  ),
                                  background: PayseColors.surfaceMuted,
                                  color: PayseColors.textSecondary,
                                ),
                            ],
                          ),
                          _Details(
                            key: ValueKey('account-detail-${a.accountId}'),
                            parts: details,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: PayseSpace.x3),
                    KoText(
                      balance == null ? '잔액 미확인' : formatKrw(balance),
                      semanticsLabel: balance == null
                          ? '잔액 미확인'
                          : spokenKrw(balance),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: balance == null
                            ? PayseColors.textSecondary
                            : color,
                        fontFeatures: PayseTypography.tabular,
                      ),
                    ),
                    if (onOpen != null) ...[
                      const SizedBox(width: PayseSpace.x2),
                      const Icon(
                        Icons.chevron_right,
                        size: 16,
                        color: PayseColors.textSecondary,
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Container(
            width: 1,
            height: 24,
            margin: const EdgeInsets.only(left: PayseSpace.x4, right: 4),
            color: PayseColors.border,
          ),
          IconButton(
            key: ValueKey('account-rename-${a.accountId}'),
            tooltip: '$name 이름 바꾸기',
            constraints: const BoxConstraints.tightFor(
              width: PayseSize.touchMin,
              height: PayseSize.touchMin,
            ),
            color: PayseColors.textSecondary,
            onPressed: onRename,
            icon: const Icon(Icons.edit_outlined, size: 20),
          ),
        ],
      ),
    );
  }
}

/// 2026-10-29: 계좌 보조 줄. 한 줄에 다 들어가면 ' · '로 이어 한 줄로 쓴다. 2026-10-30: 넘치면 의미 단위(계좌 번호 /
/// 모아둘 돈 / 카드 결제)마다 줄을 바꾼다.
class _Details extends StatelessWidget {
  /// 2026-10-29: 조각 [parts]로 만든다. 첫 조각은 계좌 번호다.
  const _Details({super.key, required this.parts});

  final List<String> parts;

  /// 보조 줄을 반환한다.
  ///
  /// @created 2026-10-29
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final style = DefaultTextStyle.of(context).style
        .merge(PayseTypography.caption);
    return LayoutBuilder(
      builder: (context, constraints) {
        final full = parts.join(' · ');
        final painter = TextPainter(
          text: TextSpan(text: full, style: style),
          textScaler: MediaQuery.textScalerOf(context),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout(maxWidth: constraints.maxWidth);
        final fits = !painter.didExceedMaxLines;
        painter.dispose();
        if (fits || parts.length == 1) {
          return KoText(full, style: PayseTypography.caption);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (final p in parts) KoText(p, style: PayseTypography.caption),
          ],
        );
      },
    );
  }
}

/// 2026-10-31: 카드 한 줄. 카드 이름 → 보조 줄('····끝 4자리 · 출금 계좌 이름' 또는 '출금 계좌 미확인') … '›'. 누르면 카드별
/// 조회를 연다. 카드 사용액을 잔액으로 보이지 않는다.
class _CardRow extends StatelessWidget {
  /// 2026-10-31: [snapshot]의 카드 [card]와 누르기 [onOpen]으로 만든다.
  const _CardRow({
    super.key,
    required this.snapshot,
    required this.card,
    required this.onOpen,
  });

  final FinancialSnapshot snapshot;
  final PaymentCard card;
  final VoidCallback onOpen;

  /// 카드 줄을 반환한다.
  ///
  /// @created 2026-10-31
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final id = card.withdrawalAccountId;
    final withdrawal = card.withdrawalAccountRestricted || id == null
        ? null
        : accountById(snapshot, id);
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onOpen,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(vertical: PayseSpace.x3),
          decoration: const BoxDecoration(
            border: Border(bottom: BorderSide(color: PayseColors.dividerRow)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KoText(
                      card.productName,
                      style: const TextStyle(
                        fontSize: 15,
                        height: 22 / 15,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                    KoText(
                      [
                        '카드 ····${lastFour(card.maskedNumber)}',
                        withdrawal == null
                            ? '출금 계좌 미확인'
                            : '출금 계좌 ${institutionName(snapshot, withdrawal.institutionCode)} '
                                  '····${lastFour(withdrawal.maskedNumber)}',
                      ].join(' · '),
                      style: PayseTypography.caption,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: PayseSpace.x2),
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

/// 2026-10-29: 계좌 목록 위 '월급 정보' 줄. 누르면 월급 정보 편집 화면을 연다. 위아래 여백은 24dp로 같고, 아래는 은행 묶음과
/// 나누는 진한 선이다.
class _SalaryRow extends StatelessWidget {
  /// 2026-10-29: 설명 [text]와 누르기 [onTap]으로 만든다.
  const _SalaryRow({required this.text, required this.onTap});

  final String text;
  final VoidCallback? onTap;

  /// 월급 정보 줄을 반환한다.
  ///
  /// @created 2026-10-29
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      child: InkWell(
        key: const ValueKey('accounts-salary'),
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(vertical: PayseSpace.x4),
          decoration: const BoxDecoration(
            border: Border(
              bottom: BorderSide(color: PayseColors.dividerSection),
            ),
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const KoText(
                      '월급 정보',
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.47,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                    KoText(text, style: PayseTypography.caption),
                  ],
                ),
              ),
              const SizedBox(width: PayseSpace.x2),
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

/// 2026-10-29: 계좌 줄에 붙는 상태 라벨(높이 22·좌우 8·반경 8, 13/500). 글자 폭만큼만 차지한다.
class _Tag extends StatelessWidget {
  /// 2026-10-29: 글자 [text], 바탕 [background], 글자색 [color]로 만든다.
  const _Tag(
    this.text, {
    super.key,
    required this.background,
    required this.color,
  });

  final String text;
  final Color background;
  final Color color;

  /// 라벨을 반환한다.
  ///
  /// @created 2026-10-29
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: const BoxConstraints(minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: PayseSpace.x2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(PayseRadius.sm),
      ),
      child: Align(
        widthFactor: 1,
        child: KoText(
          text,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w500,
            color: color,
          ),
        ),
      ),
    );
  }
}

/// 2026-10-29: 계좌 탭에서 여는 '계산에 포함할 계좌 바꾸기'(01-1 재사용). 현재 계산 포함 계좌가 고른 상태로 시작한다.
/// 저장하면 응답 Snapshot을, 바꾸지 않고 누르거나 나가면 null을 돌려준다. 바꾼 상태로 나가려 하면 한 번 묻는다.
class AccountSelectionPage extends StatefulWidget {
  /// 2026-10-29: 시작 Snapshot [snapshot]과 저장 연결 [writer]로 만든다.
  const AccountSelectionPage({
    super.key,
    required this.snapshot,
    required this.writer,
  });

  final FinancialSnapshot snapshot;
  final AccountsWriter writer;

  /// 2026-10-29: 선택 상태 객체를 반환한다.
  @override
  State<AccountSelectionPage> createState() => _AccountSelectionPageState();
}

/// 2026-10-29: 01-1 흐름 상태를 이 화면 동안만 가진다.
class _AccountSelectionPageState extends State<AccountSelectionPage> {
  late final ConnectionFlowController _c = ConnectionFlowController(
    repository: widget.writer.repository,
    snapshot: widget.snapshot,
    policy: widget.writer.policy,
    onSessionInvalid: widget.writer.onSessionInvalid,
  );

  /// 2026-10-29: 흐름 상태를 폐기한다.
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  /// 2026-10-29: 나간다. 저장 중이면 막고, 선택을 바꿨으면 확인 창을 띄워 '저장 안 하고 나가기'를 고를 때만 나간다.
  Future<void> _leave() async {
    if (_c.selectionSave is SaveInProgress) return;
    if (_c.selectionChanged) {
      final stay = await showConfirmDialog(
        context,
        key: const ValueKey('selection-leave-dialog'),
        title: '저장하지 않은 변경이 있어요',
        body: '나가면 바꾼 계좌 선택이 저장되지 않아요.',
        secondaryLabel: '저장 안 하고 나가기',
        secondaryKey: const ValueKey('selection-leave'),
        primaryLabel: '계속 고르기',
        primaryKey: const ValueKey('selection-keep'),
      );
      if (stay != false || !mounted) return;
    }
    Navigator.of(context).pop();
  }

  /// 2026-10-29: 01-1 화면을 반환한다. 시스템 뒤로 가기도 [_leave]로 보낸다.
  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
      },
      child: AccountSelectScreen(
        controller: _c,
        onBack: _leave,
        onUnchanged: () => Navigator.of(context).pop(),
        onSaved: () => Navigator.of(context).pop(_c.snapshot),
      ),
    );
  }
}

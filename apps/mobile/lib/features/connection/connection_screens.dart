import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:payse_calculation/payse_calculation.dart' as calc;

import '../../data/financial_snapshot.dart';
import '../../shared/design/amount_format.dart';
import '../../shared/design/confirm_dialog.dart';
import '../../shared/design/institution_mark.dart';
import '../../shared/design/ko_text.dart';
import '../../shared/design/notice_band.dart';
import '../../shared/design/payse_tokens.dart';
import '../../shared/design/primary_button.dart';
import '../../shared/design/secondary_button.dart';
import '../../shared/design/selection_controls.dart';
import '../../shared/design/status_notice.dart';
import '../../shared/design/underlined_text.dart';
import '../overview/finance_line_icon.dart';
import '../overview/home_calculation.dart';
import '../overview/home_screen.dart' show insufficientMessage;
import 'connection_flow_controller.dart';
import 'connection_illustration.dart';
import 'connection_page.dart';
import 'connection_review.dart';

/// 2026-10-22: 기관 종류 문자열을 표시 종류로 바꾼다. 은행이 아니면 카드사로 그린다.
InstitutionKind _kindOf(Institution i) =>
    i.kind == 'bank' ? InstitutionKind.bank : InstitutionKind.card;

/// 2026-10-22: 기관 보유 개수 문장("계좌 2개"·"카드 1장").
String _holdings(Institution i) =>
    i.kind == 'bank' ? '계좌 ${i.accountCount}개' : '카드 ${i.cardCount}장';

/// 2026-10-22: 화면 여백 안에 [children]을 세로로 쌓은 스크롤 목록.
Widget _paddedList(List<Widget> children) => ListView(
  padding: const EdgeInsets.symmetric(horizontal: PayseSpace.screenHorizontal),
  children: children,
);

/// 2026-10-23: 12-1 진입 로딩 단계. 은행 → 카드사 → 다 찾음 순서로 흐름이 넘긴다.
enum EntryLoadingPhase { banks, cards, done }

/// 2026-10-22: 12-1 진입 전 로딩(2~3초). 다음 화면으로 넘기는 시점은 흐름이 정한다.
/// 2026-10-23: 시안 A·B. 통장·카드 그림과 은행 → 카드사 단계를 보이고, 다 찾으면 찾은 수를 보인다.
/// 개수는 시작 Snapshot의 기관 목록에서 센 값이며 단계 전환 속도만 연출이다.
class InstitutionEntryLoadingScreen extends StatelessWidget {
  /// 2026-10-23: 현재 단계 [phase], 은행 수 [bankCount], 카드사 수 [cardCount], 사용자 이름 [userName](없으면 이름 없이),
  /// 다 찾은 뒤 '다음'을 누르면 부를 [onNext]로 만든다. 자동으로 넘어가지 않는다.
  const InstitutionEntryLoadingScreen({
    super.key,
    required this.phase,
    required this.bankCount,
    required this.cardCount,
    required this.onNext,
    this.userName,
  });

  final ValueListenable<EntryLoadingPhase> phase;
  final int bankCount;
  final int cardCount;
  final VoidCallback onNext;
  final String? userName;

  /// 단계에 맞는 제목·그림·단계 목록과, 다 찾으면 아래에서 올라오는 '다음' 버튼을 반환한다.
  /// 기기의 움직임 줄이기 설정이 켜져 있으면 버튼이 바로 나타난다.
  ///
  /// @created 2026-10-23
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 문구를 UX 라이팅 기준(docs/ux-writing.md)에 맞춤
  @override
  Widget build(BuildContext context) {
    final motion = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 320);
    return ValueListenableBuilder<EntryLoadingPhase>(
      valueListenable: phase,
      builder: (context, current, _) {
        final done = current == EntryLoadingPhase.done;
        final who = userName == null ? '' : '$userName님이 ';
        return ConnectionPage(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ConnectionHeading(
                done
                    ? '연결할 수 있는 금융사\n${bankCount + cardCount}곳을 찾았어요'
                    : '$who연결할 수 있는\n금융사를 찾고 있어요',
                subtitle: done
                    ? '이제 불러올 금융사를 골라 주세요.'
                    : '은행과 카드사 목록을 차례로 확인하고 있어요.',
              ),
              Expanded(
                child: Center(
                  child: ConnectionIllustration(
                    state: done
                        ? ConnectionIllustrationState.found
                        : ConnectionIllustrationState.searching,
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  PayseSpace.screenHorizontal,
                  0,
                  PayseSpace.screenHorizontal,
                  40,
                ),
                child: Column(
                  children: [
                    _EntryStep(
                      key: const ValueKey('entry-step-banks'),
                      kind: InstitutionKind.bank,
                      title: '은행',
                      count: bankCount,
                      unit: '곳',
                      finished: current != EntryLoadingPhase.banks,
                    ),
                    _EntryStep(
                      key: const ValueKey('entry-step-cards'),
                      kind: InstitutionKind.card,
                      title: '카드사',
                      count: cardCount,
                      unit: '곳',
                      finished: done,
                      waiting: current == EntryLoadingPhase.banks,
                    ),
                  ],
                ),
              ),
            ],
          ),
          bottom: IgnorePointer(
            ignoring: !done,
            child: ExcludeSemantics(
              excluding: !done,
              child: AnimatedSlide(
                offset: done ? Offset.zero : const Offset(0, 1),
                duration: motion,
                curve: Curves.easeOutCubic,
                child: AnimatedOpacity(
                  opacity: done ? 1 : 0,
                  duration: motion,
                  child: PrimaryButton(
                    key: const ValueKey('entry-next'),
                    label: '다음',
                    onPressed: onNext,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 2026-10-23: 진입 로딩 단계 한 줄. 찾는 중·기다리는 중·완료를 글자로도 구분한다.
class _EntryStep extends StatelessWidget {
  /// 2026-10-23: 금융사 종류 [kind], 이름 [title], 찾은 수 [count]와 단위 [unit], 완료 여부 [finished],
  /// 아직 시작 전인지 [waiting]으로 만든다.
  const _EntryStep({
    super.key,
    required this.kind,
    required this.title,
    required this.count,
    required this.unit,
    required this.finished,
    this.waiting = false,
  });

  final InstitutionKind kind;
  final String title;
  final int count;
  final String unit;
  final bool finished;
  final bool waiting;

  /// 표시·이름·진행 설명·상태를 반환한다.
  ///
  /// @created 2026-10-23
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    const statusStyle = TextStyle(
      fontSize: 13,
      height: 18 / 13,
      color: PayseColors.textSecondary,
    );
    final detail = finished
        ? '$count$unit 찾았어요'
        : waiting
        ? '곧 확인해요'
        : '목록을 확인하고 있어요';
    final Widget trailing = finished
        ? const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox.square(
                dimension: 20,
                child: FittedBox(child: SelectionCheckMark(selected: true)),
              ),
              SizedBox(width: 6),
              KoText('완료', style: statusStyle),
            ],
          )
        : waiting
        ? const KoText('기다리는 중', style: statusStyle)
        : const Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2.5,
                  color: PayseColors.charcoal,
                  backgroundColor: PayseColors.surfaceMuted,
                ),
              ),
              SizedBox(width: 6),
              KoText('찾는 중', style: statusStyle),
            ],
          );
    return MergeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: PayseColors.dividerRow)),
        ),
        child: Row(
          children: [
            ConnectionGroupMark(card: kind == InstitutionKind.card),
            const SizedBox(width: PayseSpace.x3),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  KoText(
                    title,
                    style: PayseTypography.ledgerName.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  KoText(detail, style: PayseTypography.caption),
                ],
              ),
            ),
            trailing,
          ],
        ),
      ),
    );
  }
}

/// 2026-10-22: 12-1 금융사 고르기. 기본 모두 해제, 은행 1곳 이상이어야 다음 활성.
/// 카드사만 고른 동안에만 버튼 위 경고를 보인다(처음에는 보이지 않음).
/// 2026-10-27: 은행·카드사 묶음 제목 오른쪽에 '모두 선택'/'모두 해제'를 둔다. 버튼 위 안내는 부제와 겹쳐 두지 않는다.
class InstitutionSelectScreen extends StatelessWidget {
  /// 2026-10-22: 흐름 상태 [controller]와 다음 [onNext]로 만든다.
  /// 2026-10-23: [devEntry]는 개발 빌드에서만 목록 끝에 붙는 개발 설정 진입이며 릴리스에서는 null이다.
  const InstitutionSelectScreen({
    super.key,
    required this.controller,
    required this.onNext,
    this.devEntry,
  });

  final ConnectionFlowController controller;
  final VoidCallback onNext;
  final Widget? devEntry;

  /// 은행·카드사 묶음 목록과 다음 버튼을 반환한다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 문구를 UX 라이팅 기준(docs/ux-writing.md)에 맞춤
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final banks = [
          for (final i in controller.institutions)
            if (i.kind == 'bank') i,
        ];
        final cards = [
          for (final i in controller.institutions)
            if (i.kind != 'bank') i,
        ];
        Widget row(Institution i) => SelectionListRow(
          key: ValueKey('institution-${i.code}'),
          leading: InstitutionMark(code: i.code, kind: _kindOf(i)),
          title: i.name,
          subtitle: _holdings(i),
          selected: controller.isChosen(i.code),
          onChanged: (_) => controller.toggleChosen(i.code),
        );
        return ConnectionPage(
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ConnectionHeading(
                '어느 금융사의 정보를\n불러올까요?',
                subtitle: '계좌를 불러올 은행을 1곳 이상 골라 주세요.',
              ),
              Expanded(
                child: _paddedList([
                  if (banks.isNotEmpty) ...[
                    _groupHeader(
                      key: const ValueKey('group-banks'),
                      title: '은행',
                      unit: '곳',
                      codes: [for (final i in banks) i.code],
                    ),
                    ...banks.map(row),
                  ],
                  if (cards.isNotEmpty) ...[
                    _groupHeader(
                      key: const ValueKey('group-cards'),
                      title: '카드사',
                      unit: '곳',
                      codes: [for (final i in cards) i.code],
                    ),
                    ...cards.map(row),
                  ],
                  const SizedBox(height: PayseSpace.x6),
                  ?devEntry,
                ]),
              ),
            ],
          ),
          bottom: PrimaryButton(
            label: '다음',
            onPressed: controller.hasChosenBank ? onNext : null,
          ),
        );
      },
    );
  }

  /// 2026-10-27: 금융사 묶음 머리. 묶음 [codes]가 모두 골라졌으면 '모두 해제', 아니면 '모두 선택'이다.
  Widget _groupHeader({
    required Key key,
    required String title,
    required String unit,
    required List<String> codes,
  }) {
    final picked = codes.where(controller.isChosen).length;
    final all = picked == codes.length;
    return SelectAllHeader(
      key: key,
      title: title,
      picked: picked,
      unit: unit,
      allSelected: all,
      onPressed: () => controller.setChosen(codes, selected: !all),
    );
  }
}

/// 2026-10-27: 12-1·01-1 묶음 머리. 이름(선택이 있으면 '· N곳 선택') … 오른쪽 한 자리에 '모두 선택'/'모두 해제'.
/// '모두'는 이 묶음의 항목에만 적용한다.
class SelectAllHeader extends StatelessWidget {
  /// 2026-10-27: 이름 [title], 고른 수 [picked]와 단위 [unit], 묶음 전체 선택 여부 [allSelected], 누름 [onPressed]로 만든다.
  const SelectAllHeader({
    super.key,
    required this.title,
    required this.picked,
    required this.unit,
    required this.allSelected,
    required this.onPressed,
  });

  final String title;
  final int picked;
  final String unit;
  final bool allSelected;
  final VoidCallback? onPressed;

  /// 묶음 머리를 반환한다.
  ///
  /// @created 2026-10-27
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText와 keepKoreanWords로 글자를 그림
  /// @modified 2026-12-02 - 의미 라벨에는 줄바꿈 방지 문자 없는 원문을 넘김(F11)
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: PayseSpace.x5),
      child: Row(
        children: [
          Expanded(
            child: Semantics(
              header: true,
              child: Text.rich(
                TextSpan(
                  text: keepKoreanWords(title),
                  children: [
                    if (picked > 0)
                      TextSpan(
                        text: ' · $picked$unit 선택',
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                  ],
                ),
                semanticsLabel: picked > 0 ? '$title · $picked$unit 선택' : title,
                style: PayseTypography.sectionTitle,
              ),
            ),
          ),
          TextButton(
            onPressed: onPressed,
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 44),
              padding: const EdgeInsets.symmetric(horizontal: PayseSpace.x2),
              foregroundColor: PayseColors.textPrimary,
              textStyle: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            child: KoText(allSelected ? '모두 해제' : '모두 선택'),
          ),
        ],
      ),
    );
  }
}

/// 2026-10-22: 12-2 동의. 기본 모두 해제, 은행 1곳 이상 동의해야 진행. 동의는 흐름 메모리에만 둔다.
class ConsentScreen extends StatelessWidget {
  /// 2026-10-22: 흐름 상태 [controller], 뒤로 [onBack], 동의 내용 보기 [onViewItems], 다음 [onNext]로 만든다.
  const ConsentScreen({
    super.key,
    required this.controller,
    required this.onBack,
    required this.onViewItems,
    required this.onNext,
  });

  final ConnectionFlowController controller;
  final VoidCallback onBack;
  final ValueChanged<Institution> onViewItems;
  final VoidCallback onNext;

  static const String bankItems = '계좌 이름·잔액·최근 1년 거래 내역';
  static const String cardItems = '카드 이름·사용 내역·청구서·결제 계좌';

  /// 2026-10-22: 모두 동의 줄, 기관별 동의 줄, 진행 버튼을 반환한다.
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final chosen = controller.chosenInstitutions;
        final banks = [
          for (final i in chosen)
            if (i.kind == 'bank') i,
        ];
        final cards = [
          for (final i in chosen)
            if (i.kind != 'bank') i,
        ];
        Widget row(Institution i) => SelectionCheckRow(
          key: ValueKey('consent-${i.code}'),
          label: i.name,
          selected: controller.isConsented(i.code),
          onChanged: (_) => controller.toggleConsent(i.code),
          linkLabel: '보기',
          onLink: () => onViewItems(i),
        );
        return ConnectionPage(
          onBack: onBack,
          body: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const ConnectionHeading(
                '고른 금융사의 정보를\n불러와도 될까요?',
                subtitle: '동의한 금융사의 정보만 불러와요.',
              ),
              Expanded(
                child: _paddedList([
                  const SizedBox(height: PayseSpace.x4),
                  SelectionCheckRow(
                    key: const ValueKey('consent-all'),
                    label: '모두 동의',
                    emphasis: true,
                    selected: controller.allConsented,
                    onChanged: controller.setAllConsent,
                  ),
                  const Divider(color: PayseColors.dividerSection, height: 13),
                  if (banks.isNotEmpty) ...[
                    const ConnectionSection('은행', caption: bankItems),
                    ...banks.map(row),
                  ],
                  if (cards.isNotEmpty) ...[
                    const ConnectionSection('카드사', caption: cardItems),
                    ...cards.map(row),
                  ],
                  const SizedBox(height: PayseSpace.x6),
                ]),
              ),
            ],
          ),
          bottomNotice: controller.consentedCardOnly
              ? const StatusNotice.attached(
                  kind: StatusNoticeKind.warning,
                  title: '은행 1곳 이상 동의해야 계좌를 불러올 수 있어요.',
                )
              : null,
          bottom: PrimaryButton(
            label: '동의하고 불러오기',
            onPressed: controller.hasConsentedBank ? onNext : null,
          ),
        );
      },
    );
  }
}

/// 2026-10-22: 12-2 '보기'. 그 기관에서 불러오는 정보 항목을 보인다. 문안은 확정 전이다.
class ConsentItemsScreen extends StatelessWidget {
  /// 2026-10-22: 기관 [institution]으로 만든다.
  const ConsentItemsScreen({super.key, required this.institution});

  final Institution institution;

  /// 2026-10-22: 기관 이름과 불러오는 항목을 반환한다.
  @override
  Widget build(BuildContext context) {
    return ConnectionPage(
      onBack: () => Navigator.of(context).pop(),
      body: ConnectionHeading(
        '${institution.name}에서 불러오는 정보',
        subtitle: institution.kind == 'bank'
            ? ConsentScreen.bankItems
            : ConsentScreen.cardItems,
      ),
    );
  }
}

/// 2026-10-22: 12-3 불러오기. 표시 연출이 끝나고 최종 목록 저장(POST)이 성공한 뒤에만 다음으로 간다.
class InstitutionLoadingScreen extends StatelessWidget {
  /// 2026-10-22: 흐름 상태 [controller], 뒤로 [onBack], 저장 성공 뒤 [onSaved],
  /// 거절된 저장 뒤 다시 고르기 [onRestart]로 만든다.
  const InstitutionLoadingScreen({
    super.key,
    required this.controller,
    required this.onBack,
    required this.onSaved,
    required this.onRestart,
  });

  final ConnectionFlowController controller;
  final VoidCallback onBack;
  final VoidCallback onSaved;
  final VoidCallback onRestart;

  /// 2026-10-22: 저장을 요청하고 성공하면 다음 화면으로 넘긴다.
  Future<void> _save() async {
    if (await controller.saveLinks()) onSaved();
  }

  /// 진행 상태에 맞는 제목·목록·안내·버튼을 반환한다. 진행 중에는 뒤로 갈 수 없다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 불러오기가 끝나면 첫 실패 행이 보이도록 목록을 스크롤함
  /// @modified 2026-12-01 - 문구를 UX 라이팅 기준(docs/ux-writing.md)에 맞춤
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final rows = controller.loadingInstitutions;
        final failed = controller.failedInstitutions;
        final busy = controller.loadInProgress;
        final save = controller.linkSave;
        final saving = save is SaveInProgress;
        final doneCount = rows
            .where(
              (i) =>
                  controller.loadStatusOf(i.code) == InstitutionLoadStatus.done,
            )
            .length;
        final title = busy
            ? '금융사 정보를\n불러오고 있어요'
            : failed.isEmpty
            ? '금융사 정보를\n다 불러왔어요'
            : '${failed.length}곳의 정보를\n불러오지 못했어요';
        final current = rows
            .where(
              (i) =>
                  controller.loadStatusOf(i.code) ==
                  InstitutionLoadStatus.loading,
            )
            .firstOrNull;
        final subtitle = busy
            ? current == null
                  ? '곧 불러올게요.'
                  : '${current.name} 정보를 불러오는 중이에요.'
            : failed.isEmpty
            ? null
            : '다시 시도하거나, 빼고 계속할 수 있어요.';
        return PopScope(
          canPop: !busy && !saving,
          child: ConnectionPage(
            onBack: busy || saving ? null : onBack,
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ConnectionHeading(title, subtitle: subtitle),
                _LoadProgress(done: doneCount, total: rows.length),
                if (save is SaveFailed) ...[
                  const SizedBox(height: PayseSpace.x5),
                  _saveFailureNotice(save.failure, '연결', controller),
                ],
                Expanded(
                  child: _paddedList([
                    const SizedBox(height: PayseSpace.x2),
                    for (final i in rows)
                      _RevealWhenFailed(
                        reveal: !busy && i == failed.firstOrNull,
                        child: _LoadRow(controller, i),
                      ),
                  ]),
                ),
              ],
            ),
            bottomNotice: !busy && failed.isNotEmpty && !controller.finalHasBank
                ? const StatusNotice.attached(
                    kind: StatusNoticeKind.warning,
                    title: '계산할 은행 계좌가 없어요. 은행을 다시 시도해 주세요.',
                  )
                : null,
            bottom: _button(busy, saving, failed, save),
          ),
        );
      },
    );
  }

  /// 2026-10-22: 상태에 맞는 아래 버튼을 반환한다.
  Widget _button(
    bool busy,
    bool saving,
    List<Institution> failed,
    ConnectionSaveState save,
  ) {
    if (busy) return const PrimaryButton(label: '불러오는 중이에요', onPressed: null);
    if (saving) return const PrimaryButton(label: '저장하고 있어요', onPressed: null);
    if (save case SaveFailed(:final failure)) {
      return switch (failure) {
        ConnectionSaveFailure.retryable => PrimaryButton(
          label: '다시 시도',
          onPressed: _save,
        ),
        ConnectionSaveFailure.outdated => _reloadButton(controller),
        ConnectionSaveFailure.rejected => PrimaryButton(
          label: '금융사 다시 고르기',
          onPressed: onRestart,
        ),
      };
    }
    final label = failed.isEmpty
        ? '계속하기'
        : failed.length == 1
        ? '${failed.single.name} 제외하고 계속하기'
        : '${failed.length}곳 제외하고 계속하기';
    return PrimaryButton(
      label: label,
      onPressed: controller.finalHasBank ? _save : null,
    );
  }
}

/// 2026-10-23: 12-3 진행률(시안 E). 완료 기관 수 ÷ 전체 기관 수만 쓰며 기관 사이 중간값을 꾸며 내지 않는다.
class _LoadProgress extends StatelessWidget {
  /// 2026-10-23: 완료 기관 수 [done]과 전체 기관 수 [total]로 만든다.
  const _LoadProgress({required this.done, required this.total});

  final int done;
  final int total;

  /// 백분율·완료 수·진행 막대를 반환한다.
  ///
  /// @created 2026-10-23
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final ratio = total == 0 ? 0.0 : done / total;
    return Padding(
      key: const ValueKey('load-progress'),
      padding: const EdgeInsets.fromLTRB(
        PayseSpace.screenHorizontal,
        PayseSpace.x6,
        PayseSpace.screenHorizontal,
        PayseSpace.x2,
      ),
      child: Semantics(
        label: '$total곳 중 $done곳 완료',
        excludeSemantics: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.baseline,
              textBaseline: TextBaseline.alphabetic,
              children: [
                KoText(
                  '${(ratio * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 28,
                    height: 34 / 28,
                    fontWeight: FontWeight.w700,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: PayseColors.textPrimary,
                  ),
                ),
                const Spacer(),
                KoText(
                  '$total곳 중 $done곳 완료',
                  style: const TextStyle(
                    fontSize: 13,
                    height: 18 / 13,
                    color: PayseColors.textSecondary,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: SizedBox(
                height: 6,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    const ColoredBox(color: PayseColors.surfaceMuted),
                    FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: ratio,
                      child: const ColoredBox(color: PayseColors.charcoal),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 12-3 불러오기가 끝나 첫 실패 행이 정해지면 그 행이 보이도록 목록을 한 번 스크롤한다.
/// 금융사가 많아 실패 행이 하단 버튼 아래에 있으면 사용자가 직접 찾아 내려가야 했다.
///
/// @created 2026-12-01
/// @usedBy InstitutionLoadingScreen.build
class _RevealWhenFailed extends StatefulWidget {
  /// 이 행을 보여야 하는지 [reveal]과 행 [child]로 만든다.
  ///
  /// @created 2026-12-01
  /// @usedBy InstitutionLoadingScreen.build
  const _RevealWhenFailed({required this.reveal, required this.child});

  final bool reveal;
  final Widget child;

  @override
  State<_RevealWhenFailed> createState() => _RevealWhenFailedState();
}

/// [_RevealWhenFailed]의 스크롤 시점을 다룬다.
///
/// @created 2026-12-01
/// @usedBy _RevealWhenFailed.createState
class _RevealWhenFailedState extends State<_RevealWhenFailed> {
  /// 보여야 하는 상태로 바뀐 순간에만 다음 프레임에 행을 화면 안으로 스크롤한다.
  ///
  /// @created 2026-12-01
  /// @usedBy Flutter State
  @override
  void didUpdateWidget(_RevealWhenFailed oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.reveal && !oldWidget.reveal) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _reveal());
    }
  }

  /// 행이 목록에 다 보이도록 스크롤한다. 움직임 줄이기 설정이면 바로 옮긴다.
  ///
  /// @created 2026-12-01
  /// @usedBy _RevealWhenFailedState.didUpdateWidget
  void _reveal() {
    if (!mounted) {
      return;
    }
    final still = MediaQuery.disableAnimationsOf(context);
    Scrollable.ensureVisible(
      context,
      alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      duration: still ? Duration.zero : const Duration(milliseconds: 300),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// 2026-10-22: 12-3 기관 한 줄. 완료·불러오는 중·기다리는 중·실패(다시 시도)를 글자로도 구분한다.
class _LoadRow extends StatelessWidget {
  /// 2026-10-22: 흐름 상태 [controller]와 기관 [institution]으로 만든다.
  const _LoadRow(this.controller, this.institution);

  final ConnectionFlowController controller;
  final Institution institution;

  /// 기관 표시·이름·상태를 반환한다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-10-23 - 연결 저장 중에는 실패 행의 다시 시도 대신 '제외'를 보인다.
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final status = controller.loadStatusOf(institution.code);
    final failed = status == InstitutionLoadStatus.failed;
    final saving = controller.linkSave is SaveInProgress;
    const statusStyle = TextStyle(
      fontSize: 13,
      height: 18 / 13,
      color: PayseColors.textSecondary,
    );
    final trailing = switch (status) {
      InstitutionLoadStatus.done => const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox.square(
            dimension: 20,
            child: FittedBox(child: SelectionCheckMark(selected: true)),
          ),
          SizedBox(width: 6),
          KoText('완료', style: statusStyle),
        ],
      ),
      InstitutionLoadStatus.loading => const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2.5,
              color: PayseColors.charcoal,
              backgroundColor: PayseColors.surfaceMuted,
            ),
          ),
          SizedBox(width: 6),
          KoText('불러오는 중', style: statusStyle),
        ],
      ),
      InstitutionLoadStatus.waiting => const KoText(
        '기다리는 중',
        style: statusStyle,
      ),
      InstitutionLoadStatus.failed when saving => const KoText(
        '제외',
        style: statusStyle,
      ),
      InstitutionLoadStatus.failed => SecondaryButton(
        key: ValueKey('retry-${institution.code}'),
        label: '다시 시도',
        onPressed: () => controller.retry(institution.code),
      ),
    };
    return Container(
      key: ValueKey('load-${institution.code}'),
      constraints: const BoxConstraints(minHeight: 64),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: PayseColors.dividerRow)),
      ),
      child: Row(
        children: [
          InstitutionMark(code: institution.code, kind: _kindOf(institution)),
          const SizedBox(width: PayseSpace.x3),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                KoText(
                  institution.name,
                  style: PayseTypography.ledgerName.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                KoText(
                  failed ? '불러오지 못했어요' : _holdings(institution),
                  style: PayseTypography.caption.copyWith(
                    color: failed ? PayseColors.error : null,
                  ),
                ),
              ],
            ),
          ),
          trailing,
        ],
      ),
    );
  }
}

/// 저장 실패 종류별 띠형 안내. [what]은 저장 대상 이름("연결"·"계좌 선택")이다.
///
/// @created 2026-10-22
/// @usedBy InstitutionLoadingScreen.build, AccountSelectScreen.build
/// @modified 2026-10-23 - 버전 충돌 뒤 다시 읽기에 실패했으면 [controller]의 상태로 그 사실을 알린다.
/// @modified 2026-12-01 - 문구를 UX 라이팅 기준(docs/ux-writing.md)에 맞춤
Widget _saveFailureNotice(
  ConnectionSaveFailure failure,
  String what,
  ConnectionFlowController controller,
) => switch (failure) {
  ConnectionSaveFailure.retryable => StatusNotice(
    kind: StatusNoticeKind.saveFailed,
    title: '$what을 저장하지 못했어요',
    message: '인터넷 연결을 확인한 뒤 다시 시도해 주세요. 고른 내용은 그대로 남아 있어요.',
  ),
  ConnectionSaveFailure.outdated
      when controller.reloadStatus == ReloadStatus.failed =>
    const StatusNotice(
      kind: StatusNoticeKind.versionConflict,
      title: '최신 정보를 불러오지 못했어요',
      message: '인터넷 연결을 확인한 뒤 다시 불러와 주세요. 고른 내용은 그대로 남아 있어요.',
    ),
  ConnectionSaveFailure.outdated => const StatusNotice(
    kind: StatusNoticeKind.versionConflict,
    title: '저장 전에 정보가 바뀌었어요',
    message: '최신 정보를 다시 불러온 뒤 계속해 주세요.',
  ),
  ConnectionSaveFailure.rejected => StatusNotice(
    kind: StatusNoticeKind.saveFailed,
    title: '$what을 저장할 수 없어요',
    message: '고른 내용을 다시 확인해 주세요.',
  ),
};

/// 2026-10-23: 버전 충돌 뒤 아래 버튼. [controller]가 다시 읽는 중이면 누를 수 없게 보인다.
Widget _reloadButton(ConnectionFlowController controller) =>
    controller.reloadStatus == ReloadStatus.loading
    ? const PrimaryButton(label: '불러오고 있어요', onPressed: null)
    : PrimaryButton(label: '다시 불러오기', onPressed: controller.reload);

/// 2026-10-22: 01-1 계좌 고르기. 입출금 기본 선택, 예금·적금 기본 해제. 0개면 진행 불가.
/// 모아둘 돈이 있는 계좌를 해제할 때마다 09-10 안내를 보인다.
/// 2026-10-27: 처음에는 모두 미선택이고 묶음별 '모두 선택'/'모두 해제'를 둔다. 모아둘 돈이 있는 계좌를 묶음으로
/// 해제하면 확인 창을 한 번만 띄운다. 선택하지 않아도 금융사 연결은 유지된다.
class AccountSelectScreen extends StatelessWidget {
  /// 2026-10-22: 흐름 상태 [controller], 뒤로 [onBack], 저장 성공 뒤 [onSaved]로 만든다.
  /// 2026-10-23: [devEntry]는 개발 빌드에서만 목록 끝에 붙는 개발 설정 진입이며 릴리스에서는 null이다.
  /// 2026-10-29: [onUnchanged]가 있으면 선택이 현재 계산 포함 계좌와 같을 때 저장하지 않고 그것을 부른다(계좌 탭 진입).
  const AccountSelectScreen({
    super.key,
    required this.controller,
    required this.onSaved,
    this.onBack,
    this.onUnchanged,
    this.devEntry,
  });

  final ConnectionFlowController controller;
  final VoidCallback? onBack;
  final VoidCallback onSaved;
  final VoidCallback? onUnchanged;
  final Widget? devEntry;

  /// 2026-10-22: 선택을 저장하고 성공하면 다음 화면으로 넘긴다.
  /// 2026-10-29: 계좌 탭에서 열었고 선택이 바뀌지 않았으면 저장하지 않고 돌아간다.
  Future<void> _save() async {
    final unchanged = onUnchanged;
    if (unchanged != null && !controller.selectionChanged) {
      unchanged();
      return;
    }
    if (await controller.saveSelection()) onSaved();
  }

  /// 2026-10-27: 계좌 묶음 머리. 묶음이 모두 골라졌으면 '모두 해제', 아니면 '모두 선택'이다.
  Widget _groupHeader(
    BuildContext context, {
    required Key key,
    required String title,
    required List<Account> group,
    required bool enabled,
  }) {
    final ids = [for (final a in group) a.accountId];
    final picked = ids.where(controller.isAccountSelected).length;
    final all = picked == ids.length;
    return SelectAllHeader(
      key: key,
      title: title,
      picked: picked,
      unit: '개',
      allSelected: all,
      onPressed: !enabled
          ? null
          : all
          ? () => _clearGroup(context, title, ids)
          : () => controller.setAccounts(ids, selected: true),
    );
  }

  /// 2026-10-27: 묶음 [ids]를 모두 해제한다. 모아둘 돈이 있는 계좌가 있으면 확인 창을 한 번 띄우고, 취소하면 그대로 둔다.
  /// 2026-10-28: 확인 창이 묶음 이름 [group]과 해제할 계좌 수를 말하도록 넘긴다.
  Future<void> _clearGroup(
    BuildContext context,
    String group,
    List<String> ids,
  ) async {
    final withReserve = [
      for (final id in ids)
        if (controller.reservesOf(id).isNotEmpty) id,
    ];
    if (withReserve.isNotEmpty &&
        !await _confirmClear(
          context,
          group: group,
          total: ids.length,
          withReserve: withReserve.length,
        )) {
      return;
    }
    controller.setAccounts(ids, selected: false);
  }

  /// 2026-10-27: 모아둘 돈이 있는 계좌를 해제할지 묻는다. 해제하기로 하면 true다.
  /// 2026-10-28: 확인 창 모양은 [showConfirmDialog]을 쓴다. 제목은 실제로 해제되는 [group] 묶음 계좌 수 [total]을,
  /// 설명은 그중 모아둘 돈이 있는 계좌 수 [withReserve]를 말한다(혜연 검토: 한 계좌만 해제된다고 오해하지 않게).
  static Future<bool> _confirmClear(
    BuildContext context, {
    required String group,
    required int total,
    required int withReserve,
  }) async {
    const effect = '선택을 해제한 계좌의 잔액과 연결된 남겨둘 돈은 계산에서 제외돼요.';
    final single = total == 1;
    final result = await showConfirmDialog(
      context,
      key: const ValueKey('clear-reserve-dialog'),
      title: single
          ? '$group 계좌 1개를 선택 해제할까요?'
          : '$group 계좌 $total개를 모두 선택 해제할까요?',
      body: single
          ? '이 계좌에는 남겨둘 돈이 있어요.\n$effect'
          : '이 중 $withReserve개 계좌에는 남겨둘 돈이 있어요.\n$effect',
      secondaryLabel: '취소',
      secondaryKey: const ValueKey('clear-reserve-cancel'),
      primaryLabel: single ? '선택 해제' : '모두 선택 해제',
      primaryKey: const ValueKey('clear-reserve-confirm'),
    );
    return result ?? false;
  }

  /// 계좌 묶음 목록·안내·버튼을 반환한다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  /// @modified 2026-12-01 - 문구를 UX 라이팅 기준(docs/ux-writing.md)에 맞춤
  /// @modified 2026-12-02 - 남겨둘 돈 계좌 해제 안내를 아래 버튼 위로 옮겨 목록이 밀리지 않게 하고(Q-08) 반복 부제를 뺌(F13)
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) {
        final snapshot = controller.snapshot;
        final demand = [
          for (final a in controller.accounts)
            if (a.productType == 'demand') a,
        ];
        final others = [
          for (final a in controller.accounts)
            if (a.productType != 'demand') a,
        ];
        final save = controller.selectionSave;
        final saving = save is SaveInProgress;
        final excludedReserve = controller.accounts.any(
          (a) =>
              !controller.isAccountSelected(a.accountId) &&
              controller.reservesOf(a.accountId).isNotEmpty,
        );
        final noticeId = controller.reserveNoticeAccount;
        final noticeAccount = noticeId == null
            ? null
            : accountById(snapshot, noticeId);
        Widget row(Account a) {
          final balance = a.balanceKrw;
          return SelectionListRow(
            key: ValueKey('account-${a.accountId}'),
            title: a.nickname ?? a.productName,
            subtitle: [
              '${institutionName(snapshot, a.institutionCode)} '
                  '${a.nickname != null ? '${a.productName} ' : ''}'
                  '····${a.maskedNumber.substring(a.maskedNumber.length - 4)}',
              if (controller.reservesOf(a.accountId).isNotEmpty) '남겨둘 돈 있음',
            ].join(' · '),
            trailing: KoText(
              balance == null ? '잔액 미확인' : formatKrw(balance),
              style: PayseTypography.ledgerAmount.copyWith(
                color: balance == null ? PayseColors.textSecondary : null,
              ),
            ),
            trailingLabel: balance == null ? '잔액 미확인' : spokenKrw(balance),
            selected: controller.isAccountSelected(a.accountId),
            onChanged: saving
                ? null
                : (_) => controller.toggleAccount(a.accountId),
          );
        }

        return PopScope(
          canPop: !saving,
          child: ConnectionPage(
            onBack: saving ? null : onBack,
            body: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const ConnectionHeading(
                  '쓸 수 있는 돈을 계산할\n계좌를 골라 주세요',
                  subtitle: '선택하지 않아도 금융사 연결은 유지돼요.',
                ),
                if (save is SaveFailed) ...[
                  const SizedBox(height: PayseSpace.x4),
                  _saveFailureNotice(save.failure, '계좌 선택', controller),
                ],
                Expanded(
                  child: _paddedList([
                    if (demand.isNotEmpty) ...[
                      _groupHeader(
                        context,
                        key: const ValueKey('group-demand'),
                        title: '입출금',
                        group: demand,
                        enabled: !saving,
                      ),
                      ...demand.map(row),
                    ],
                    if (excludedReserve)
                      const Padding(
                        key: ValueKey('excluded-reserve-hint'),
                        padding: EdgeInsets.only(top: PayseSpace.x3),
                        child: KoText(
                          '선택하지 않은 계좌의 잔액과 남겨둘 돈은 계산에서 제외해요.',
                          style: PayseTypography.caption,
                        ),
                      ),
                    if (others.isNotEmpty) ...[
                      _groupHeader(
                        context,
                        key: const ValueKey('group-others'),
                        title: '예금·적금',
                        group: others,
                        enabled: !saving,
                      ),
                      ...others.map(row),
                    ],
                    const SizedBox(height: PayseSpace.x6),
                    ?devEntry,
                  ]),
                ),
              ],
            ),
            bottomNotice: switch ((
              save is! SaveFailed ? noticeAccount : null,
              controller.canSaveSelection,
            )) {
              (null, true) => null,
              (final notice, final canSave) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (notice != null)
                    StatusNotice(
                      key: const ValueKey('reserve-notice'),
                      kind: StatusNoticeKind.warning,
                      title: '남겨둘 돈이 있는 계좌예요',
                      message:
                          '${accountLabel(snapshot, notice)}을 빼면 이 계좌의 남겨둘 돈'
                          '(${controller.reservesOf(notice.accountId).map((r) => r.label).join(', ')})도 '
                          '계산에서 빠져요.',
                    ),
                  if (!canSave)
                    const Padding(
                      key: ValueKey('account-min-note'),
                      padding: EdgeInsets.fromLTRB(
                        PayseSpace.screenHorizontal,
                        PayseSpace.x3,
                        PayseSpace.screenHorizontal,
                        PayseSpace.x3,
                      ),
                      child: KoText(
                        '계산에 사용할 계좌를 1개 이상 골라 주세요.',
                        style: TextStyle(
                          fontSize: 14,
                          height: 20 / 14,
                          color: PayseColors.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
            },
            bottom: switch (save) {
              SaveInProgress() => const PrimaryButton(
                label: '저장하고 있어요',
                onPressed: null,
              ),
              SaveFailed(failure: ConnectionSaveFailure.outdated) =>
                _reloadButton(controller),
              SaveFailed(failure: ConnectionSaveFailure.retryable) =>
                PrimaryButton(
                  label: '다시 시도',
                  onPressed: controller.canSaveSelection ? _save : null,
                ),
              _ => PrimaryButton(
                label: '이 계좌로 계산하기',
                onPressed: controller.canSaveSelection ? _save : null,
              ),
            },
          ),
        );
      },
    );
  }
}

/// 01-2 예정 지출 [obligationId] 줄에 붙일 계산 포함 여부 라벨을 반환한다. 계산 결과 [result]의 분류를 그대로
/// 읽으며 화면에서 다시 계산하지 않는다. 결과가 없거나 그 지출이 결과에 없으면 null이다.
///
/// @created 2026-12-02
/// @usedBy ConnectionReviewScreen.build
String? obligationPlacementLabel(
  calc.CurrentAmountResult? result,
  String obligationId,
) {
  final lines = result?.obligationLines;
  if (lines == null) return null;
  for (final line in lines) {
    if (line.obligationId != obligationId) continue;
    return switch (line.placement) {
      null => '포함 여부 확인 전',
      calc.ObligationPlacement.inCurrentPeriod => '이번 계산 포함',
      calc.ObligationPlacement.settled => '출금 완료',
      calc.ObligationPlacement.outsidePeriod => '다음 기간',
      calc.ObligationPlacement.awaitingSalary => '입금 확인 후 반영',
      calc.ObligationPlacement.excludedAccount => '계산 제외',
      calc.ObligationPlacement.cancelled => null,
    };
  }
  return null;
}

/// 01-2 예정 지출 묶음 머리 아래 기간 기준 안내를 반환한다. 다음 월급일을 알면 'M/D'를 넣고, 모르거나 입금 확인 전
/// 기준이면 날짜 없이 쓴다.
///
/// @created 2026-12-02
/// @usedBy ConnectionReviewScreen.build
String obligationPeriodNote(calc.CurrentAmountResult result) {
  final cycle = result.salaryCycle;
  final end = cycle?.state == calc.SalaryCycleState.awaitingDeposit
      ? null
      : cycle?.periodEnd;
  return end == null
      ? '다음 월급일 전에 나갈 지출만 이번 계산에서 빼요.'
      : '다음 월급일(${end.month}/${end.day}) 전에 나갈 지출만 이번 계산에서 빼요.';
}

/// 2026-10-27: 01-2에서 받지 못한(재조회로 받을 수 있는) 정보 묶음. 연결 제한 표식이 있는 묶음은 넣지 않는다.
enum ReviewMissing {
  salaryReceipt,
  balance,
  balanceAsOf,
  reserves,
  obligations,
}

/// 2026-10-28: 잔액 기준 시각이 계좌마다 다른 경우(balanceAsOf)도 다시 불러와 같은 시각의 잔액을 받을 수 있어 넣는다.
/// 2026-10-27: [snapshot]과 그 계산 결과 [calculation]에서 받지 못한 묶음을 반환한다. 목록 자체가 없거나
/// 계산이 해당 묶음의 미수신으로 정보 부족을 낸 경우이며, 제한 표식(월급 계좌 숨김·묶음 제한)이면 제외한다.
Set<ReviewMissing> reviewMissing(
  FinancialSnapshot snapshot,
  HomeCalculation calculation,
) {
  final reasons = switch (calculation) {
    HomeCalculationReady(:final result) => result.insufficient,
    _ => const <calc.InsufficientReason>[],
  };
  final salaryHidden =
      snapshot.settings?.salary.salaryAccountRestricted ?? false;
  return {
    if (!salaryHidden &&
        reasons.contains(calc.InsufficientReason.receiptEvidenceUnavailable))
      ReviewMissing.salaryReceipt,
    if (reasons.contains(calc.InsufficientReason.balanceMissing))
      ReviewMissing.balance,
    if (reasons.contains(calc.InsufficientReason.balanceAsOfMismatch))
      ReviewMissing.balanceAsOf,
    if (!snapshot.reservesRestricted &&
        (snapshot.reserves == null ||
            reasons.contains(calc.InsufficientReason.reservesMissing) ||
            reasons.contains(calc.InsufficientReason.allocationsMissing)))
      ReviewMissing.reserves,
    if (!snapshot.obligationsRestricted &&
        (snapshot.obligations == null ||
            reasons.contains(calc.InsufficientReason.obligationsMissing) ||
            reasons.contains(calc.InsufficientReason.settlementsMissing)))
      ReviewMissing.obligations,
  };
}

/// 2026-10-27: 01-2 다시 불러오기 진행 상태. 흐름이 소유하고 화면은 표시만 한다.
enum ReviewReload { idle, loading, failed }

/// 2026-10-22: 01-2 불러온 정보 확인. 저장 응답 Snapshot의 값을 형식만 바꿔 보이며 계산하지 않는다.
/// 수정 진입(03-7·03-8)은 #29에서 연결한다.
/// 2026-10-23: 시안 F·G. 일부만 연결해도 오류로 보이지 않고 연결 범위만 중립적으로 알린다. 미연결 계좌는 해당 줄의
/// '연결 안 함' 라벨로, 모아둘 돈·예정 지출은 정상적으로 없음과 연결하지 않아 볼 수 없음을 다른 문장으로 보인다.
/// 2026-10-27: #28 4단계 재설계. 계산에 쓸 정보를 읽기 전용으로 확인하고, 같은 스냅샷의 홈 계산 결과
/// [calculation]으로 하단 버튼을 정한다(U가 있으면 '쓸 수 있는 돈 계산하기', 없으면 비활성 + 이유 +
/// '나중에 확인하고 홈으로 가기'). 받지 못한 정보가 계산을 막으면 제목 아래 '다시 불러오기' 띠를 보인다.
/// 월급 수정·입금 확인(4b)과 계획 편집(#29) 진입은 두지 않는다.
class ConnectionReviewScreen extends StatelessWidget {
  /// 2026-10-22: 최신 Snapshot [snapshot], 뒤로 [onBack]으로 만든다.
  /// 2026-10-27: 같은 스냅샷의 계산 결과 [calculation], 계산하기 [onCalculate], 나중에 확인 [onDefer],
  /// 다시 불러오기 [onReload]와 진행 상태 [reload]를 받는다. [analysisReceived]는 거래 분석 결과(LLM)를
  /// 받았는지이며, 수신 여부를 판단할 근거가 정해지기 전까지 false다.
  /// 2026-10-28: [onEditSalary]가 있고 설정이 있으면 월급 묶음 머리에 '확인·수정 ›'을 둔다(#28 4b-1).
  const ConnectionReviewScreen({
    super.key,
    required this.snapshot,
    required this.calculation,
    required this.onBack,
    required this.onCalculate,
    required this.onDefer,
    required this.onReload,
    this.reload = ReviewReload.idle,
    this.analysisReceived = false,
    this.onEditSalary,
  });

  final FinancialSnapshot snapshot;
  final HomeCalculation calculation;
  final VoidCallback onBack;
  final VoidCallback onCalculate;
  final VoidCallback onDefer;
  final VoidCallback onReload;
  final ReviewReload reload;
  final bool analysisReceived;
  final VoidCallback? onEditSalary;

  /// 2026-10-22: 계좌 [accountId]의 이름을 반환한다. 응답에 없으면 "계좌 정보 없음"이다.
  String _account(String accountId) {
    final a = accountById(snapshot, accountId);
    return a == null ? '계좌 정보 없음' : accountLabel(snapshot, a);
  }

  /// 월급·카드 결제일·모아둘 돈·예정 지출 묶음과 확인 버튼을 반환한다. 일부 금융사만 연결했으면 제목 아래에
  /// 연결 범위 보조 설명을 더한다. 안내 띠는 화면 폭 전체에 그리므로 줄마다 화면 여백을 준다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 월급 계좌 미연결 띠 아이콘을 상태 안내(차콜)로 바꿈
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  /// @modified 2026-12-02 - 예정 지출 묶음에 기간 기준 안내와 줄마다 계산 포함 여부 라벨을 더함(Q-03)
  @override
  Widget build(BuildContext context) {
    final basis = snapshot.asOf.substring(0, 10);
    final salary = snapshot.settings?.salary;
    final cards = snapshot.cards ?? const <PaymentCard>[];
    final partial =
        snapshot.institutionLinkCount < snapshot.institutions.length;
    final result = switch (calculation) {
      HomeCalculationReady(:final result) => result,
      _ => null,
    };
    final u = result?.u;
    final missing = reviewMissing(snapshot, calculation);
    final loadBand = u == null && missing.isNotEmpty;
    final salaryHidden = salary?.salaryAccountRestricted ?? false;
    return ConnectionPage(
      onBack: onBack,
      body: ListView(
        children: [
          ConnectionHeading(
            '다음 월급일까지 쓸 수 있는 돈을\n알아볼까요?',
            subtitle: analysisReceived
                ? '계산에 필요한 금융 정보와 거래 분석 결과를 확인해 주세요.'
                : '계산에 필요한 금융 정보를 확인해 주세요.',
          ),
          if (partial)
            const Padding(
              key: ValueKey('review-scope-note'),
              padding: EdgeInsets.fromLTRB(
                PayseSpace.screenHorizontal,
                2,
                PayseSpace.screenHorizontal,
                0,
              ),
              child: KoText(
                '연결하지 않은 금융사의 정보는 포함되지 않았어요.',
                style: PayseTypography.caption,
              ),
            ),
          if (loadBand)
            Padding(
              padding: const EdgeInsets.only(top: PayseSpace.x2),
              child: NoticeBand(
                key: const ValueKey('review-load-band'),
                title: _asOfOnly(missing)
                    ? '계좌 잔액의 기준 시각이 서로 달라요'
                    : '일부 정보를 불러오지 못했어요',
                actionLabel: reload == ReviewReload.loading
                    ? '불러오는 중'
                    : '다시 불러오기',
                actionKey: const ValueKey('review-reload'),
                onAction: reload == ReviewReload.loading ? null : onReload,
              ),
            ),
          _ReviewSection(
            '월급',
            FinanceIconKind.salary,
            onEdit: salary == null ? null : onEditSalary,
          ),
          if (salary == null)
            const _ReviewRow(name: '월급 정보 없음', muted: true)
          else ...[
            _ReviewRow(
              key: const ValueKey('review-salary'),
              name: salary.salaryDay == null
                  ? '월급일 미입력'
                  : '매월 ${salary.salaryDay}일',
              detail: salaryHidden
                  ? '월급 계좌 정보를 볼 수 없어요'
                  : salary.salaryAccountId == null
                  ? '월급 계좌 미선택'
                  : _account(salary.salaryAccountId!),
              value: salary.salaryAmountKrw == null
                  ? const _ReviewValue.status('금액 미입력')
                  : _ReviewValue.amount(formatKrw(salary.salaryAmountKrw!)),
            ),
            if (!salaryHidden) ?_receiptRow(result),
            if (missing.contains(ReviewMissing.salaryReceipt))
              const _ReviewRow(
                key: ValueKey('review-missing-salary'),
                name: '월급 입금 정보를 확인할 수 없어요.',
                muted: true,
              ),
          ],
          if (salaryHidden)
            const Padding(
              padding: EdgeInsets.only(top: PayseSpace.x3),
              child: NoticeBand(
                key: ValueKey('review-unlinked-band'),
                tone: NoticeBandTone.status,
                title: '월급 계좌의 은행이 연결되지 않았어요',
                body: '월급 입금 내역을 확인할 수 없어 아직 계산할 수 없어요. 금융사 추가 연결은 아직 앱에서 할 수 없어요.',
              ),
            ),
          if (cards.isNotEmpty) ...[
            const _ReviewSection('카드 결제일', FinanceIconKind.card),
            for (final c in cards)
              _ReviewRow(
                key: ValueKey('review-card-${c.cardId}'),
                name: institutionName(snapshot, c.institutionCode),
                detail: c.withdrawalAccountRestricted
                    ? '출금 계좌'
                    : c.withdrawalAccountId == null
                    ? '출금 계좌 확인 안 됨'
                    : '${_account(c.withdrawalAccountId!)}에서 출금',
                unlinked: c.withdrawalAccountRestricted,
                value: switch (cardPaymentDay(snapshot, c)) {
                  NextConfirmedDue(:final date) => _ReviewValue.text(
                    '다음 결제 ${formatBusinessDate(date, basis)}',
                  ),
                  NoUpcomingDue() => const _ReviewValue.status('결제일 확인 불가'),
                },
              ),
          ],
          const _ReviewSection('남겨둘 돈', FinanceIconKind.reserve),
          ..._group(
            kind: '남겨둘 돈',
            restricted: snapshot.reservesRestricted,
            missing: missing.contains(ReviewMissing.reserves),
            empty: analysisReceived
                ? '거래 내역에서 남겨둘 돈으로 제안할 항목을 찾지 못했어요.'
                : '등록된 남겨둘 돈이 없어요.',
            rows: [
              for (final r in activeReserves(snapshot))
                _ReviewRow(
                  key: ValueKey('review-reserve-${r.reserveId}'),
                  name: r.label,
                  detail: _account(r.accountId),
                  value: _ReviewValue.amount(formatKrw(r.amountKrw)),
                ),
            ],
          ),
          const _ReviewSection('예정 지출', FinanceIconKind.scheduled),
          if (result != null && activeObligations(snapshot).isNotEmpty)
            Padding(
              key: const ValueKey('review-obligation-period-note'),
              padding: const EdgeInsets.fromLTRB(
                PayseSpace.screenHorizontal,
                PayseSpace.x2,
                PayseSpace.screenHorizontal,
                0,
              ),
              child: KoText(
                obligationPeriodNote(result),
                style: PayseTypography.caption,
              ),
            ),
          ..._group(
            kind: '예정 지출',
            restricted: snapshot.obligationsRestricted,
            missing: missing.contains(ReviewMissing.obligations),
            empty: '등록된 예정 지출이 없어요.',
            rows: [
              for (final o in activeObligations(snapshot))
                _ReviewRow(
                  key: ValueKey('review-obligation-${o.obligationId}'),
                  name: o.label,
                  detail:
                      '${formatBusinessDate(o.dueDate, basis)} · ${_account(o.withdrawalAccountId)}',
                  status: obligationPlacementLabel(result, o.obligationId),
                  value: _ReviewValue.amount(formatKrw(o.amountKrw)),
                ),
            ],
          ),
          const SizedBox(height: PayseSpace.x6),
        ],
      ),
      bottom: _bottom(result, missing, salaryHidden),
    );
  }

  /// 2026-10-27: '○/○ 예정 월급' 회차 줄. 지난 회차 입금 근거가 없으면 '입금 확인 필요'와 이유를, 입금이
  /// 확인됐으면 체크와 '입금 확인됨'을 보인다. 그 밖(입금 대기·근거 미수신·주기 모름)에는 줄을 두지 않는다.
  Widget? _receiptRow(calc.CurrentAmountResult? result) {
    final cycle = result?.salaryCycle;
    final payDay = cycle?.previousPayDate?.date;
    if (result == null || cycle == null || payDay == null) return null;
    final name = '${payDay.month}/${payDay.day} 예정 월급';
    if (result.u == null &&
        result.insufficient.contains(
          calc.InsufficientReason.receiptEvidenceAbsent,
        )) {
      return _ReviewRow(
        key: const ValueKey('review-receipt-needed'),
        name: name,
        value: const _ReviewValue.status('입금 확인 필요'),
        note: '월급이 들어왔는지에 따라 이번 계산에 포함할 예정 지출이 달라져요.',
      );
    }
    if (cycle.state == calc.SalaryCycleState.normal &&
        cycle.previousReceipt == calc.SalaryReceiptStatus.confirmed) {
      return _ReviewRow(
        key: const ValueKey('review-receipt-confirmed'),
        name: name,
        value: const _ReviewValue.checked('입금 확인됨'),
      );
    }
    return null;
  }

  /// 하단 버튼. U가 있으면 '쓸 수 있는 돈 계산하기'를 활성으로, 없으면 이유 문장·'나중에 확인하고
  /// 홈으로 가기'·비활성 버튼을 보인다. 버튼은 정보가 정확하다는 동의나 설정 저장이 아니다.
  ///
  /// @created 2026-10-27
  /// @usedBy ConnectionReviewScreen.build
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  Widget _bottom(
    calc.CurrentAmountResult? result,
    Set<ReviewMissing> missing,
    bool salaryHidden,
  ) {
    const label = '쓸 수 있는 돈 계산하기';
    if (result?.u != null) {
      return PrimaryButton(
        key: const ValueKey('review-calculate'),
        label: label,
        onPressed: onCalculate,
      );
    }
    final reason = _reason(result, missing, salaryHidden);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Divider(height: 1, thickness: 1, color: PayseColors.dividerRow),
        if (reason != null)
          Padding(
            key: const ValueKey('review-reason'),
            padding: const EdgeInsets.fromLTRB(
              PayseSpace.screenHorizontal,
              PayseSpace.x3,
              PayseSpace.screenHorizontal,
              PayseSpace.x1,
            ),
            child: KoText(
              reason,
              style: const TextStyle(
                fontSize: 14,
                height: 20 / 14,
                color: PayseColors.textSecondary,
              ),
            ),
          ),
        TextButton(
          key: const ValueKey('review-defer'),
          onPressed: onDefer,
          style: TextButton.styleFrom(
            minimumSize: const Size.fromHeight(PayseSize.touchMin),
            foregroundColor: PayseColors.textSecondary,
            textStyle: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
            ),
          ),
          child: UnderlinedText(result == null ? '홈으로 가기' : '나중에 확인하고 홈으로 가기'),
        ),
        Semantics(
          enabled: false,
          child: const PrimaryButton(
            key: ValueKey('review-calculate'),
            label: label,
            onPressed: null,
          ),
        ),
      ],
    );
  }

  /// 2026-10-27: 계산하지 못한 이유 문장. 월급 계좌 연결 제한을 먼저 보며 띠가 이유를 말하므로 없음, 지난 회차 입금
  /// 근거 부재 → 4단계 확인 불가 안내, 재조회로 받을 수 있는 미수신 → 다시 불러오기 안내, 그 밖 → 홈과 같은 문장.
  static String? _reason(
    calc.CurrentAmountResult? result,
    Set<ReviewMissing> missing,
    bool salaryHidden,
  ) {
    if (result == null) return '받은 금융 정보로는 계산할 수 없어요.';
    if (salaryHidden) return null;
    if (result.insufficient.contains(
      calc.InsufficientReason.receiptEvidenceAbsent,
    )) {
      return '지금은 월급 입금 여부를 확인할 수 없어 계산을 진행할 수 없어요. 홈에서 확인된 정보를 볼 수 있어요.';
    }
    if (_asOfOnly(missing)) return '같은 시각의 잔액으로 계산하려면 다시 불러와 주세요.';
    if (missing.isNotEmpty) return '계산에 필요한 정보를 불러오지 못했어요. 다시 불러와 주세요.';
    final reasons = result.insufficient;
    return insufficientMessage(reasons.isEmpty ? null : reasons.first);
  }

  /// 2026-10-28: 다시 불러올 이유가 잔액 기준 시각 불일치뿐이면 true. 받지 못함과 다른 문장을 쓴다.
  static bool _asOfOnly(Set<ReviewMissing> missing) =>
      missing.length == 1 && missing.single == ReviewMissing.balanceAsOf;

  /// 2026-10-23: 모아둘 돈·예정 지출 묶음 [kind]의 줄 [rows]를 반환한다. 연결 제한 여부 [restricted]에 따라
  /// 정상적으로 없음 / 연결하지 않아 하나도 볼 수 없음 / 일부만 보임을 다른 문장으로 보인다.
  /// 2026-10-27: 받지 못했으면([missing]) 빈 목록으로 보지 않고 '일부 … 정보를 확인할 수 없어요.'를 보인다.
  /// 빈 묶음 문장 [empty]는 조회가 정상이고 저장된 항목이 0개일 때만 쓴다.
  static List<Widget> _group({
    required String kind,
    required bool restricted,
    required bool missing,
    required String empty,
    required List<Widget> rows,
  }) {
    final gap = _ReviewRow(
      key: ValueKey('review-missing-$kind'),
      name: '일부 $kind 정보를 확인할 수 없어요.',
      muted: true,
    );
    if (rows.isEmpty) {
      return [
        if (missing)
          gap
        else
          _ReviewRow(
            name: restricted ? '연결한 계좌에서 확인되는 $kind이 없어요.' : empty,
            muted: true,
          ),
      ];
    }
    return [
      ...rows,
      if (missing) gap,
      if (restricted) const _RestrictedNote('연결한 계좌 기준으로 보여드려요.'),
    ];
  }
}

/// 2026-10-23: 01-2 줄의 오른쪽 값. 실제 금액만 16/700으로 강조하고 날짜는 15/500, 상태 문구(미입력·정보 없음)는 15/500 보조색이다.
/// 2026-10-27: 확인된 상태는 앞에 14dp 차콜 체크를 붙인다(차콜 글자).
class _ReviewValue {
  /// 2026-10-23: 실제 금액 [text]로 만든다.
  const _ReviewValue.amount(this.text) : kind = _ReviewValueKind.amount;

  /// 2026-10-23: 날짜 같은 일반 값 [text]로 만든다.
  const _ReviewValue.text(this.text) : kind = _ReviewValueKind.text;

  /// 2026-10-23: '금액 미입력' 같은 상태 문구 [text]로 만든다.
  const _ReviewValue.status(this.text) : kind = _ReviewValueKind.status;

  /// 2026-10-27: '입금 확인됨' 같은 확인된 상태 [text]로 만든다.
  const _ReviewValue.checked(this.text) : kind = _ReviewValueKind.checked;

  final String text;
  final _ReviewValueKind kind;

  /// 2026-10-23: 종류에 맞는 글자 모양을 반환한다.
  TextStyle get style => switch (kind) {
    _ReviewValueKind.amount => PayseTypography.ledgerAmount.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w700,
    ),
    _ReviewValueKind.text ||
    _ReviewValueKind.checked => PayseTypography.ledgerName,
    _ReviewValueKind.status => PayseTypography.ledgerName.copyWith(
      color: PayseColors.textSecondary,
    ),
  };
}

/// 2026-10-22: 01-2 묶음 이름. 아래에 dividerSection 선을 긋는다.
/// 2026-10-23: 글자는 연결 화면 섹션 제목 토큰(14/600)을 쓴다.
/// 2026-10-27: 01-2 정보 묶음 전용 규격(design.md §5)으로 바꿨다. 20dp 차콜 선 아이콘 + 8dp + 16/600 차콜 제목,
/// 줄 최소 44dp, 아래 1px border 선. 노란 배지는 쓰지 않는다.
class _ReviewSection extends StatelessWidget {
  /// 2026-10-22: 묶음 이름 [title]로 만든다.
  /// 2026-10-27: 아이콘 [icon]을 받는다.
  /// 2026-10-28: [onEdit]이 있으면 오른쪽에 '확인·수정 ›'(14/600, 터치 44)을 둔다.
  const _ReviewSection(this.title, this.icon, {this.onEdit});

  final String title;
  final FinanceIconKind icon;
  final VoidCallback? onEdit;

  /// 이름과 아래 선을 반환한다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.fromLTRB(
        PayseSpace.screenHorizontal,
        18,
        PayseSpace.screenHorizontal,
        0,
      ),
      constraints: const BoxConstraints(minHeight: 44),
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: PayseColors.border)),
      ),
      child: Row(
        children: [
          FinanceLineIcon(icon),
          const SizedBox(width: PayseSpace.x2),
          Expanded(
            child: Semantics(
              header: true,
              child: KoText(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  height: 22 / 16,
                  fontWeight: FontWeight.w600,
                  color: PayseColors.textPrimary,
                ),
              ),
            ),
          ),
          if (onEdit != null)
            Semantics(
              button: true,
              label: '$title 확인·수정',
              excludeSemantics: true,
              child: InkWell(
                key: const ValueKey('review-salary-edit'),
                onTap: onEdit,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 44),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      KoText(
                        '확인·수정',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: PayseColors.textPrimary,
                        ),
                      ),
                      SizedBox(width: 2),
                      Icon(
                        Icons.chevron_right,
                        size: 18,
                        color: PayseColors.borderStrong,
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 2026-10-23: 01-2 값 종류.
/// 2026-10-27: 확인된 상태(checked)를 더했다.
enum _ReviewValueKind { amount, text, status, checked }

/// 2026-10-22: 01-2 한 줄. 이름·보조 설명 … 값. [muted]면 이름을 보조 색으로 보인다(정보 없음 문장).
/// 2026-10-23: 값은 줄 폭의 60%를 넘으면 한 줄 그대로 비율 축소해 잘리지 않는다(장부 규칙과 같음).
/// [unlinked]면 보조 설명 뒤에 '연결 안 함' 라벨을 붙인다.
/// 2026-10-27: 읽기 전용 값은 콘텐츠 오른쪽 끝에 맞추고, [note]는 줄 아래 보조 문장이다. 화면 여백은 줄이 준다.
class _ReviewRow extends StatelessWidget {
  /// 2026-10-22: 이름 [name], 보조 설명 [detail], 값 [value]로 만든다.
  const _ReviewRow({
    super.key,
    required this.name,
    this.detail,
    this.value,
    this.note,
    this.status,
    this.muted = false,
    this.unlinked = false,
  });

  final String name;
  final String? detail;

  /// 2026-12-02: 보조 설명 아래 줄에 두는 중립 상태 라벨 글자(예: '이번 계산 포함'). null이면 두지 않는다.
  final String? status;
  final _ReviewValue? value;
  final String? note;
  final bool muted;
  final bool unlinked;

  static const double valueMaxWidthFactor = 0.6;

  /// 줄을 반환한다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  /// @modified 2026-12-02 - 보조 설명 아래 줄에 [status] 상태 라벨을 둠(Q-03)
  @override
  Widget build(BuildContext context) {
    final v = value;
    final label = status;
    return MergeSemantics(
      child: Container(
        margin: const EdgeInsets.symmetric(
          horizontal: PayseSpace.screenHorizontal,
        ),
        padding: const EdgeInsets.symmetric(vertical: PayseSpace.x3),
        decoration: const BoxDecoration(
          border: Border(bottom: BorderSide(color: PayseColors.dividerRow)),
        ),
        child: LayoutBuilder(
          builder: (context, constraints) => Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KoText(
                          name,
                          style: PayseTypography.ledgerName.copyWith(
                            color: muted ? PayseColors.textSecondary : null,
                            fontWeight: muted ? FontWeight.w400 : null,
                          ),
                        ),
                        if (detail != null) ...[
                          const SizedBox(height: PayseSpace.x1),
                          Wrap(
                            spacing: 6,
                            runSpacing: PayseSpace.x1,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              KoText(detail!, style: PayseTypography.caption),
                              if (unlinked) const _StatusLabel('연결 안 함'),
                            ],
                          ),
                        ],
                        if (label != null) ...[
                          const SizedBox(height: PayseSpace.x1),
                          _StatusLabel(label),
                        ],
                      ],
                    ),
                  ),
                  if (v != null) ...[
                    const SizedBox(width: PayseSpace.x3),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: constraints.maxWidth * valueMaxWidthFactor,
                      ),
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerRight,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (v.kind == _ReviewValueKind.checked) ...[
                              const ExcludeSemantics(
                                child: Icon(
                                  Icons.check,
                                  key: ValueKey('review-value-check'),
                                  size: 14,
                                  color: PayseColors.charcoal,
                                ),
                              ),
                              const SizedBox(width: 6),
                            ],
                            KoText(
                              v.text,
                              key: ValueKey('review-value-${v.kind.name}'),
                              maxLines: 1,
                              softWrap: false,
                              style: v.style,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              if (note != null) ...[
                const SizedBox(height: PayseSpace.x1),
                KoText(note!, style: PayseTypography.caption),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 2026-10-23: 중립 상태 라벨(design.md §5). 회색 바탕·테두리 없음·13/500. 누를 수 없고 오류·경고 색을 쓰지 않는다.
class _StatusLabel extends StatelessWidget {
  /// 2026-10-23: 라벨 글자 [text]로 만든다.
  const _StatusLabel(this.text);

  final String text;

  /// 라벨을 반환한다.
  ///
  /// @created 2026-10-23
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('status-label'),
      constraints: const BoxConstraints(minHeight: 22),
      padding: const EdgeInsets.symmetric(horizontal: PayseSpace.x2),
      decoration: BoxDecoration(
        color: PayseColors.surfaceMuted,
        borderRadius: BorderRadius.circular(PayseRadius.sm),
      ),
      child: Align(
        widthFactor: 1,
        child: KoText(
          text,
          style: PayseTypography.caption.copyWith(fontWeight: FontWeight.w500),
        ),
      ),
    );
  }
}

/// 2026-10-22: 연결 제한으로 일부가 숨겨졌음을 알리는 보조 문장. 숨긴 개수·금액은 쓰지 않는다.
class _RestrictedNote extends StatelessWidget {
  /// 2026-10-22: 문장 [text]로 만든다.
  const _RestrictedNote(this.text);

  final String text;

  /// 보조 문장을 반환한다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        PayseSpace.screenHorizontal,
        PayseSpace.x2,
        PayseSpace.screenHorizontal,
        0,
      ),
      child: KoText(text, style: PayseTypography.caption),
    );
  }
}

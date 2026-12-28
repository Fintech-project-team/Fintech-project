import 'package:flutter/material.dart';

import '../../shared/design/ko_text.dart';
import '../../shared/design/notice_band.dart';
import '../../shared/design/payse_tokens.dart';
import '../../data/analysis/recurring_candidates.dart';
import 'recurring_candidate_store.dart';
import 'recurring_candidates_screen.dart';

/// 2026-12-15: 계획 탭 예정 지출 기간 아래 '반복 지출 후보 · N개 확인 필요 ›' 줄(A-3). N은 등록할 수 있는 미결정 후보 수이고,
/// 등록할 수 없는 후보만 남으면 '반복 지출 후보 · N개 보기 ›'다. 후보가 없거나 목록을 만들지 못했거나 만드는 중이면 아무것도
/// 그리지 않는다(0개로 보이지 않는다). 누르면 04-1 목록이다.
class RecurringEntryRow extends StatelessWidget {
  /// 2026-12-15: 후보 상태 [store]로 만든다.
  const RecurringEntryRow({required this.store, super.key});

  final RecurringCandidateStore store;

  /// 2026-12-15: 줄 또는 빈 상자를 반환한다.
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final open = store.openCount;
        final total = switch (store.value) {
          RecurringCandidatesReady(:final items) => items.length,
          _ => 0,
        };
        if (open == null || total == 0) return const SizedBox.shrink();
        final label = open > 0 ? '$open개 확인 필요' : '$total개 보기';
        return Semantics(
          button: true,
          child: InkWell(
            key: const ValueKey('plan-recurring'),
            onTap: () => openRecurringCandidates(context, store: store),
            child: Container(
              margin: const EdgeInsets.only(top: 14),
              constraints: const BoxConstraints(minHeight: 52),
              padding: const EdgeInsets.symmetric(
                horizontal: PayseSpace.screenHorizontal,
              ),
              decoration: const BoxDecoration(
                border: Border(
                  top: BorderSide(color: PayseColors.dividerSection),
                  bottom: BorderSide(color: PayseColors.dividerSection),
                ),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: KoText(
                      '반복 지출 후보',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                  ),
                  KoText(
                    label,
                    style: const TextStyle(
                      fontSize: 14,
                      color: PayseColors.textSecondary,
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
      },
    );
  }
}

/// 2026-12-15: 홈 안내 띠(A-2) '새 반복 지출 후보 N개가 있어요'. 등록할 수 있고 목록에서 아직 보지 않은 후보가 있을 때만 보이며,
/// 목록을 열어 보면 사라진다. 경고가 아니므로 차콜 반복 아이콘을 쓴다. 누르면 04-1 목록이다.
class RecurringHomeBand extends StatelessWidget {
  /// 2026-12-15: 후보 상태 [store]로 만든다.
  const RecurringHomeBand({required this.store, super.key});

  final RecurringCandidateStore store;

  /// 2026-12-15: 띠 또는 빈 상자를 반환한다.
  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final count = store.unseenCount;
        if (count == null || count == 0) return const SizedBox.shrink();
        return NoticeBand(
          key: const ValueKey('home-recurring-band'),
          tone: NoticeBandTone.status,
          icon: Icons.autorenew,
          title: '새 반복 지출 후보 $count개가 있어요',
          body: '등록하면 쓸 수 있는 돈 계산에 넣어요.',
          actionLabel: '확인하기',
          actionKey: const ValueKey('home-recurring-open'),
          onAction: () => openRecurringCandidates(context, store: store),
        );
      },
    );
  }
}

import 'package:flutter/material.dart';

import 'ko_text.dart';
import 'payse_tokens.dart';
import 'underlined_text.dart';

/// 안내 띠 왼쪽 아이콘의 뜻.
///
/// @created 2026-12-01
/// @usedBy NoticeBand, ConnectionReviewScreen.build(01-2 월급 계좌 미연결)
enum NoticeBandTone {
  /// 조회·새로고침·불러오기 실패. 빨간 안내 아이콘.
  failure,

  /// 실패가 아닌 상태 안내(예: 월급 계좌 은행 미연결). 차콜 안내 아이콘.
  status,
}

/// 화면 안 안내 띠(design.md §6, 2026-10-27 결정). 화면 폭 전체의 옅은 중립 바탕과 위아래 1px 선,
/// 왼쪽 안내 아이콘, 제목(14/600)과 선택 설명(13), 오른쪽 굵은 밑줄 글자 버튼 순서다.
/// 좁은 화면·큰 글자에서는 버튼이 설명 바로 아래로 붙는다. 원인을 모를 수 있어 인터넷 문제로 단정하지 않는다.
///
/// @created 2026-10-26
/// @usedBy HomeScreen(새로고침 실패), PullRefreshScrollView(새로고침 실패), TransactionsScreen 외 6곳
/// @modified 2026-12-01 - 홈과 새로고침 화면에 따로 있던 두 띠를 공통 위젯 하나로 합치고 아이콘 뜻을 고를 수 있게 함
class NoticeBand extends StatelessWidget {
  /// 제목 [title], 선택 설명 [body], 선택 글자 버튼 [actionLabel]·[onAction]·[actionKey], 아이콘 뜻 [tone]으로 만든다.
  ///
  /// @created 2026-10-26
  /// @usedBy HomeScreen.build, PullRefreshScrollView.build, ConnectionReviewScreen.build 외 다수
  /// @modified 2026-12-01 - 아이콘 뜻 [tone] 추가
  /// [body] null이면 제목만 보인다(같은 원인 문장을 반복하지 않음).
  /// [actionLabel] null이면 글자 버튼을 두지 않는다.
  const NoticeBand({
    super.key,
    required this.title,
    this.body,
    this.actionLabel,
    this.actionKey,
    this.onAction,
    this.tone = NoticeBandTone.failure,
    this.icon = Icons.error_outline,
  });

  final String title;
  final String? body;
  final String? actionLabel;
  final Key? actionKey;
  final VoidCallback? onAction;
  final NoticeBandTone tone;

  /// 2026-12-15: 왼쪽 아이콘 모양. 기본은 안내 아이콘이며 색은 [tone]을 따른다(예: 반복 후보 띠의 반복 아이콘).
  final IconData icon;

  /// 안내 띠를 반환한다. 상태가 바뀌면 화면 읽기 도구가 알도록 실시간 영역으로 표시한다.
  ///
  /// @created 2026-10-26
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    final body = this.body;
    final action = actionLabel;
    final iconColor = switch (tone) {
      NoticeBandTone.failure => PayseColors.error,
      NoticeBandTone.status => PayseColors.textPrimary,
    };

    return Padding(
      padding: const EdgeInsets.only(top: 6),
      child: Semantics(
        liveRegion: true,
        child: DecoratedBox(
          decoration: const BoxDecoration(
            color: PayseColors.insufficientNoticeSurface,
            border: Border.symmetric(
              horizontal: BorderSide(color: PayseColors.border),
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: PayseSpace.screenHorizontal,
              vertical: PayseSpace.x3,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(icon, size: 18, color: iconColor),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    alignment: WrapAlignment.spaceBetween,
                    spacing: PayseSpace.x3,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          KoText(
                            title,
                            style: const TextStyle(
                              fontSize: 14,
                              height: 20 / 14,
                              fontWeight: FontWeight.w600,
                              color: PayseColors.textPrimary,
                            ),
                          ),
                          if (body != null)
                            KoText(
                              body,
                              style: const TextStyle(
                                fontSize: 13,
                                height: 19 / 13,
                                color: PayseColors.textSecondary,
                              ),
                            ),
                        ],
                      ),
                      if (action != null)
                        TextButton(
                          key: actionKey,
                          onPressed: onAction,
                          style: TextButton.styleFrom(
                            minimumSize: const Size(44, PayseSize.touchMin),
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            foregroundColor: PayseColors.textPrimary,
                            textStyle: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          child: UnderlinedText(action),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

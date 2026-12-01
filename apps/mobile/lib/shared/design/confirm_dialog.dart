import 'package:flutter/material.dart';

import 'ko_text.dart';
import 'payse_tokens.dart';

/// 되돌리기 어려운 선택 전에 한 번 묻는 확정 규격 확인 창을 띄운다.
///
/// 흰 면 반경 8, 덮개 50%, 제목(17, 700) → 설명(14, textSecondary) → 왼쪽 테두리 버튼
/// [secondaryLabel]과 오른쪽 차콜 버튼 [primaryLabel](높이 48) 순서다. 차콜 버튼은 그 상황의
/// 주 행동을 강조한다(진행·머무르기 어느 쪽이든). 두 버튼 글자가 반 폭에 한 줄로 들어가지
/// 않으면 차콜 버튼을 위, 테두리 버튼을 아래로 세로로 쌓는다.
///
/// @created 2026-10-28
/// @usedBy confirmChoice, AccountSelectScreen._confirmClear, _SalarySettingsScreenState._leave 외 1곳
/// @modified 2026-12-01 - 연결 흐름 밖에서도 쓰도록 공통 위젯으로 옮기고 설명을 생략할 수 있게 함
/// [body] 설명 문장. null이면 제목만 보인다.
/// 반환: 차콜 버튼 true, 테두리 버튼 false, 바깥을 눌러 닫으면 null.
/// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
Future<bool?> showConfirmDialog(
  BuildContext context, {
  required Key key,
  required String title,
  String? body,
  required String secondaryLabel,
  required Key secondaryKey,
  required String primaryLabel,
  required Key primaryKey,
}) {
  const label = TextStyle(fontSize: 15, fontWeight: FontWeight.w600);
  final shape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(PayseRadius.sm),
  );
  return showDialog<bool>(
    context: context,
    barrierColor: const Color(0x80242629),
    builder: (context) => Dialog(
      key: key,
      backgroundColor: PayseColors.background,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: PayseSpace.screenHorizontal,
      ),
      shape: shape,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            KoText(
              title,
              style: const TextStyle(
                fontSize: 17,
                height: 1.45,
                fontWeight: FontWeight.w700,
                color: PayseColors.textPrimary,
              ),
            ),
            if (body != null) ...[
              const SizedBox(height: 6),
              KoText(
                body,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: PayseColors.textSecondary,
                ),
              ),
            ],
            const SizedBox(height: PayseSpace.x5),
            LayoutBuilder(
              builder: (context, constraints) {
                final secondary = OutlinedButton(
                  key: secondaryKey,
                  onPressed: () => Navigator.of(context).pop(false),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: PayseSpace.x2,
                    ),
                    foregroundColor: PayseColors.textPrimary,
                    side: const BorderSide(color: PayseColors.borderStrong),
                    shape: shape,
                    textStyle: label,
                  ),
                  child: KoText(secondaryLabel),
                );
                final primary = FilledButton(
                  key: primaryKey,
                  onPressed: () => Navigator.of(context).pop(true),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                    padding: const EdgeInsets.symmetric(
                      horizontal: PayseSpace.x2,
                    ),
                    backgroundColor: PayseColors.charcoal,
                    foregroundColor: PayseColors.onCharcoal,
                    shape: shape,
                    textStyle: label,
                  ),
                  child: KoText(primaryLabel),
                );
                final half = (constraints.maxWidth - PayseSpace.x2) / 2;
                final scaler = MediaQuery.textScalerOf(context);
                double width(String text) {
                  final painter = TextPainter(
                    text: TextSpan(
                      text: text,
                      style:
                          Theme.of(context).textTheme.labelLarge
                              ?.merge(label) ??
                          label,
                    ),
                    textScaler: scaler,
                    textDirection: TextDirection.ltr,
                    maxLines: 1,
                  )..layout();
                  final w = painter.width;
                  painter.dispose();
                  return w;
                }

                final fits =
                    width(secondaryLabel) + PayseSpace.x4 <= half &&
                    width(primaryLabel) + PayseSpace.x4 <= half;
                if (!fits) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      primary,
                      const SizedBox(height: PayseSpace.x2),
                      secondary,
                    ],
                  );
                }
                return Row(
                  children: [
                    Expanded(child: secondary),
                    const SizedBox(width: PayseSpace.x2),
                    Expanded(child: primary),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    ),
  );
}

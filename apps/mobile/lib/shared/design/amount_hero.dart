import 'package:flutter/material.dart';

import 'amount_format.dart';
import 'ko_text.dart';
import 'payse_theme.dart';
import 'payse_tokens.dart';

/// 2026-10-20: 홈 핵심 금액 영역. 계산된 정수 금액만 받아 표시하며 값을 보정하지 않는다.
class AmountHero extends StatelessWidget {
  /// 2026-10-20: 라벨·금액·기준 시각·안내 문장으로 위젯을 만든다.
  /// [amountKrw]가 null이면 정보 부족으로 보고 0원 대신 '계산할 수 없어요'를 보인다.
  /// [message]는 호출자가 만든 부족·정보 부족 안내 문장이며 없으면 생략한다.
  /// 2026-10-26: [unavailableLabel]은 정보 부족 금액 자리 문구다. 없으면 [unavailableText]를 쓴다.
  /// 2026-10-31: [labelChip]은 라벨 끝의 8×8 색 칩(null이면 없음), [link]는 금액 바로 아래 둘 진입 버튼이다.
  /// 2026-11-01: [amountTrailing]은 금액 줄 오른쪽 끝에 세로 가운데로 두는 표시(예: 진입 '›', 읽기 제외)다.
  /// 2026-12-03: [labelBadge]는 라벨 뒤에 붙이는 옅은 노랑 상태 라벨 글자다(예: 홈 입금 확인 전 '입금 확인 전 기준', F1).
  const AmountHero({
    super.key,
    required this.label,
    required this.amountKrw,
    this.asOfLabel,
    this.message,
    this.unavailableLabel,
    this.labelChip,
    this.link,
    this.amountTrailing,
    this.labelBadge,
  });

  final String label;
  final int? amountKrw;
  final String? asOfLabel;
  final String? message;
  final String? unavailableLabel;
  final Color? labelChip;
  final Widget? link;
  final Widget? amountTrailing;
  final String? labelBadge;

  static const String unavailableText = '계산할 수 없어요';

  /// 상태(정상·음수·정보 부족)에 맞는 금액 영역을 반환한다.
  ///
  /// @created 2026-10-20
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText와 keepKoreanWords로 글자를 그림
  /// @modified 2026-12-03 - 라벨 뒤 상태 라벨 [labelBadge]를 두고, 의미 라벨에는 줄바꿈 방지 문자 없는 원문을 넘김(F1·F11)
  @override
  Widget build(BuildContext context) {
    final finance = Theme.of(context).extension<PayseFinanceColors>()!;
    final amount = amountKrw;
    final isNegative = amount != null && amount < 0;

    final Widget amountLine;
    if (amount == null) {
      amountLine = KoText(
        unavailableLabel ?? unavailableText,
        style: PayseTypography.amountLabel.copyWith(
          fontSize: 20,
          fontWeight: FontWeight.w700,
          color: finance.unknown,
        ),
      );
    } else {
      final color = isNegative ? finance.negative : PayseColors.textPrimary;
      amountLine = Semantics(
        label: spokenKrw(amount),
        excludeSemantics: true,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text.rich(
            TextSpan(
              children: [
                TextSpan(text: formatKrwDigits(amount)),
                const TextSpan(text: '원', style: PayseTypography.amountUnit),
              ],
            ),
            maxLines: 1,
            softWrap: false,
            style: PayseTypography.amountDisplay.copyWith(color: color),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text.rich(
          TextSpan(
            text: keepKoreanWords(label),
            children: [
              if (labelChip case final chip?)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: SizedBox(
                      key: const ValueKey('amount-label-chip'),
                      width: 8,
                      height: 8,
                      child: ColoredBox(color: chip),
                    ),
                  ),
                ),
              if (labelBadge case final badge?)
                WidgetSpan(
                  alignment: PlaceholderAlignment.middle,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: DecoratedBox(
                      key: const ValueKey('amount-label-badge'),
                      decoration: BoxDecoration(
                        color: PayseColors.moonYellowSoft,
                        borderRadius: BorderRadius.circular(PayseRadius.sm),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: PayseSpace.x2,
                        ),
                        child: Text(
                          keepKoreanWords(badge),
                          style: const TextStyle(
                            fontSize: 13,
                            height: 22 / 13,
                            fontWeight: FontWeight.w500,
                            color: PayseColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
          semanticsLabel: labelBadge == null ? label : '$label, $labelBadge',
          style: PayseTypography.amountLabel,
        ),
        const SizedBox(height: PayseSpace.x2),
        if (amountTrailing case final trailing?)
          Row(
            children: [
              Expanded(child: amountLine),
              const SizedBox(width: PayseSpace.x2),
              ExcludeSemantics(child: trailing),
            ],
          )
        else
          amountLine,
        ?link,
        if (asOfLabel != null) ...[
          const SizedBox(height: 10),
          KoText(asOfLabel!, style: PayseTypography.caption),
        ],
        if (message != null) ...[
          const SizedBox(height: PayseSpace.x2),
          KoText(
            message!,
            style: PayseTypography.caption.copyWith(
              fontSize: 13,
              color: PayseColors.textPrimary,
            ),
          ),
        ],
      ],
    );
  }
}

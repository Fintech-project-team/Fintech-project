import 'package:flutter/material.dart';

import '../../shared/design/ko_text.dart';
import '../../shared/design/payse_tokens.dart';

// 2026-11-01: 계좌·카드 탭 세 화면(이번 기간 내역·전체 거래·계좌 관리) 상단의 공통 순서(#163, 혜연 요청)는 목적 안내 →
// 핵심 정보(기간 또는 잔액) → 기준 시각 → 조작 영역이다. 2026-11-02: 목적 안내는 안쪽 탭 바로 아래 전체 폭 섹션(TabPurpose)이다.

/// 2026-11-01: 핵심 정보 줄의 최소 높이. 기간(누를 수 있는 제목)과 잔액이 같은 높이를 차지해 기준 시각이 같은 자리에 온다.
const double tabKeyLineHeight = PayseSize.touchMin;

/// 2026-11-01: 핵심 정보 글자(기간 20/700). 계좌 관리 잔액은 이보다 한 단계 큰 24/800이다.
const TextStyle tabKeyStyle = TextStyle(
  fontSize: 20,
  height: 28 / 20,
  fontWeight: FontWeight.w700,
  color: PayseColors.textPrimary,
  fontFeatures: PayseTypography.tabular,
);

/// 2026-11-01: 상단 범위 문구(14/500 textSecondary). 무엇을 보는 화면인지 알리며 핵심 정보보다 낮게 강조한다.
class TabScope extends StatelessWidget {
  /// 2026-11-01: 문구 [text]로 만든다.
  const TabScope(this.text, {super.key});

  final String text;

  /// 범위 문구를 반환한다.
  ///
  /// @created 2026-11-01
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: KoText(
        text,
        style: const TextStyle(
          fontSize: 14,
          height: 20 / 14,
          fontWeight: FontWeight.w500,
          color: PayseColors.textSecondary,
        ),
      ),
    );
  }
}

/// 2026-11-02: 탭 목적 안내(#163 후속, 처음 이용자 피드백). 안쪽 탭 바로 아래에 붙는 전체 폭 섹션(바깥 여백·모서리 없음,
/// 안쪽 좌우 여백은 본문과 같은 화면 여백, 본문과 함께 스크롤, 높이 고정 없음)에
/// 같은 줄의 20dp 선 아이콘(읽기 제외)과 제목(18/700), 바로 아래 설명(13, 줄임 없이 줄바꿈)을 둔다. 아래의
/// 실제 정보·조작과 구분하는 안내 영역이라 누르기·화살표가 없다. 설명이 없으면 제목만 보인다(이번 기간 내역의 월급 주기 미상).
/// 2026-12-03 F4: 차콜 면이 버튼과 같은 무게라 연한 면(surfaceMuted)과 왼쪽 4dp 차콜 세로선으로 낮췄다. 글자는 차콜·textSecondary다.
class TabPurpose extends StatelessWidget {
  /// 2026-11-02: 아이콘 [icon], 제목 [title], 설명 [description]으로 만든다.
  const TabPurpose({
    required this.icon,
    required this.title,
    this.description,
    super.key,
  });

  final IconData icon;
  final String title;
  final String? description;

  /// 2026-12-03: 왼쪽 세로선 두께(F4).
  static const double accentWidth = 4;

  /// 안내 영역을 반환한다.
  ///
  /// @created 2026-11-02
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-03 - 차콜 면을 연한 면과 왼쪽 차콜 세로선으로 바꿈(F4)
  @override
  Widget build(BuildContext context) {
    final text = description;
    return Container(
      key: const ValueKey('tab-purpose-surface'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(
        PayseSpace.screenHorizontal - accentWidth,
        PayseSpace.x3,
        PayseSpace.screenHorizontal,
        PayseSpace.x3,
      ),
      decoration: const BoxDecoration(
        color: PayseColors.surfaceMuted,
        border: Border(
          left: BorderSide(color: PayseColors.charcoal, width: accentWidth),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              ExcludeSemantics(
                child: Icon(icon, size: 20, color: PayseColors.textPrimary),
              ),
              const SizedBox(width: PayseSpace.x2),
              Expanded(
                child: Semantics(
                  header: true,
                  child: KoText(
                    title,
                    key: const ValueKey('tab-purpose-title'),
                    style: const TextStyle(
                      fontSize: 18,
                      height: 26 / 18,
                      fontWeight: FontWeight.w700,
                      color: PayseColors.textPrimary,
                    ),
                  ),
                ),
              ),
            ],
          ),
          if (text != null)
            KoText(
              text,
              key: const ValueKey('tab-purpose-description'),
              style: const TextStyle(
                fontSize: 13,
                height: 19 / 13,
                color: PayseColors.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

/// 2026-11-01: 상단 조작 영역의 이동 줄(전체 폭 한 터치 영역, 최소 48dp). 왼쪽 [label](14/600) … 오른쪽 보조 [trailing]
/// (13 textSecondary, 누를 수 없는 정보)·'›'. 좁거나 글자가 크면 보조 정보를 다음 줄로 내린다.
/// 2026-12-03: 저장 연결이 없으면 누를 수 없도록 [onTap]을 비울 수 있게 했다(계산할 계좌 바꾸기, F3·F7).
class TabLinkRow extends StatelessWidget {
  /// 2026-11-01: 문구 [label], 보조 정보 [trailing], 누르기 [onTap]으로 만든다.
  const TabLinkRow({
    required this.label,
    required this.onTap,
    this.trailing,
    super.key,
  });

  final String label;
  final String? trailing;
  final VoidCallback? onTap;

  /// 줄을 반환한다.
  ///
  /// @created 2026-11-01
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  /// @modified 2026-12-03 - 누르기가 없으면 비활성으로 읽힘
  @override
  Widget build(BuildContext context) {
    final info = trailing;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: info == null ? label : '$label, $info',
      excludeSemantics: true,
      child: InkWell(
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: PayseSize.touchMin),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: PayseSpace.x2,
                  children: [
                    KoText(
                      label,
                      style: const TextStyle(
                        fontSize: 14,
                        height: 20 / 14,
                        fontWeight: FontWeight.w600,
                        color: PayseColors.textPrimary,
                      ),
                    ),
                    if (info != null)
                      KoText(
                        info,
                        key: const ValueKey('tab-link-trailing'),
                        style: PayseTypography.caption,
                      ),
                  ],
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

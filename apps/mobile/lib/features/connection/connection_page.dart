import 'package:flutter/material.dart';

import '../../shared/design/ko_text.dart';
import '../../shared/design/payse_tokens.dart';

/// 2026-10-22: 연결 흐름 화면 틀. 위 뒤로 가기 줄 → 본문(화면 여백 안) → 아래 붙는 안내 → 아래 버튼 순서다.
/// [fullBleed]는 화면 폭 전체에 그릴 띠형 안내처럼 여백 밖에 놓을 위젯이며 본문 위에 둔다.
/// 2026-12-02: 본문이 스크롤돼 맨 위를 벗어나면 위 줄 아래에 1px 선을 보인다(F9).
class ConnectionPage extends StatefulWidget {
  /// 2026-10-22: 본문 [body], 아래 버튼 [bottom], 버튼 위에 붙는 안내 [bottomNotice], 뒤로 가기 [onBack](null이면 숨김)으로 만든다.
  const ConnectionPage({
    super.key,
    required this.body,
    this.bottom,
    this.bottomNotice,
    this.onBack,
  });

  final Widget body;
  final Widget? bottom;
  final Widget? bottomNotice;
  final VoidCallback? onBack;

  /// 2026-12-02: 스크롤 위치를 기억하는 상태 객체를 반환한다.
  @override
  State<ConnectionPage> createState() => _ConnectionPageState();
}

/// 2026-12-02: 본문이 맨 위를 벗어났는지 기억한다.
class _ConnectionPageState extends State<ConnectionPage> {
  bool _scrolled = false;

  /// 본문의 세로 스크롤 위치가 맨 위를 벗어났는지 갱신한다. 안쪽 가로 스크롤·중첩 스크롤은 보지 않는다.
  ///
  /// @created 2026-12-02
  /// @usedBy _ConnectionPageState.build
  bool _onScroll(ScrollNotification n) {
    if (n.depth != 0 || n.metrics.axis != Axis.vertical) return false;
    final scrolled = n.metrics.pixels > n.metrics.minScrollExtent;
    if (scrolled != _scrolled) setState(() => _scrolled = scrolled);
    return false;
  }

  /// 안전 영역 안에 화면 요소를 배치해 반환한다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-02 - 본문을 스크롤하면 위 줄 아래에 1px 선을 보임(F9)
  @override
  Widget build(BuildContext context) {
    final onBack = widget.onBack;
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              key: const ValueKey('connection-top-bar'),
              height: 52,
              alignment: Alignment.centerLeft,
              decoration: BoxDecoration(
                border: Border(
                  bottom: BorderSide(
                    color: _scrolled
                        ? PayseColors.dividerRow
                        : Colors.transparent,
                  ),
                ),
              ),
              child: onBack == null
                  ? null
                  : Padding(
                      padding: const EdgeInsets.only(left: PayseSpace.x3),
                      child: IconButton(
                        tooltip: '뒤로',
                        icon: const Icon(Icons.chevron_left, size: 28),
                        onPressed: onBack,
                      ),
                    ),
            ),
            Expanded(
              child: NotificationListener<ScrollNotification>(
                onNotification: _onScroll,
                child: widget.body,
              ),
            ),
            ?widget.bottomNotice,
            ?widget.bottom,
          ],
        ),
      ),
    );
  }
}

/// 2026-10-22: 화면 제목(22/31, 700). 화면 읽기 프로그램에 제목으로 알린다.
class ConnectionHeading extends StatelessWidget {
  /// 2026-10-22: 제목 [title]과 보조 문장 [subtitle]로 만든다.
  const ConnectionHeading(this.title, {super.key, this.subtitle});

  final String title;
  final String? subtitle;

  /// 화면 여백 안에 제목과 보조 문장을 반환한다.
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
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: KoText(
              title,
              style: const TextStyle(
                fontSize: 22,
                height: 31 / 22,
                fontWeight: FontWeight.w700,
                color: PayseColors.textPrimary,
              ),
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: PayseSpace.x2),
            KoText(
              subtitle!,
              style: const TextStyle(
                fontSize: 15,
                height: 22 / 15,
                color: PayseColors.textSecondary,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 2026-10-22: 목록 묶음 이름(13/18, 600, textSecondary). [caption]은 아래 보조 설명이다.
class ConnectionSection extends StatelessWidget {
  /// 2026-10-22: 묶음 이름 [title]과 보조 설명 [caption]으로 만든다.
  const ConnectionSection(this.title, {super.key, this.caption});

  final String title;
  final String? caption;

  /// 묶음 이름 줄을 반환한다.
  ///
  /// @created 2026-10-22
  /// @usedBy Flutter 위젯 트리
  /// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: PayseSpace.x6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: KoText(title, style: PayseTypography.sectionTitle),
          ),
          if (caption != null)
            Padding(
              padding: const EdgeInsets.only(top: 2, bottom: PayseSpace.x1),
              child: KoText(caption!, style: PayseTypography.caption),
            ),
        ],
      ),
    );
  }
}

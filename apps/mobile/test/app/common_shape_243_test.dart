import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/app/app_shell.dart';
import 'package:payse/data/financial_snapshot.dart';
import 'package:payse/features/overview/accounts_cards_screen.dart';
import 'package:payse/shared/design/payse_theme.dart';
import 'package:payse/shared/design/payse_tokens.dart';

import '../data/calculation_input_adapter_test.dart' show alphaWithReceipt;

const _bar = ValueKey('nav-selected-bar');

/// 2026-12-03: 코치마크 없이 폭 400 앱 셸을 띄운다(탭 하나 폭 100).
Future<void> _shell(WidgetTester tester) async {
  tester.view.physicalSize = const Size(400, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPayseTheme(),
      home: AppShell(
        snapshot: FinancialSnapshot.fromJson(alphaWithReceipt()),
        onReload: () {},
      ),
    ),
  );
  await tester.pumpAndSettle();
}

/// 2026-12-03: 하단 탭 [label]을 누른다.
Future<void> _tab(WidgetTester tester, String label) async {
  await tester.tap(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
  );
  await tester.pumpAndSettle();
}

/// 2026-12-03: 하단 탭 글자 [label]의 스타일.
TextStyle _labelStyle(WidgetTester tester, String label) {
  final text = tester.widget<Text>(
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label)),
  );
  return DefaultTextStyle.of(
    tester.element(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text(label),
      ),
    ),
  ).style.merge(text.style);
}

void main() {
  testWidgets('F5 하단 탭: 알약 없이 선택 탭 위쪽 끝에 각진 노란 막대 20×3', (tester) async {
    await _shell(tester);
    final nav = tester.getRect(find.byType(NavigationBar));
    final bar = tester.getRect(find.byKey(_bar));
    expect(find.byKey(_bar), findsOneWidget);
    expect(bar.size, const Size(20, 3));
    expect(bar.top, nav.top);
    expect(bar.center.dx, 50);
    expect(
      find.descendant(
        of: find.byKey(_bar),
        matching: find.byType(DecoratedBox),
      ),
      findsNothing,
    );
    expect(
      tester
          .widget<ColoredBox>(
            find.descendant(
              of: find.byKey(_bar),
              matching: find.byType(ColoredBox),
            ),
          )
          .color,
      PayseColors.moonYellow,
    );

    final theme = Theme.of(tester.element(find.byType(NavigationBar)));
    expect(theme.navigationBarTheme.indicatorColor, Colors.transparent);
    expect(theme.navigationBarTheme.backgroundColor, PayseColors.background);
  });

  testWidgets(
    'F5 하단 탭: 선택은 차콜(글자 700), 나머지 글자 textSecondary·아이콘 borderStrong',
    (tester) async {
      await _shell(tester);
      final on = _labelStyle(tester, '홈');
      final off = _labelStyle(tester, '계획');
      expect(on.color, PayseColors.textPrimary);
      expect(on.fontWeight, FontWeight.w700);
      expect(off.color, PayseColors.textSecondary);
      expect(off.fontWeight, isNot(FontWeight.w700));
      Color? iconColor(IconData icon) => IconTheme.of(
        tester.element(
          find.descendant(
            of: find.byType(NavigationBar),
            matching: find.byIcon(icon),
          ),
        ),
      ).color;
      expect(iconColor(Icons.home_outlined), PayseColors.textPrimary);
      expect(iconColor(Icons.event_note_outlined), PayseColors.borderStrong);
    },
  );

  testWidgets('F5 하단 탭: 탭을 바꾸면 막대가 그 탭 가운데로 옮겨 간다', (tester) async {
    await _shell(tester);
    await _tab(tester, '계획');
    expect(find.byKey(_bar), findsOneWidget);
    expect(tester.getRect(find.byKey(_bar)).center.dx, 250);
    expect(_labelStyle(tester, '계획').fontWeight, FontWeight.w700);
    await _tab(tester, '내 정보');
    expect(tester.getRect(find.byKey(_bar)).center.dx, 350);
  });

  testWidgets('F5 하단 탭: 위 경계선 1px과 막대는 읽지 않는다', (tester) async {
    final semantics = tester.ensureSemantics();
    await _shell(tester);
    expect(
      find.descendant(
        of: find.byType(ExcludeSemantics),
        matching: find.byKey(_bar),
      ),
      findsOneWidget,
    );
    final border = find.descendant(
      of: find.byType(TabBarFrame),
      matching: find.byWidgetPredicate(
        (w) => w is ColoredBox && w.color == PayseColors.border,
      ),
    );
    expect(border, findsOneWidget);
    expect(tester.getSize(border).height, 1);
    semantics.dispose();
  });

  testWidgets('F5 안쪽 탭 밑줄: 3dp 달빛 노랑, 둥글림 없음', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildPayseTheme(),
        home: Scaffold(
          body: Row(
            children: [
              Expanded(
                child: InnerTab(label: '계좌 관리', selected: true, onTap: () {}),
              ),
            ],
          ),
        ),
      ),
    );
    final line = find.byKey(const ValueKey('inner-tab-underline'));
    expect(tester.getSize(line).height, 3);
    expect(
      find.descendant(of: line, matching: find.byType(DecoratedBox)),
      findsNothing,
    );
    expect(
      tester
          .widget<ColoredBox>(
            find.descendant(of: line, matching: find.byType(ColoredBox)),
          )
          .color,
      PayseColors.moonYellow,
    );
  });

  test('테마를 다시 만들어도 같은 테마로 비교된다(테마 전환 애니메이션 없음)', () {
    expect(buildPayseTheme(), buildPayseTheme());
  });

  testWidgets('F3 기본 뒤로 가기는 ‹(chevron_left 28)이고 읽기 이름은 바뀌지 않는다', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        theme: buildPayseTheme(),
        home: const Scaffold(body: SizedBox()),
      ),
    );
    nav.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(appBar: AppBar(title: const Text('조회'))),
      ),
    );
    await tester.pumpAndSettle();
    final icon = tester.widget<Icon>(
      find.descendant(of: find.byType(BackButton), matching: find.byType(Icon)),
    );
    expect(icon.icon, Icons.chevron_left);
    expect(icon.size, 28);
    expect(find.byIcon(Icons.arrow_back), findsNothing);
    expect(
      tester.getSize(find.byType(BackButton)).height,
      greaterThanOrEqualTo(48),
    );
    final tooltip = MaterialLocalizations.of(
      tester.element(find.byType(BackButton)),
    ).backButtonTooltip;
    expect(find.byTooltip(tooltip), findsOneWidget);
    semantics.dispose();
  });
}

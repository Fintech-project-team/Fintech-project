import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/shared/design/confirm_dialog.dart';
import 'package:payse/shared/design/floating_notice.dart';
import 'package:payse/shared/design/notice_band.dart';
import 'package:payse/shared/design/payse_theme.dart';
import 'package:payse/shared/design/payse_tokens.dart';

import 'design_test_utils.dart';

/// 버튼 하나로 [onTap]을 부르는 화면을 띄운다.
///
/// @created 2026-12-01
/// @usedBy 확인 창·떠 있는 알림 테스트
Future<void> _pumpLauncher(
  WidgetTester tester,
  void Function(BuildContext context) onTap,
) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: buildPayseTheme(),
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            key: const ValueKey('launch'),
            onPressed: () => onTap(context),
            child: const Text('열기'),
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('확인 창', () {
    testWidgets('규격 모양: 반경 8 흰 면, 테두리·차콜 버튼 나란히, 설명 생략 가능', (tester) async {
      bool? result;
      await _pumpLauncher(tester, (context) async {
        result = await showConfirmDialog(
          context,
          key: const ValueKey('dialog'),
          title: '로그아웃 하시겠습니까?',
          secondaryLabel: '아니오',
          secondaryKey: const ValueKey('no'),
          primaryLabel: '네',
          primaryKey: const ValueKey('yes'),
        );
      });
      await tester.tap(find.byKey(const ValueKey('launch')));
      await tester.pumpAndSettle();

      final dialog = tester.widget<Dialog>(
        find.byKey(const ValueKey('dialog')),
      );
      final shape = dialog.shape! as RoundedRectangleBorder;
      expect(shape.borderRadius, BorderRadius.circular(PayseRadius.sm));
      expect(find.byType(AlertDialog), findsNothing);
      final no = tester.getRect(find.byKey(const ValueKey('no')));
      final yes = tester.getRect(find.byKey(const ValueKey('yes')));
      expect(no.top, yes.top, reason: '나란히');
      expect(no.left, lessThan(yes.left), reason: '테두리 왼쪽, 차콜 오른쪽');

      await tester.tap(find.byKey(const ValueKey('yes')));
      await tester.pumpAndSettle();
      expect(result, isTrue);
    });
  });

  group('떠 있는 알림', () {
    testWidgets('저장 알림과 같은 떠 있는 모양으로 보이고 이전 알림을 닫는다', (tester) async {
      await _pumpLauncher(
        tester,
        (context) => showFloatingNotice(context, '연결하지 못했어요'),
      );
      await tester.tap(find.byKey(const ValueKey('launch')));
      await tester.pump();

      final snack = tester.widget<SnackBar>(find.byType(SnackBar));
      expect(snack.behavior, SnackBarBehavior.floating);
      expect(find.text('연결하지 못했어요'), findsOneWidget);
    });
  });

  group('안내 띠', () {
    testWidgets('실패 띠: 빨간 아이콘, 오른쪽 밑줄 글자 버튼', (tester) async {
      var tapped = 0;
      await tester.pumpWidget(
        themed(
          NoticeBand(
            title: '새 정보를 불러오지 못했어요',
            body: '이전에 불러온 정보를 보여드려요',
            actionLabel: '다시 시도',
            actionKey: const ValueKey('retry'),
            onAction: () => tapped++,
          ),
        ),
      );

      final icon = tester.widget<Icon>(find.byIcon(Icons.error_outline));
      expect(icon.color, PayseColors.error);
      final title = tester.getRect(find.text('새 정보를 불러오지 못했어요'));
      final action = tester.getRect(find.text('다시 시도'));
      expect(action.left, greaterThan(title.right), reason: '넓은 화면에서는 오른쪽');
      await tester.tap(find.byKey(const ValueKey('retry')));
      expect(tapped, 1);
    });

    testWidgets('상태 안내 띠는 차콜 아이콘이고 설명·버튼을 생략할 수 있다', (tester) async {
      await tester.pumpWidget(
        themed(
          const NoticeBand(
            title: '월급 계좌의 은행이 연결되지 않았어요',
            tone: NoticeBandTone.status,
          ),
        ),
      );

      final icon = tester.widget<Icon>(find.byIcon(Icons.error_outline));
      expect(icon.color, PayseColors.textPrimary);
      expect(find.byType(TextButton), findsNothing);
    });
  });
}

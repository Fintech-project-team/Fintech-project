import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:payse/shared/design/ko_text.dart';

import 'design_test_utils.dart';

const _joiner = '⁠';

void main() {
  group('keepKoreanWords', () {
    test('한글 어절 안에만 줄바꿈 금지 문자를 넣고 띄어쓰기는 그대로 둔다', () {
      expect(keepKoreanWords('계좌 잔액'), '계$_joiner좌 잔$_joiner액');
    });

    test('숫자가 든 어절(금액·날짜·건수)과 한글 없는 어절은 바꾸지 않는다', () {
      expect(keepKoreanWords('400,000원'), '400,000원');
      expect(keepKoreanWords('3장 10/22'), '3장 10/22');
      expect(keepKoreanWords('PAYSE'), 'PAYSE');
    });

    test('8자보다 긴 어절은 좁은 화면에서 넘치지 않게 그대로 둔다', () {
      expect(keepKoreanWords('가나다라마바사아자'), '가나다라마바사아자');
    });

    test('바꿀 것이 없으면 같은 문자열을 돌려준다', () {
      expect(keepKoreanWords('0원'), '0원');
      expect(keepKoreanWords('-'), '-');
    });
  });

  group('KoText', () {
    testWidgets('위젯 값과 화면 읽기 문장은 원문, 그린 글자에만 금지 문자가 들어간다', (tester) async {
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(themed(const KoText('아직 계산할 수 없어요')));

      expect(find.text('아직 계산할 수 없어요'), findsOneWidget);
      final drawn = tester.widget<RichText>(find.byType(RichText));
      expect(drawn.text.toPlainText(), contains(_joiner));
      expect(find.bySemanticsLabel('아직 계산할 수 없어요'), findsOneWidget);
      semantics.dispose();
    });

    testWidgets('좁은 폭·큰 글자에서 단어 중간이 아니라 띄어쓰기에서 줄이 바뀐다', (tester) async {
      await tester.pumpWidget(
        themed(
          const Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 150,
              child: KoText('계산에 포함한 계좌 잔액', textScaler: TextScaler.linear(2)),
            ),
          ),
        ),
      );

      final paragraph = tester.renderObject<RenderParagraph>(
        find.byType(RichText),
      );
      final text = paragraph.text.toPlainText();
      double top(String letter) {
        final at = text.indexOf(letter);
        return paragraph
            .getBoxesForSelection(
              TextSelection(baseOffset: at, extentOffset: at + 1),
            )
            .first
            .top;
      }

      expect(top('잔'), top('액'), reason: "'잔액'이 한 줄에 있다");
      expect(top('계'), lessThan(top('액')), reason: '좁은 폭에서 여러 줄');
    });
  });
}

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

/// 화면에 그려진 글자(RichText)에서 한글 줄바꿈 금지 문자(U+2060)를 뺀 문장을 반환한다.
///
/// @created 2026-12-01
/// @usedBy findDrawnText, findDrawnTextContaining
String _plain(RichText widget) => widget.text.toPlainText().replaceAll('⁠', '');

/// 그려진 글자(Text·Text.rich가 만든 RichText)가 [text]와 같은 위젯을 찾는다. `find.text(findRichText: true)`와 같되
/// KoText가 넣은 줄바꿈 금지 문자는 무시한다.
///
/// @created 2026-12-01
/// @usedBy 화면 위젯 테스트(Text.rich 문장 찾기)
Finder findDrawnText(String text) => find.byWidgetPredicate(
  (widget) => widget is RichText && _plain(widget) == text,
  description: 'drawn text "$text"',
);

/// 그려진 글자가 [text]를 포함하는 위젯을 찾는다. `find.textContaining(findRichText: true)`와 같되
/// KoText가 넣은 줄바꿈 금지 문자는 무시한다.
///
/// @created 2026-12-01
/// @usedBy 화면 위젯 테스트(Text.rich 문장 찾기)
Finder findDrawnTextContaining(String text) => find.byWidgetPredicate(
  (widget) => widget is RichText && _plain(widget).contains(text),
  description: 'drawn text containing "$text"',
);

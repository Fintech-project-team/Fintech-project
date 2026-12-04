import 'package:flutter/widgets.dart';

/// 어절 안 글자 사이에 넣어 줄바꿈을 막는 보이지 않는 문자(U+2060 WORD JOINER).
const String _wordJoiner = '\u2060';

/// 줄바꿈을 막을 어절의 최대 글자 수. 이보다 긴 어절은 좁은 화면에서 넘치지 않도록 그대로 둔다.
const int _maxProtectedLength = 8;

final RegExp _hangul = RegExp('[가-힣ㄱ-ㅎㅏ-ㅣ]');
final RegExp _eojeol = RegExp(r'\S+');
final RegExp _digit = RegExp('[0-9]');

/// 한글이 든 짧은 어절(2~8자)에서 한글 글자와 맞닿은 자리에 줄바꿈 금지 문자를 넣은 표시용 문자열을 반환한다.
/// 숫자가 든 어절(금액·날짜·건수)은 바꾸지 않는다.
/// 큰 글자에서 '잔/액', '없어/요'처럼 단어 중간에서 줄이 바뀌지 않게 한다(design.md 한글 줄바꿈).
/// 띄어쓰기 자리에서는 그대로 줄이 바뀐다. 원문·서버 값·검색·복사에는 쓰지 않고 화면 표시에만 쓴다.
///
/// @created 2026-12-01
/// @usedBy KoText.build
/// [text] 원문. 바꿀 어절이 없으면 같은 문자열을 그대로 반환한다.
String keepKoreanWords(String text) {
  if (!_hangul.hasMatch(text)) {
    return text;
  }
  return text.replaceAllMapped(_eojeol, (match) {
    final word = match[0]!;
    final letters = word.runes.toList();
    final protect =
        letters.length >= 2 &&
        letters.length <= _maxProtectedLength &&
        _hangul.hasMatch(word) &&
        !_digit.hasMatch(word) &&
        !word.contains(_wordJoiner);
    if (!protect) {
      return word;
    }
    final joined = StringBuffer(String.fromCharCode(letters.first));
    for (var i = 1; i < letters.length; i++) {
      final before = String.fromCharCode(letters[i - 1]);
      final after = String.fromCharCode(letters[i]);
      if (_hangul.hasMatch(before) || _hangul.hasMatch(after)) {
        joined.write(_wordJoiner);
      }
      joined.write(after);
    }
    return joined.toString();
  });
}

/// 한글 어절 중간에서 줄이 바뀌지 않는 글자. [Text]와 같은 인자를 받으며, 그릴 때만 [keepKoreanWords]로 바꾼
/// 문자열을 쓴다. 위젯의 [data]와 화면 읽기 도구가 읽는 문장은 원문 그대로다.
///
/// @created 2026-12-01
/// @usedBy 앱 화면의 글자 표시 전반(HomeScreen, PlanScreen, ConnectionReviewScreen 외 다수)
class KoText extends Text {
  /// [Text]와 같은 인자로 만든다.
  ///
  /// @created 2026-12-01
  /// @usedBy 앱 화면의 글자 표시 전반
  const KoText(
    super.data, {
    super.key,
    super.style,
    super.strutStyle,
    super.textAlign,
    super.textDirection,
    super.locale,
    super.softWrap,
    super.overflow,
    super.textScaler,
    super.maxLines,
    super.semanticsLabel,
    super.semanticsIdentifier,
    super.textWidthBasis,
    super.textHeightBehavior,
    super.selectionColor,
  });

  /// 줄바꿈을 막은 문자열로 글자를 그린다. 바꿀 어절이 없으면 [Text]와 똑같이 그린다. 찾기·테스트에서 보이는
  /// 글자 위젯은 원문을 가진 이 위젯 하나뿐이다.
  /// 화면 읽기 도구에는 줄바꿈 금지 문자가 없는 원문을 준다.
  ///
  /// @created 2026-12-01
  /// @usedBy Flutter 위젯 트리
  @override
  Widget build(BuildContext context) {
    final source = data!;
    final shown = keepKoreanWords(source);
    if (identical(shown, source) || shown == source) {
      return super.build(context);
    }
    final display = Text(
      shown,
      style: style,
      strutStyle: strutStyle,
      textAlign: textAlign,
      textDirection: textDirection,
      locale: locale,
      softWrap: softWrap,
      overflow: overflow,
      textScaler: textScaler,
      maxLines: maxLines,
      semanticsLabel: semanticsLabel ?? source,
      semanticsIdentifier: semanticsIdentifier,
      textWidthBasis: textWidthBasis,
      textHeightBehavior: textHeightBehavior,
      selectionColor: selectionColor,
    );
    // 위젯 트리에 글자 위젯을 하나 더 두지 않도록 바꾼 문자열의 Text가 만드는 결과를 이 자리에서 바로 쓴다.
    return display.build(context);
  }
}

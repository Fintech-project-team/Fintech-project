import 'package:flutter/material.dart';

import 'ko_text.dart';
import 'payse_tokens.dart';

/// 화면 아래에서 띄워 보이는 차콜 알림을 만든다. 저장 성공 알림과 같은 모양(떠 있음, 좌우 16·아래 12dp 여백)이다.
///
/// @created 2026-12-01
/// @usedBy showFloatingNotice
/// [action] 오른쪽 글자 행동. null이면 문장만 보인다.
/// @modified 2026-12-01 - 한글 단어 중간 줄바꿈을 막는 KoText로 글자를 그림
SnackBar floatingNotice(String message, {Key? key, SnackBarAction? action}) =>
    SnackBar(
      key: key,
      content: KoText(message),
      action: action,
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.fromLTRB(
        PayseSpace.x4,
        0,
        PayseSpace.x4,
        PayseSpace.x3,
      ),
    );

/// [context]의 알림 영역에 떠 있는 차콜 알림으로 [message]를 보인다. 이전 알림은 닫는다.
///
/// @created 2026-12-01
/// @usedBy _LogoutActionState._logout, _StorageFailedState._clear, _SignupFlowState._notify 외 2곳
/// 알림 영역이 없으면 아무것도 하지 않는다.
void showFloatingNotice(BuildContext context, String message, {Key? key}) {
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(floatingNotice(message, key: key));
}

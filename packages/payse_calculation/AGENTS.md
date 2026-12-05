# payse_calculation Dart 개발 규칙

이 패키지의 Dart 코드는 [모바일 Dart 개발 규칙](../../apps/mobile/AGENTS.md)의 문서 주석, 명명과 로직 가독성(긴 식과 평가 순서 포함), 문자열·상수, 포맷·개행, 린트·자동 검사 규칙을 따른다. 규칙 본문은 이 파일에 복사하지 않는다.

1. 순수 계산 패키지이므로 화면 전용 항목은 적용하지 않는다: 문서 주석 표의 Flutter 재정의 행, 화면 콜백(`onPressed`·`addListener`·`addPostFrameCallback`) 예시, `await` 뒤 `mounted`·`dispose` 확인, `build` 관련 규칙, 위젯 분리, 디자인 토큰, 화면 문구.
2. 콜백·`Future.then` 등 나중에 실행할 식을 정리 과정에서 미리 실행하지 않는다는 원칙과 `Future` 생성·`await` 순서 유지는 이 패키지에도 적용한다.
3. 계산 입력·결과 계약은 [패키지 상세](docs/README.md)와 [계산 규칙](../../docs/calculation-rules.md)을 따른다. 금액은 원화 정수이며 Flutter·화면 패키지를 import하지 않는다.
4. `@usedBy`에는 패키지 안의 호출처와 함께 앱 쪽 주요 호출처를 적는다. 앱 쪽 호출이 새로 생기면 모바일 규칙의 사용처 갱신 절차를 따른다.

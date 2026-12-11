# 최근 1년 순소비 집계

기준은 `docs/calculation-rules.md`의 **연간 소비와 반복 후보**, `docs/data-model.md` 9절 ConsumptionResult다. 이 문서는 `aggregateAnnualSpending`이 그 기준을 어떻게 구현했는지와 2026-12-10 결정(D1~D4)만 적는다. 규칙 버전은 `PAYSE-SPENDING-1`이다.

## 입력

`AnnualSpendingInput`은 같은 스냅샷의 `CalculationContext`, 동의·연결한 전체 계좌·카드 ID, 거래(`SpendingTransaction`), 관계(`SpendingRelation`: `cardAccountPair`·`internalTransfer`), 수단별 조회 구간(`SpendingCoverage`)을 받는다. 홈 선택 계좌와 독립이다. 기기 시각·네트워크·DB를 읽지 않는다.

- 기간 밖 원구매처럼 확보한 관련 거래도 `transactions`에 넣는다. 목록에 없는 원거래 ID는 확보하지 못한 것으로 본다.
- 중복 거래 ID, 연결 밖 수단의 거래·조회 구간, asOf 업무일보다 늦은 원천 날짜는 입력 오류다.
- 체크카드 짝 관계의 양쪽을 모두 확보했는데 카드 구매가 없으면 입력 오류다.
- `bookingDate`(계좌 입출금 기장일)는 소비 날짜로 쓰지 않고 그 달 원천 거래를 확보했는지 판정하는 데만 쓴다.
- 계좌 기록(`accountEntry`)의 상태는 posted·unknown만 받는다. approved·cancelled는 입력 오류다(`docs/data-model.md` Transaction.status).
- Snapshot을 이 입력으로 바꾸는 변환은 앱 쪽(#60) 몫이다.

## 처리 순서(D1)

1. `internalTransfer` 관계가 있는 거래는 분류와 상관없이 양쪽 모두 뺀다.
2. `cardAccountPair` 관계의 계좌 출금은 카드 구매 한 건으로 합친다. 근거 ID에 두 거래를 모두 남긴다. 계좌 출금만 확보하고 카드 구매를 확보하지 못한 짝은 세지 않고 `unresolvedPair`로 확인 필요에 둔다.
3. 카드대금·이체·수입으로 분류된 계좌 기록은 소비가 아니다.
4. 남은 계좌 출금 중 분류가 없는 것만 확인 필요(`unclassified`)로 돌려주고 순소비에 넣지 않는다. 카드 구매는 분류가 없어도 소비로 센다.

관계 근거가 없으면 금액·날짜가 같아도 짝짓지 않는다. 화면의 '분류 확인 필요' 건수·합계는 `unclassifiedCount`·`unclassifiedKrw`(월별·연간)를 그대로 쓴다. 다른 확인 사유는 여기에 섞이지 않는다.

## 날짜 근거(D2)

| 거래                  | 적용일                                                | `dateBasis`          |
| --------------------- | ----------------------------------------------------- | -------------------- |
| 계좌 직접 출금        | 출금일(그 거래의 사용일)                              | `purchase`           |
| 카드 구매             | 이용일                                                | `purchase`           |
| 이용일 없는 카드 구매 | 체크카드 짝 계좌 출금일(카드 자체 출금일은 쓰지 않음) | `withdrawalFallback` |
| 카드 환불             | 환불 반영일, 음수                                     | `refund`             |

`withdrawalFallbackEntries`는 출금일로 대신 센 항목만 모은다. 날짜를 하나도 알 수 없으면 확인 필요(`unknownDate`)이며 어느 달에도 넣지 않는다.

## 취소와 환불

- 원거래를 확보하고 상태가 미확인이 아닌 승인 취소는 원구매 금액에서 뺀다. 원천은 확정된 승인 취소를 `status=cancelled`로 준다. 취소 자체를 음수로 넣지 않는다. 부분 취소는 남은 금액만 원구매 날짜에 세고, 그 항목의 근거 ID에 취소 거래를 함께 넣는다.
- 원구매를 확보한 상태 미확인 취소는 원구매에서 빼지 않고 취소일 달에 `unknownStatus`로 확인 필요다. 원구매 항목에는 `unconfirmedIds`로 그 취소를 표시해 원구매 달도 `partial`로 둔다.
- 원거래 ID가 없는 취소는 `unlinkedCancellation`, ID는 있지만 확보하지 못한 취소는 `unresolvedOriginal`로 상태와 상관없이 확인 필요이며(상태 미확인이어도 이 사유가 먼저다) 그 달은 `partial`이다.
- 환불은 분류와 상관없이 반영일에 한 번 음수로 넣고 원구매는 지우지 않는다. 순소비는 음수일 수 있다.
- 원거래 ID가 없는 환불은 `unlinkedRefund`, 확보하지 못한 환불은 `unresolvedOriginal`로도 남겨 그 달과 연간을 `partial`로 둔다. 이 확인 항목은 `countedInNet=true`이며 금액이 순소비에 이미 들어 있으므로 화면은 다시 빼지 않는다.
- 상태가 unknown인 구매·환불은 `unknownStatus`로 확인 필요, cancelled 구매는 넣지 않는다.

## 기간·월·누락(D4)

- 분석 기간은 `(asOf−달력 1년, asOf]`이고 없는 2월 29일은 그달 말일이다. asOf가 월 중간이면 달력 월 13개가 나오며 양 끝 달에 `partialMonth`를 붙인다.
- 수단별로 완전 조회 구간이 덮지 못한 날짜를 `SpendingGap`(양 끝 포함)으로 연간·월별에 돌려준다.
- 그 달의 분석 날짜 전체를 모든 수단이 완전 조회하지 못했고 그 달 날짜의 원천 거래를 하나도 확보하지 못했으면 금액 null·`unavailable`(0원 아님)이다. 부분 조회로라도 원천 거래를 확보했거나(취소로 상쇄돼 0원이어도) 일부 수단만 빠졌거나 확인 필요가 있으면 확보분 합계와 `partial`, 완전 조회 후 소비가 없으면 0원·`complete`다.
- 연간 금액은 금액이 있는 달의 합이다. 모든 달이 null이면 null이다. 날짜 미상 확인 필요가 있으면 연간은 `partial`이다.

## 결과

`AnnualSpending`은 계산 기준, 기간(시작 제외·종료 포함), 대상 수단, 연간 순소비·완전성, 월별 결과, 확인 필요, 누락을 담는다. 월별 항목(`SpendingEntry`)은 대표 거래 ID, 부호 있는 반영액, 적용일, `dateBasis`, 근거 거래 ID를 갖는다. 같은 입력이면 같은 순서의 같은 결과이며, 결과는 메모리 객체로 저장하지 않는다.

## 범위 밖

수입 집계, 소비 카테고리·업종 추정, 하루 평균·권장 생활비, LLM 해석, 분류 수정 화면(#33)은 이 함수에 없다. TC-C05의 '수입으로 집계하지 않음'은 수입 집계를 만들 때 검증한다.

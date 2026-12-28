/// 2026-12-15: 반복 후보 용도 표시명(apps/ai/contracts/meaning-policy.json PAYSE-MEANING-1의 code → label).
/// 기준표가 바뀌면 test/data/recurring_meaning_labels_test.dart가 실패하므로 이 표를 함께 고친다.
const String recurringMeaningPolicyVersion = 'PAYSE-MEANING-1';

/// 2026-12-15: 의미 코드별 표시명. AI가 지은 이름 대신 이 표시명을 이름 칸에 먼저 채운다.
const Map<String, String> recurringMeaningLabels = {
  'salary': '급여',
  'bonus': '상여·성과급',
  'business_receipt': '사업·용역 대금',
  'pension': '연금 수령',
  'public_benefit': '공적 지원금·급여',
  'interest': '예금 등 이자 수령',
  'dividend': '배당금 수령',
  'loan_proceeds': '대출 실행금',
  'personal_transfer': '개인 간 송금',
  'reimbursement': '대납·경비 정산금',
  'deposit_return': '보증금 반환',
  'investment_redemption': '투자 원금 회수',
  'asset_sale': '물품·자산 매각 대금',
  'rent': '주거 임차료',
  'housing_management': '주거 관리비',
  'utility': '전기·가스·수도 요금',
  'telecom': '통신 요금',
  'insurance': '보험료',
  'loan_repayment': '대출 상환',
  'tax_public_charge': '세금·공적 부담금',
  'education': '교육비',
  'medical': '의료·의약 비용',
  'groceries': '식재료·장보기',
  'dining': '외식·음료',
  'retail': '일반 물품 구매',
  'transport': '대중교통·택시',
  'vehicle_cost': '차량 유지·이용 비용',
  'subscription': '서비스 정기 구독',
  'donation': '기부금',
  'bank_fee': '금융 수수료',
  'self_transfer': '본인 계좌 간 이체',
  'savings_transfer': '저축 계좌로 자금 이동',
  'card_bill_payment': '카드 청구대금 납부',
  'cash_withdrawal': '현금 인출',
  'cash_deposit': '현금 입금',
  'cancellation': '카드 승인 취소',
  'refund': '카드 환불',
  'account_refund': '계좌로 받은 이용대금 반환',
  'deposit_maturity': '예금 원금 회수',
  'deposit_payment': '반환 조건부 보증금 납부',
  'lodging': '숙박비',
};

/// 2026-12-15: 의미 코드 [code]의 표시명. 표에 없거나 null이면 null이다(원래 거래명을 쓴다).
String? recurringMeaningLabel(String? code) =>
    code == null ? null : recurringMeaningLabels[code];

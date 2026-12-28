-- 2026-12-26. 007 적용 후 관리자 실행. 원천 또는 분석 결과와 수령 확인을 분리한다.
\set ON_ERROR_STOP on

BEGIN;

-- 기록이 정정돼도 사용자가 마지막으로 확인한 회차와 검토 필요 여부를 유지한다.
CREATE TABLE payse.salary_receipt_confirmations (
  user_id uuid NOT NULL REFERENCES payse.users(id) ON DELETE CASCADE,
  pay_month text NOT NULL CHECK (
    pay_month ~ '^[0-9]{4}-(0[1-9]|1[0-2])$'
    AND left(pay_month, 4) <> '0000'
  ),
  confirmation text NOT NULL CHECK (confirmation IN ('confirmed', 'partial', 'cancelled')),
  source_version text NOT NULL,
  confirmed_at timestamptz NOT NULL DEFAULT CURRENT_TIMESTAMP,
  PRIMARY KEY (user_id, pay_month)
);

-- 원천 재적재 시 외래 키로 거래 삭제를 가로막지 않는다. 공개 전에 근거를 다시 대조한다.
CREATE TABLE payse.salary_receipt_transactions (
  user_id uuid NOT NULL,
  pay_month text NOT NULL,
  transaction_id uuid NOT NULL,
  facts_hash text NOT NULL,
  PRIMARY KEY (user_id, transaction_id),
  FOREIGN KEY (user_id, pay_month)
    REFERENCES payse.salary_receipt_confirmations(user_id, pay_month) ON DELETE CASCADE
);

ALTER TABLE payse.salary_receipt_confirmations ENABLE ROW LEVEL SECURITY;

ALTER TABLE payse.salary_receipt_confirmations FORCE ROW LEVEL SECURITY;

CREATE POLICY own_rows ON payse.salary_receipt_confirmations
  USING (user_id = nullif(current_setting('payse.user_id', true), '')::uuid)
  WITH CHECK (user_id = nullif(current_setting('payse.user_id', true), '')::uuid);

ALTER TABLE payse.salary_receipt_transactions ENABLE ROW LEVEL SECURITY;

ALTER TABLE payse.salary_receipt_transactions FORCE ROW LEVEL SECURITY;

CREATE POLICY own_rows ON payse.salary_receipt_transactions
  USING (user_id = nullif(current_setting('payse.user_id', true), '')::uuid)
  WITH CHECK (user_id = nullif(current_setting('payse.user_id', true), '')::uuid);

REVOKE ALL ON payse.salary_receipt_confirmations, payse.salary_receipt_transactions FROM PUBLIC;

GRANT SELECT, INSERT, DELETE ON payse.salary_receipt_confirmations TO payse_runtime;

GRANT SELECT, INSERT ON payse.salary_receipt_transactions TO payse_runtime;

COMMIT;

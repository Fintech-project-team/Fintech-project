package com.payse.api.analysis.service;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import org.junit.jupiter.api.Test;
import tools.jackson.databind.node.ObjectNode;

/**
 * 최초 연결에서 근거가 부족한 요청은 묶음 대기를 유지한다.
 * @created 2026-12-22
 * @usedBy JUnit
 */
class InitialAnalysisPriorityTest {
    private final ObjectNode source = (ObjectNode) AnalysisJson.JSON.readTree("""
        {
          "asOf":"2026-11-05T12:00:00+09:00","sourceVersion":"v1","dataVersion":"1",
          "coverage":[{"targetId":"a","status":"complete",
            "coveredRanges":[{"start":"2026-08-06","end":"2026-11-05"}]}],
          "settings":{"salary":{"salaryAccountId":"a","receiptEvidence":[
            {"confirmation":"confirmed","transactionIds":["p"]}]}},
          "transactions":[
            {"transactionId":"p","recordKind":"account_entry","direction":"in",
             "bookingDate":"2026-10-15","accountId":"a","status":"posted","balanceReflected":true},
            {"transactionId":"x","recordKind":"account_entry","direction":"out","amountKRW":90,
             "withdrawalDate":"2026-08-31","merchantName":"통신","status":"posted","accountId":"a"},
            {"transactionId":"y","recordKind":"account_entry","direction":"out","amountKRW":100,
             "withdrawalDate":"2026-09-30","merchantName":"통신","status":"posted","accountId":"a"},
            {"transactionId":"z","recordKind":"account_entry","direction":"out","amountKRW":110,
             "withdrawalDate":"2026-10-31","merchantName":"통신","status":"posted","accountId":"a"}
          ]
        }
        """);
    private final ObjectNode request = (ObjectNode) AnalysisJson.JSON.readTree("""
        {"triggerKind":"A","semanticTaskKind":"recurringMeaning",
         "context":{"asOf":"2026-11-05T12:00:00+09:00","sourceVersion":"v1","dataVersion":"1"},
         "items":[{"evidenceTransactionIds":["z","x","y"]}]}
        """);

    /**
     * 말일 보정과 중앙값 경계를 포함하고 일반 갱신·과거 버전은 제외한다.
     * @created 2026-12-22
     * @usedBy JUnit
     */
    @Test
    void requiresInitialTriggerAndCurrentSource() {
        assertTrue(InitialAnalysisPriority.eligible(source, request));
        for (String trigger : new String[] {"B", "recovery"}) {
            assertFalse(InitialAnalysisPriority.eligible(source, request.put("triggerKind", trigger)));
        }
        request.put("triggerKind", "A");
        source.put("dataVersion", "2");
        assertFalse(InitialAnalysisPriority.eligible(source, request));
    }

    /**
     * 동일 수단·이름·날짜·금액 및 확정 원천 중 하나라도 다르면 일반 대기로 보낸다.
     * @created 2026-12-22
     * @usedBy JUnit
     */
    @Test
    void rejectsFabricatedOrIncompleteRecurringEvidence() {
        for (var change : new String[][] {
            {"accountId", "b"}, {"merchantName", "다른 상호"}, {"withdrawalDate", "2026-10-03"},
            {"withdrawalDate", "2026-09-29"}, {"withdrawalDate", "2026-08-05"},
            {"status", "pending"}, {"payseTransactionType", "internal_transfer"},
            {"payseTransactionType", "card_payment"}, {"direction", "in"}
        }) {
            ObjectNode changed = source.deepCopy();
            ((ObjectNode) changed.at("/transactions/3")).put(change[0], change[1]);
            assertFalse(InitialAnalysisPriority.eligible(changed, request));
        }
        ((ObjectNode) source.at("/transactions/3")).put("amountKRW", 111);
        assertFalse(InitialAnalysisPriority.eligible(source, request));
        ((ObjectNode) source.at("/transactions/3")).put("amountKRW", 110);
        ((ObjectNode) source.at("/coverage/0")).put("status", "partial");
        assertFalse(InitialAnalysisPriority.eligible(source, request));
    }

    /**
     * 카드 승인 세 건도 환불·취소 근거나 모순되는 항목이 끼면 우선권이 없다.
     * @created 2026-12-22
     * @usedBy JUnit
     */
    @Test
    void rejectsReversalAndMixedBatch() {
        for (int i = 1; i <= 3; i++) {
            ObjectNode row = (ObjectNode) source.at("/transactions/" + i);
            row.put("recordKind", "card_purchase").put("cardId", "a").put("status", "approved");
            row.set("purchaseDate", row.remove("withdrawalDate"));
        }
        assertTrue(InitialAnalysisPriority.eligible(source, request));
        ObjectNode mixed = request.deepCopy();
        mixed.withArray("items").addObject().putArray("evidenceTransactionIds").add("p");
        assertFalse(InitialAnalysisPriority.eligible(source, mixed));
        source.withArray("transactions").addObject().put("transactionId", "refund")
            .put("originalTransactionId", "z");
        assertFalse(InitialAnalysisPriority.eligible(source, request));
    }

    /**
     * 입금 적요나 금액만으로 우선 처리하지 않고 서버가 보유한 급여 근거와 계좌를 확인한다.
     * @created 2026-12-22
     * @usedBy JUnit
     */
    @Test
    void salaryRequiresMatchedReceiptAndAccount() {
        request.put("semanticTaskKind", "transactionMeaning");
        ((ObjectNode) request.at("/items/0")).putArray("evidenceTransactionIds").add("p");
        assertTrue(InitialAnalysisPriority.eligible(source, request));
        ObjectNode row = (ObjectNode) source.at("/transactions/0");
        row.put("accountId", "b");
        assertFalse(InitialAnalysisPriority.eligible(source, request));
        row.put("accountId", "a");
        ((ObjectNode) source.at("/settings/salary/receiptEvidence/0")).put("confirmation", "unknown");
        assertFalse(InitialAnalysisPriority.eligible(source, request));
    }
}

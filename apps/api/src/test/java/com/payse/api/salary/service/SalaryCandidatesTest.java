package com.payse.api.salary.service;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import java.util.Set;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * 처음 연결한 계좌에서 후보 추천과 실제 제출 대상 검사를 함께 검증한다.
 * @created 2026-12-26
 * @usedBy JUnit
 */
class SalaryCandidatesTest {

    private final JsonMapper json = JsonMapper.builder().build();
    private final ObjectNode source = (ObjectNode) json.readTree("""
        {
          "asOf":"2026-11-05T12:00:00+09:00",
          "institutionLinks":[{"institutionCode":"a","disconnectedAt":null}],
          "accounts":[
            {"accountId":"a1","institutionCode":"a","asOf":"2026-11-05T03:00:00Z"},
            {"accountId":"a2","institutionCode":"a","asOf":"2026-11-05T03:00:00Z"}
          ],
          "settings":{"salary":{"receiptEvidence":[]}},
          "transactions":[]
        }
        """);

    /**
     * 계좌·원천·반영 기준을 갖춘 입금을 만든다.
     * @created 2026-12-26
     * @usedBy 후보 기준과 예외 검사
     */
    private ObjectNode credit(String id, String date, int amount) {
        return source.withArray("transactions").addObject()
            .put("transactionId", id).put("bookingDate", date).put("amountKRW", amount)
            .put("accountId", "a1").put("recordKind", "account_entry")
            .put("direction", "in").put("status", "posted").put("merchantName", "가온")
            .put("balanceReflected", true).put("reflectionReason", "reflected");
    }

    /**
     * 매번 현재 원천에서 후보를 계산한다.
     * @created 2026-12-26
     * @usedBy 후보 기준과 예외 검사
     */
    private ArrayNode choices() {
        var result = json.createArrayNode();
        new SalaryCandidates(new SalaryCredits(source), Set.of()).export(result);
        return result;
    }

    /**
     * 다른 월의 날짜·금액 경계를 포함한다. 원천을 받은 당일보다 미래는 제외한다.
     * @created 2026-12-26
     * @usedBy JUnit
     */
    @Test
    void recurringBoundary() {
        var previous = credit("prev", "2026-09-12", 105000);
        credit("now", "2026-10-15", 100000);
        assertEquals("now", choices().at("/0/targetTransactionId").asString());
        previous.put("amountKRW", 105001);
        assertTrue(choices().isEmpty());
        previous.put("amountKRW", 100000).put("bookingDate", "2026-09-11");
        assertTrue(choices().isEmpty());
        previous.put("bookingDate", "2026-10-14");
        assertTrue(choices().isEmpty());
        previous.put("bookingDate", "2026-08-05").put("description", "급여");
        assertTrue(choices().isEmpty());
        previous.put("bookingDate", "2026-11-06");
        assertTrue(choices().isEmpty());
    }

    /**
     * 같은 날의 본인 계좌 출금 짝은 우선 추천에서만 제외한다.
     * @created 2026-12-26
     * @usedBy JUnit
     */
    @Test
    void possibleTransfer() {
        credit("prev", "2026-09-15", 100000);
        credit("now", "2026-10-15", 100000);
        credit("debit", "2026-10-15", 100000).put("accountId", "a2").put("direction", "out");
        assertTrue(choices().isEmpty());
    }

    /**
     * 최초 급여 한 건과 혼동하기 쉬운 메모, 정정, 숨긴 계좌, 미반영을 구별한다.
     * @created 2026-12-26
     * @usedBy JUnit
     */
    @Test
    void ambiguousEvidence() {
        var row = credit("now", "2026-10-15", 100000).put("description", "실업급여");
        assertTrue(choices().isEmpty());
        row.put("description", "급여").put("balanceReflected", false);
        assertTrue(choices().isEmpty());
        row.put("balanceReflected", true).put("accountId", "hidden");
        assertTrue(choices().isEmpty());
        row.put("accountId", "a1");
        assertEquals(1, choices().size());
        source.withArray("transactions").addObject().put("originalTransactionId", "now")
            .put("transactionId", "reversal");
        assertTrue(choices().isEmpty());
    }

    /**
     * 접수한 근거의 과거 거래를 제출 대상으로 바꾸거나 임의 거래를 끼우면 제외한다.
     * @created 2026-12-26
     * @usedBy JUnit
     */
    @Test
    void bindSubmittedTarget() {
        credit("prev", "2026-09-15", 100000);
        credit("now", "2026-10-15", 100000);
        var service = new SalaryCandidates(new SalaryCredits(source), Set.of());
        var items = choices();
        assertTrue(service.matches(items, false));
        assertTrue(service.matches(items, true));
        ((ObjectNode) items.get(0)).put("targetTransactionId", "prev");
        assertFalse(service.matches(items, true));
        ((ArrayNode) items.at("/0/evidenceTransactionIds")).add("another");
        assertFalse(service.matches(items, false));
    }

    /**
     * 우선 대상은 세 건까지이고 원천의 확정 거래와 사용자 확인은 후보에서 제외한다.
     * @created 2026-12-26
     * @usedBy JUnit
     */
    @Test
    void atMostThree() {
        for (String id : Set.of("a", "b", "c", "d")) {
            credit(id, "2026-10-15", 100000).put("merchantName", id).put("description", "월급");
        }
        var items = choices();
        assertEquals(3, items.size());
        assertEquals("a", items.at("/0/targetTransactionId").asString());
        var service = new SalaryCandidates(new SalaryCredits(source), Set.of());
        assertTrue(service.matches(items, true));
        items.addObject().putArray("evidenceTransactionIds").add("d");
        assertFalse(service.matches(items, false));
        ((ArrayNode) source.at("/settings/salary/receiptEvidence")).addObject()
            .put("confirmation", "confirmed").put("payMonth", "2026-10")
            .putArray("transactionIds").add("b");
        var filtered = json.createArrayNode();
        new SalaryCandidates(new SalaryCredits(source), Set.of("a")).export(filtered);
        assertEquals(2, filtered.size());
        assertEquals("c", filtered.at("/0/targetTransactionId").asString());
    }
}

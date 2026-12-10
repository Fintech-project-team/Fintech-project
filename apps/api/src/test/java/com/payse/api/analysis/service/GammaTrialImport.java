package com.payse.api.analysis.service;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.payse.api.ApiTestConstants.FinanceFields;
import com.payse.api.ApiTestConstants.FinanceHttp;
import com.payse.api.ApiTestConstants.FinancePaths;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * 미연결 감마가 금융 API로 가져온 1년치 거래와 DB 제공 원천의 일치를 확인한다.
 * @created 2026-11-30
 * @usedBy GammaLiveTest.verifiesLiveAnalysisAndEncryptedRecovery
 */
final class GammaTrialImport {
    private final GammaLiveTest api;
    private final String token;

    /**
     * 이 시험 서버의 인증 세션으로만 금융 API에 접근한다.
     * @created 2026-11-30
     * @usedBy GammaLiveTest.verifiesLiveAnalysisAndEncryptedRecovery
     */
    GammaTrialImport(GammaLiveTest api, String token) {
        this.api = api;
        this.token = token;
    }

    /**
     * 두 쓰기를 실제 API로 수행하고 동일한 요청의 재전송 영수증을 확인한다.
     * @created 2026-11-30
     * @usedBy run
     */
    private JsonNode write(String method, String path, ObjectNode command, JsonNode snapshot)
        throws Exception {
        command.set(FinanceFields.EXPECTED_DATA_VERSION, snapshot.get(FinanceFields.DATA_VERSION));
        command.set(FinanceFields.RULE_VERSION, snapshot.get(FinanceFields.RULE_VERSION));
        command.put(FinanceFields.IDEMPOTENCY_KEY, UUID.randomUUID().toString());
        JsonNode first = api.send(method, path, command, token, 200);
        JsonNode replay = api.send(method, path, command, token, 200);
        assertTrue(replay.path(FinanceFields.REPLAYED).asBoolean());
        assertEquals(first.get(FinanceFields.RECEIPT), replay.get(FinanceFields.RECEIPT));
        return first.get(FinanceFields.SNAPSHOT);
    }

    /**
     * 기관 연결, 사용 계좌 선택, 동기화된 모든 페이지의 소유권과 원천 거래를 확인한다.
     * @created 2026-11-30
     * @usedBy GammaLiveTest.verifiesLiveAnalysisAndEncryptedRecovery
     */
    void run(JsonNode frozen, ObjectNode metrics) throws Exception {
        long start = System.nanoTime();
        JsonNode first = api.send(FinanceHttp.GET, FinancePaths.SNAPSHOT_PATH, null, token, 200);
        assertTrue(first.path(FinanceFields.INSTITUTION_LINKS).isEmpty());
        assertFalse(first.has(FinanceFields.ACCOUNTS));
        var connect = AnalysisJson.JSON.createObjectNode();
        var codes = connect.putArray(FinanceFields.INSTITUTION_CODES);
        first.path(FinanceFields.INSTITUTIONS).forEach(bank -> codes.add(bank.get(FinanceFields.CODE)));
        assertEquals(9, codes.size());
        JsonNode linked = write(FinanceHttp.POST, FinancePaths.INSTITUTION_LINKS_PATH, connect, first);
        assertEquals(9, linked.path(FinanceFields.INSTITUTION_LINKS).size());
        assertEquals(9, linked.path(FinanceFields.ACCOUNTS).size());
        assertEquals(4, linked.path(FinanceFields.CARDS).size());

        var choose = AnalysisJson.JSON.createObjectNode();
        var selection = choose.putArray(FinanceFields.ACCOUNT_IDS);
        for (JsonNode account : linked.path(FinanceFields.ACCOUNTS)) {
            assertFalse(account.path(FinanceFields.INCLUDED).asBoolean());
            if (account.path(FinanceFields.SOURCE_REF).asString().matches("fixture/gamma/account/[0-5]")) {
                selection.add(account.get(FinanceFields.ACCOUNT_ID));
            }
        }
        assertEquals(6, selection.size());
        JsonNode selected = write(FinanceHttp.PATCH, FinancePaths.ACCOUNT_SELECTION_PATH, choose, linked);
        assertEquals(6L, selected.path(FinanceFields.ACCOUNTS).valueStream()
            .filter(account -> account.path(FinanceFields.INCLUDED).asBoolean()).count());

        var end = OffsetDateTime.parse(selected.path(FinanceFields.AS_OF).asString())
            .atZoneSameInstant(ZoneOffset.ofHours(9)).toLocalDate();
        String period = FinancePaths.TRANSACTIONS_PATH + "?startDate=" + end.minusDays(364)
            + "&endDate=" + end;
        String path = period;
        Map<String, JsonNode> expected = new HashMap<>();
        frozen.path(FinanceFields.TRANSACTIONS).forEach(row ->
            expected.put(row.get(FinanceFields.TRANSACTION_ID).asString(), row));
        assertEquals(1825, expected.size());
        Set<String> received = new HashSet<>();
        Set<String> cursors = new HashSet<>();
        int pages = 0;
        while (true) {
            JsonNode page = api.send(FinanceHttp.GET, path, null, token, 200);
            for (String field : List.of(FinanceFields.USER_ID, FinanceFields.SOURCE_VERSION,
                FinanceFields.DATA_VERSION, FinanceFields.AS_OF, FinanceFields.RULE_VERSION)) {
                assertEquals(selected.get(field), page.get(field));
            }
            for (JsonNode row : page.path(FinanceFields.TRANSACTIONS)) {
                String id = row.get(FinanceFields.TRANSACTION_ID).asString();
                assertTrue(received.add(id) && expected.containsKey(id));
                for (String field : List.of("recordKind", "direction", "amountKRW", "status",
                    "merchantName", "description", "accountId", "cardId", "originalTransactionId",
                    "purchaseDate", "bookingDate", "withdrawalDate", "refundDate", "cancellationDate")) {
                    assertTrue(expected.get(id).get(field).equals(row.get(field)), field);
                }
            }
            pages++;
            JsonNode cursor = page.path(FinanceFields.PAGE).get(FinanceFields.NEXT_CURSOR);
            if (cursor.isNull()) {
                break;
            }
            assertTrue(cursors.add(cursor.asString()) && pages < 100);
            path = period + "&cursor=" + cursor.asString();
        }
        assertTrue(expected.keySet().equals(received), "Annual transaction set differs");
        metrics.put("unlinkedAtLogin", true).put("institutions", codes.size())
            .put("accounts", 9).put("cards", 4).put("selected", selection.size())
            .put("pages", pages).put("transactions", received.size())
            .put("elapsedMillis", (System.nanoTime() - start) / 1_000_000);
    }
}

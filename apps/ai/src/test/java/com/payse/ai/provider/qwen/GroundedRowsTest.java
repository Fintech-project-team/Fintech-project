package com.payse.ai.provider.qwen;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.payse.ai.analysis.mapper.InputMapper;
import com.payse.ai.analysis.validation.AnalysisContract;
import java.nio.file.Path;
import java.util.List;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ObjectNode;

/**
 * Qwen 생성 제약과 서버 복원 검사가 같은 원천과 보존 규칙을 사용하는지 확인한다.
 * @created 2026-11-30
 * @usedBy JUnit
 */
class GroundedRowsTest {
    private static final JsonMapper JSON = JsonMapper.builder().build();

    /**
     * 공개 계약 샘플에서 적요만 바꾸어 실제 입력 매핑과 보존 스키마를 사용한다.
     * @created 2026-11-30
     * @usedBy GroundedRowsTest
     */
    private GroundedRows example(String description) {
        return example(description, "in");
    }

    /**
     * 합성 적요와 입출금 방향을 지정해 원래 입력과 같은 경로를 사용한다.
     * @created 2026-11-30
     * @usedBy GroundedRowsTest
     */
    private GroundedRows example(String description, String direction) {
        var file = Path.of(System.getProperty("payse.testData"), "service-input.json");
        var original = (ObjectNode) JSON.readTree(file.toFile());
        ((ObjectNode) original.at("/transactions/0")).put("description", description).put("direction", direction);
        var mapper = new InputMapper(original, new AnalysisContract());
        return new GroundedRows(mapper.storageSchema(), mapper.groupedInput());
    }

    /**
     * 실제 공급자 wire 응답 한 행을 재현한다.
     * @created 2026-11-30
     * @usedBy GroundedRowsTest
     */
    private static ObjectNode answer(String row) {
        var output = JSON.createObjectNode();
        output.putArray("rows").add(row);
        return output;
    }

    /**
     * 카드 환급·취소 및 이체 근거가 모델의 입력·선택지를 바꾸거나 소득으로 확정되지 않는다.
     * @created 2026-12-29
     * @usedBy JUnit
     */
    @Test
    void partyOnlyHidesStructuredEventsAndKeepsUncertainIncomeForReview() {
        var file = Path.of(System.getProperty("payse.testData"), "service-input.json");
        var originalInput = (ObjectNode) JSON.readTree(file.toFile());
        var mapper = new InputMapper(originalInput, new AnalysisContract());
        var input = mapper.groupedInput();
        var item = (ObjectNode) input.at("/items/0");
        var target = (ObjectNode) item.path("target");
        target.put("direction", "in").put("amountKRW", 50).put("merchantName", "예시");
        var scope = QwenGateway.InputScope.PARTY_AMOUNT;
        var original = new GroundedRows(mapper.storageSchema(), input, scope);
        for (String kind : List.of("card_refund", "card_cancellation", "account_entry")) {
            target.put("recordKind", kind).put("description", "미확인 자료").put("status", "posted");
            if ("account_entry".equals(kind)) {
                item.putArray("relations").addObject().put("kind", "internal_transfer")
                    .put("fromId", "other").set("toId", target.path("transactionId"));
            }
            var rows = new GroundedRows(mapper.storageSchema(), input, scope);
            assertEquals(original.sequences(), rows.sequences());
            assertEquals(original.sequenceGrammar(), rows.sequenceGrammar());
            var output = rows.restoreSequences(List.of("급여/current/C"));
            assertEquals("insufficient_evidence",
                output.at("/output/items/0/meaning/reasonCode").asString());
            assertEquals("unknown", output.at("/output/items/0/classification/status").asString());
        }
        assertThrows(IllegalArgumentException.class,
            () -> original.restoreSequences(List.of("i1:급여/*/current/C")));
        assertThrows(IllegalArgumentException.class,
            () -> original.restoreSequences(List.of("카드 환불/current/C")));
        assertThrows(IllegalArgumentException.class,
            () -> original.restoreSequences(List.of("급여/current/C", "급여/current/C")));
    }

    /**
     * 반복 근거의 동액 출금을 합치지 않고 원천 부호·순서·서버 내부 근거를 보존한다.
     * @created 2026-12-29
     * @usedBy JUnit
     */
    @Test
    void recurringPairsPreserveMultiplicityWithNoMemoFallback() {
        var file = Path.of(System.getProperty("payse.testData"), "gamma-year-inputs.json");
        var sample = JSON.readTree(file.toFile()).valueStream().filter(row ->
            "recurringMeaning".equals(row.path("semanticTaskKind").asString())
                && row.path("items").size() == 1 && row.path("transactions").size() >= 3)
            .findFirst().orElseThrow();
        var mapper = new InputMapper((ObjectNode) sample, new AnalysisContract());
        var input = mapper.groupedInput();
        var txs = input.at("/items/0/transactions");
        for (var tx : txs) {
            ((ObjectNode) tx).put("direction", "out").put("amountKRW", 17)
                .put("merchantName", "예시통신").put("description", "공개 금지");
        }
        var scope = QwenGateway.InputScope.PARTY_AMOUNT;
        var rows = new GroundedRows(mapper.storageSchema(), input, scope);
        var pairs = rows.sequences().get(0).path("transactions");
        assertEquals(txs.size(), pairs.size());
        for (var pair : pairs) {
            assertEquals(2, pair.size());
            assertEquals("예시통신", pair.path("merchantName").asString());
            assertEquals(-17L, pair.path("amountKRW").asLong());
        }
        var result = rows.restoreSequences(List.of("통신 요금/reference/R"));
        assertEquals("telecom", result.at("/output/items/0/meaning/value").asString());
        assertEquals(txs.size(), result.at("/output/items/0/evidenceTransactionIds").size());
        assertEquals(17, txs.get(0).path("amountKRW").asInt());
        var first = (ObjectNode) txs.get(0);
        first.putNull("merchantName");
        var blank = new GroundedRows(mapper.storageSchema(), input, scope);
        assertTrue(blank.sequences().get(0).at("/transactions/0/merchantName").isNull());
        assertFalse(blank.sequences().toString().contains("공개 금지"));
        assertEquals("unknown", blank.restoreSequences(List.of("통신 요금/reference/R"))
            .at("/output/items/0/meaning/status").asString());
        var packet = (ObjectNode) input.at("/items/0");
        first.put("direction", "invalid");
        assertThrows(IllegalArgumentException.class, () -> PartyAmounts.project(packet));
        first.put("direction", "in").put("amountKRW", -1);
        assertThrows(IllegalArgumentException.class, () -> PartyAmounts.project(packet));
    }

    /**
     * 공개 반복 계약 사례의 전체 거래 근거를 보존하고 적요와 실제 입출금 방향만 지정한다.
     * @created 2026-11-30
     * @usedBy recurringFlowMustAgreeAcrossEveryCitedEntry
     */
    private static GroundedRows recurringExample(String memo, boolean mixedFlow) {
        var file = Path.of(System.getProperty("payse.testData"), "gamma-year-inputs.json");
        var fixtures = JSON.readTree(file.toFile());
        var source = (ObjectNode) fixtures.valueStream().filter(q ->
            "recurringMeaning".equals(q.get("semanticTaskKind").asString()) && q.get("items").size() == 1
            && q.get("transactions").size() >= 3).findFirst().orElseThrow();
        int index = 0;
        for (var tx : source.get("transactions")) {
            boolean incoming = mixedFlow && index == 0;
            ((ObjectNode) tx).put("description", memo).put("direction", incoming ? "in" : "out");
            index++;
        }
        var mapper = new InputMapper(source, new AnalysisContract());
        return new GroundedRows(mapper.storageSchema(), mapper.groupedInput());
    }

    /**
     * 전부 출금인 반복 후보와 혼합 방향 후보의 허용 의미가 다르며 단순 주기로 용도를 정하지 않는다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void recurringFlowMustAgreeAcrossEveryCitedEntry() {
        var insurance = recurringExample("상해 보험료 납부", false);
        var hints = insurance.sequences().get(0).get("허용분류").asString();
        assertTrue(hints.contains("보험료"));
        assertFalse(hints.contains("보증금 반환"));
        assertThrows(IllegalArgumentException.class,
            () -> insurance.restoreSequences(List.of("i1:보증금 반환/*/reference/R/S")));
        var absent = recurringExample("매달 정해진 곳에 출금, 계약 명세 미제공", false);
        assertEquals("목적불명", absent.sequences().get(0).get("단일분류").asString());
        var unavailable = recurringExample("정기 인출 통지뿐이며 납부 증빙을 열람할 수 없습니다", false);
        assertEquals("목적불명", unavailable.sequences().get(0).get("단일분류").asString());
        assertFalse(PurposeText.supportsRecurringChoice("insurance", "약정일마다 같은 사업자에게 인출"));
        assertTrue(PurposeText.supportsRecurringChoice("insurance", "보장 계약에서 정한 공제료"));
        assertFalse(PurposeText.supportsRecurringChoice("deposit_return", "반환 여부를 알 수 없는 입금"));
        assertTrue(recurringExample("보증금 반환", true).sequences().get(0)
            .get("허용분류").asString().contains("보증금 반환"));
        assertTrue(recurringExample("상해 보험료 납부, 계약 명세 미제공", false).sequences().get(0)
            .get("허용분류").asString().contains("보험료"));
    }

    /**
     * 명시 소득과 원천 인용을 복원하고 다른 행·잘못된 기본 분류와 비활성 폐기를 거절한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void matchesSameRowProofAndRetainsCurrentCandidates() {
        var local = example("근로 급여 입금");
        var expanded = local.restore(answer("i1:salary/I/*/reference/C"));
        assertEquals("salary", expanded.at("/output/items/0/meaning/value").asString());
        assertEquals("income", expanded.at("/output/items/0/classification/value").asString());
        assertEquals("t1", expanded.at("/output/items/0/evidenceTransactionIds/0").asString());
        assertTrue(expanded.at("/memories/0/active").asBoolean());
        assertThrows(IllegalArgumentException.class, () -> local.restore(answer("i2:salary/I/*/current/C")));
        assertThrows(IllegalArgumentException.class, () -> local.restore(answer("i1:salary/E/*/current/C")));
        assertThrows(IllegalArgumentException.class, () -> local.restore(answer("i1:salary/I/*/inactive/X")));
        assertThrows(IllegalArgumentException.class, () -> local.restore(answer("i1:refund/I/*/current/C")));
        assertThrows(IllegalArgumentException.class, () -> local.restore(answer("i1:read.bonus@d2/I/*/current/C")));
    }

    /**
     * 처리 문구의 유보가 조회 가능하고 실제 원천 오류의 비활성 제안만 허용되는지 확인한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void distinguishesUncertainPurposeAndInvalidSource() {
        var ambiguous = example("자동이체");
        var pending = ambiguous.restore(answer("i1:missing/missing/*/current/Q"));
        assertEquals("insufficient_evidence", pending.at("/output/items/0/meaning/reasonCode").asString());
        assertTrue(pending.at("/memories/0/active").asBoolean());
        assertThrows(IllegalArgumentException.class,
            () -> ambiguous.restore(answer("i1:unlisted/missing/*/current/Q")));
        var invalid = example("거래 오등록 확정");
        var discarded = invalid.restore(answer("i1:missing/missing/*/inactive/X"));
        assertFalse(discarded.at("/memories/0/active").asBoolean());
        var inquiry = example("거래 오등록 확정 여부 문의");
        assertThrows(IllegalArgumentException.class, () -> inquiry.restore(answer("i1:missing/missing/*/inactive/X")));
        assertTrue(GroundedRows.version(5).matches("[a-f0-9]{64}"));
        assertFalse(GroundedRows.version(5).equals(GroundedRows.version(10)));
    }

    /**
     * 모델의 근거 채택·수정·목록 밖 확인을 원래 공개 규격으로 각각 복원한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void separatesSourceProposalsFromTheModelsFinalChoice() {
        var local = example("외주 용역 대금 및 근로 급여 표기");
        var accepted = local.restoreSequences(List.of("i1:사업·용역 대금/*/current/C"));
        assertEquals("business_receipt", accepted.at("/output/items/0/meaning/value").asString());
        var revised = local.restoreSequences(List.of("i1:급여/*/reference/C"));
        assertEquals("salary", revised.at("/output/items/0/meaning/value").asString());
        var pending = local.restoreSequences(List.of("i1:근거상충/*/current/Q"));
        assertEquals("conflicting_evidence", pending.at("/output/items/0/meaning/reasonCode").asString());
        assertThrows(IllegalArgumentException.class, () -> local.restoreSequences(List.of()));
        assertThrows(IllegalArgumentException.class, () -> local.restoreSequences(List.of("i1:본인 계좌 간 이체/*/current/L")));
        assertThrows(IllegalArgumentException.class, () -> local.restoreSequences(List.of("i2:급여/*/current/C")));
        var unseen = example("처음 보는 운영 이름으로 송금");
        assertFalse(unseen.sequences().get(0).has("otherItems"));
        var human = unseen.restoreSequences(List.of("i1:목적불명/*/current/Q"));
        assertTrue(human.at("/output/items/0/meaning/value").isNull());
    }

    /**
     * 합성 정답을 읽지 않고 처리 방식·정정 충돌·출입금 방향의 공개 근거를 구별한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void aTransferReceiptDoesNotImplyIncome() {
        var operation = example("타행 금액 이체 완료 후 접수");
        assertEquals("목적불명", operation.sequences().get(0).get("단일분류").asString());
        var unknown = operation.restoreSequences(List.of("i1:목적불명/*/current/Q"));
        assertEquals("insufficient_evidence", unknown.at("/output/items/0/meaning/reasonCode").asString());
        assertThrows(IllegalArgumentException.class,
            () -> operation.restoreSequences(List.of("i1:급여/*/current/C")));
        var uncertain = example("급여라고 적었으나 정정란에 차입 원금, 확정 불가");
        assertEquals("근거상충", uncertain.sequences().get(0).get("단일분류").asString());
        var incoming = example("담보금 입금");
        assertThrows(IllegalArgumentException.class,
            () -> incoming.restoreSequences(List.of("i1:반환 조건부 보증금 납부/*/current/C")));
    }

    /**
     * 공통 열을 줄인 뒤 누락·명시 null·각 거래 ID를 포함한 모든 원천을 그대로 복원한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void repeatedEvidenceCanBeReconstructedExactly() {
        var item = JSON.createObjectNode();
        var rows = item.putArray("transactions");
        rows.addObject().put("transactionId", "t1").put("direction", "out").put("amount", 100).putNull("original");
        rows.addObject().put("transactionId", "t2").put("direction", "out").put("amount", 200);
        var before = item.deepCopy();
        GroundedRows.compactEvidence(item);
        var common = (ObjectNode) item.remove("transactions공통필드");
        assertEquals(1, common.size());
        assertEquals("out", common.get("direction").asString());
        for (var row : rows) ((ObjectNode) row).setAll(common);
        assertEquals(before, item);
    }

    /**
     * 반복 거래의 열 기반 표현은 동일 구성의 행만 압축하며 누락과 null을 보존한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void recurringEvidenceTablePreservesEveryCellAndFallsBackForMissingColumns() {
        var input = JSON.createObjectNode();
        var records = input.putArray("transactions");
        records.addObject().put("transactionId", "t1").put("amountKRW", 450).putNull("memo");
        records.addObject().putNull("memo").put("amountKRW", 650).put("transactionId", "t2");
        var original = records.deepCopy();
        GroundedRows.compactRecurringEvidence(input);
        var table = input.get("transactionsTable");
        var restored = JSON.createArrayNode();
        for (var values : table.get("rows")) {
            var row = restored.addObject();
            for (int k = 0; k < values.size(); k++) row.set(table.get("columns").get(k).asString(), values.get(k));
        }
        assertEquals(original, restored);
        ((ObjectNode) original.get(0)).remove("memo");
        var missing = JSON.createObjectNode();
        missing.set("transactions", original);
        GroundedRows.compactRecurringEvidence(missing);
        assertFalse(missing.has("transactionsTable"));
        assertEquals(original, missing.get("transactions"));
        for (var member : original) {
            var tx = (ObjectNode) member;
            tx.remove("memo");
            String day = tx.get("transactionId").asString().equals("t1") ? "2026-09-03" : "2026-10-03";
            tx.put("bookingDate", day).put("withdrawalDate", day);
        }
        var varying = missing.deepCopy();
        GroundedRows.compactRecurringEvidence(missing);
        assertEquals("bookingDate", missing.at("/transactionsTable/sameAs/withdrawalDate").asString());
        ((ObjectNode) varying.at("/transactions/1")).put("withdrawalDate", "2026-10-04");
        GroundedRows.compactRecurringEvidence(varying);
        assertFalse(varying.get("transactionsTable").has("sameAs"));
    }

    /**
     * 개인 지원, 빈 전표, 단일 상환, 혼합 청구, 만기 원금을 실제 자금의 성격에 맞춰 판독한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void separatesSourcePurposeFromGenericFinancialTerms() {
        assertEquals("개인 간 송금", example("동생이 생활에 보태라고 보내 준 지원금")
            .sequences().get(0).get("단일분류").asString());
        assertFalse(PurposeText.supportsOpenChoice("public_benefit", "가까운 지인의 지원금"));
        var publicSupport = example("구청이 지급한 주거 지원금");
        assertEquals("public_benefit", publicSupport.restoreSequences(List.of("i1:공적 지원금/*/current/C"))
            .at("/output/items/0/meaning/value").asString());
        assertEquals("목적불명", example("카드 전표의 상품 상세 칸은 비어 있음", "out")
            .sequences().get(0).get("단일분류").asString());
        assertEquals("loan_repayment", example("대출받은 돈의 원금 및 이자를 함께 납부", "out")
            .restoreSequences(List.of("i1:대출 상환/*/current/C")).at("/output/items/0/meaning/value").asString());
        assertEquals("목록밖지출", example("통신비와 보험료가 단일 청구서에 합산돼 항목별 금액은 구분되지 않음", "out")
            .sequences().get(0).get("단일분류").asString());
        var matured = example("적금 계약 종료로 납입한 원금 반환");
        assertEquals("deposit_maturity", matured.restoreSequences(List.of("i1:예금 원금 회수/*/current/C"))
            .at("/output/items/0/meaning/value").asString());
        assertThrows(IllegalArgumentException.class, () -> matured.restoreSequences(List.of("i1:저축 계좌 이동/*/current/C")));
    }

    /**
     * 명시적으로 정정된 현재 목적과 결론이 나지 않은 두 설명을 분리한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void statementScopePreservesCurrentEvidenceAndUnsettledAlternatives() {
        assertEquals("물품 선결제 실비 반환", PurposeText.current(
            "과거 기록은 급여였음. 현재 거래 목적: 물품 선결제 실비 반환."));
        assertTrue(PurposeText.operationOnly("온라인 뱅킹 금액 이체 완료 (2회)"));
        assertFalse(PurposeText.operationOnly("온라인 뱅킹 근무 대가 송금"));
        assertFalse(PurposeText.supportsOpenChoice("salary", "이번 달 같은 지급처 대체"));
        assertTrue(PurposeText.supportsOpenChoice("salary", "이번 달 일한 몫이 입금됨"));
        assertFalse(PurposeText.supportsOpenChoice("subscription", "매달 인출된 금액"));
        assertTrue(PurposeText.supportsOpenChoice("subscription", "콘텐츠 회원권 갱신"));
        var sharedIncome = example("급여와 용역 대금이라는 두 설명이 서로 충돌");
        var result = sharedIncome.restoreSequences(List.of("i1:근거상충소득/*/current/Q"));
        assertEquals("income", result.at("/output/items/0/classification/value").asString());
        assertEquals("conflicting_evidence", result.at("/output/items/0/meaning/reasonCode").asString());
        var mixed = example("급여와 대출 실행금이라는 두 설명이 서로 충돌");
        assertThrows(IllegalArgumentException.class,
            () -> mixed.restoreSequences(List.of("i1:근거상충소득/*/current/Q")));
        var unresolvedRevision = example("기존 전표에 급료, 수정 전표에 차입 원금. 채택할 전표가 정해지지 않음");
        assertEquals("근거상충", unresolvedRevision.sequences().get(0).get("단일분류").asString());
        assertEquals("차입 원금", PurposeText.current(
            "기존 전표에 급료, 수정 전표에 차입 원금. 채택할 전표가 정해지지 않았음. 최종 거래 목적: 차입 원금."));
        assertFalse(PurposeText.unresolvedRevision("최초 기록을 수정한 임대료. 계약 유효 기간은 알 수 없음"));
        assertEquals("근거상충", example("원본에는 급여, 보조 전표의 설명은 다름. 수정 승인 기록 미확인")
            .sequences().get(0).get("단일분류").asString());
        assertEquals("근거상충", example("송금 사유에 적힌 양쪽 문구가 서로 모순됨")
            .sequences().get(0).get("단일분류").asString());
        assertFalse(PurposeText.conflictingRecords("양쪽 문구는 충돌하지 않음"));
        assertEquals("근로 급여", PurposeText.current("기존 두 기록이 서로 충돌했음. 최종 거래 목적: 근로 급여."));
        var agreed = example("급여 입금. 원본과 전표의 기록은 충돌하지 않음");
        assertEquals("salary", agreed.restoreSequences(List.of("i1:급여/*/current/C"))
            .at("/output/items/0/meaning/value").asString());
        var vehicle = example("자동차 정비 공임", "out");
        var payment = vehicle.restoreSequences(List.of("i1:차량 유지비/*/current/C"));
        assertEquals("vehicle_cost", payment.at("/output/items/0/meaning/value").asString());
        assertEquals("expense", payment.at("/output/items/0/classification/value").asString());
        var combined = example("통신료와 수강료를 함께 냈고 어느 쪽이 얼마인지 모름", "out");
        var taxReview = combined.restoreSequences(List.of("i1:목록밖지출/*/current/Q"));
        assertEquals("outside_taxonomy", taxReview.at("/output/items/0/meaning/reasonCode").asString());
        assertEquals("expense", taxReview.at("/output/items/0/classification/value").asString());
    }

    /**
     * 단일 계약의 원리금과 금액을 나눌 수 없는 서로 다른 품목을 구분한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void differentiatesLoanComponentsAndUnitemizedMixedCharges() {
        var loan = example("융자 상환일에 미납 이자와 원금을 함께 납부", "out");
        var repayment = loan.restoreSequences(List.of("i1:대출 상환/*/current/C"));
        assertEquals("loan_repayment", repayment.at("/output/items/0/meaning/value").asString());
        assertThrows(IllegalArgumentException.class, () -> loan.restoreSequences(List.of("i1:목록밖지출/*/current/Q")));
        var mixed = example("도시가스 사용료와 보험료 합산 납부. 개별 명세 미제공", "out");
        var unlisted = mixed.restoreSequences(List.of("i1:목록밖지출/*/current/Q"));
        assertEquals("outside_taxonomy", unlisted.at("/output/items/0/meaning/reasonCode").asString());
        var otherPurpose = example("대출 원리금과 자동차 보험료 합산 납부, 개별 명세 없음", "out");
        assertThrows(IllegalArgumentException.class, () -> otherPurpose.restoreSequences(List.of("i1:대출 상환/*/current/C")));
        assertEquals("목록밖지출", example("식재료와 운동화를 함께 구입함", "out")
            .sequences().get(0).get("단일분류").asString());
    }

    /**
     * 직장·고용이라는 상대방 정보와 실제 자금의 명시된 성격을 구별한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void doesNotTreatEmployeeLoansBenefitsOrInvoicesAsPayroll() {
        var loan = example("사내 대여 약정으로 차입한 원금이 입금됨");
        assertEquals("loan_proceeds", loan.restoreSequences(List.of("i1:대출 실행금/*/current/C"))
            .at("/output/items/0/meaning/value").asString());
        assertThrows(IllegalArgumentException.class, () -> loan.restoreSequences(List.of("i1:급여/*/current/C")));
        var benefit = example("고용보험에서 실업급여 지급");
        assertThrows(IllegalArgumentException.class, () -> benefit.restoreSequences(List.of("i1:급여/*/current/C")));
        assertEquals("public_benefit", benefit.restoreSequences(List.of("i1:공적 지원금/*/current/C"))
            .at("/output/items/0/meaning/value").asString());
        var invoice = example("프리랜서가 검수 완료 후 받은 영상 제작 용역비");
        assertThrows(IllegalArgumentException.class, () -> invoice.restoreSequences(List.of("i1:상여·성과급/*/current/C")));
        assertTrue(PurposeText.supportsOpenChoice("bonus", "분기 목표 초과 달성 인센티브 입금"));
        assertEquals("개인 간 송금", example("가족이 살림에 보태라고 보내 준 돈")
            .sequences().get(0).get("단일분류").asString());
        assertFalse(PurposeText.personalGift("친구에게 생활비로 빌린 돈"));
        assertFalse(PurposeText.personalGift("가족 계좌에서 보낸 돈"));
        assertFalse(PurposeText.personalGift("친구가 보낸 금액이 용돈인지 문의"));
        assertTrue(PurposeText.personalGift("조카가 생일 용돈으로 드린 금액"));
        assertFalse(PurposeText.personalGift("사촌으로부터 빌린 용돈"));
        assertEquals("목적불명", example("이체 배분 요청 처리 내역").sequences().get(0).get("단일분류").asString());
        assertFalse(PurposeText.operationOnly("주주 이익 배분금 입금"));
    }

    /**
     * 기호의 정규화만으로 기존 사용자 분류를 정정한 것으로 처리하지 않는다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void unicodeNormalizationPreservesExistingClassification() {
        var path = Path.of(System.getProperty("payse.testData"), "service-input.json");
        var original = (ObjectNode) JSON.readTree(path.toFile());
        var target = (ObjectNode) original.at("/transactions/0");
        target.put("description", "이전 달 급여라는 비고（정정 요청 없음）");
        original.putArray("currentClassifications").addObject()
            .put("transactionId", target.get("transactionId").asString()).put("value", "internal_transfer");
        var mapper = new InputMapper(original, new AnalysisContract());
        var local = new GroundedRows(mapper.storageSchema(), mapper.groupedInput());
        assertEquals("본인 계좌 간 이체", local.sequences().get(0).get("단일분류").asString());
    }

    /**
     * 부정한 약정과 실제 지급 목적, 용역을 의뢰한 쪽과 제공한 쪽을 구분한다.
     * @created 2026-11-30
     * @usedBy JUnit
     */
    @Test
    void distinguishesThePayerAndTheObjectOfAnAgreement() {
        var family = example("가족에게서 용돈 수령, 급여에 대한 계약은 전혀 없음");
        assertThrows(IllegalArgumentException.class, () -> family.restoreSequences(List.of("i1:급여/*/current/C")));
        var digitizing = example("사진첩 전산화를 의뢰한 작업비 지급", "out");
        var fee = digitizing.restoreSequences(List.of("i1:목록밖지출/*/current/Q"));
        assertEquals("outside_taxonomy", fee.at("/output/items/0/meaning/reasonCode").asString());
        var supplier = example("영상 제작 용역의 대금을 받은 거래");
        assertEquals("business_receipt", supplier.restoreSequences(List.of("i1:사업·용역 대금/*/current/C"))
            .at("/output/items/0/meaning/value").asString());
        var repair = example("자동차 정비 작업비 지불", "out");
        assertEquals("vehicle_cost", repair.restoreSequences(List.of("i1:차량 유지비/*/current/C"))
            .at("/output/items/0/meaning/value").asString());
        var invoice = example("수업료와 수도료가 한 청구에 들었고 두 항목의 금액은 구분되지 않음", "out");
        assertEquals("목록밖지출", invoice.sequences().get(0).get("단일분류").asString());
        var annotated = example("과거 건은 학원비였음. 현재 거래 목적: 이번에는 승인만 확인. 구매 내용이 빠짐.", "out");
        var prompt = annotated.sequences().get(0);
        assertEquals("이번에는 승인만 확인. 구매 내용이 빠짐", prompt.at("/원천/target/description").asString());
        assertEquals("목적불명", prompt.get("단일분류").asString());
        assertFalse(prompt.toString().contains("학원비"));
    }
}

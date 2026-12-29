package com.payse.ai.provider.qwen;

import static org.junit.jupiter.api.Assertions.*;

import com.payse.ai.analysis.mapper.InputMapper;
import com.payse.ai.analysis.validation.AnalysisContract;
import com.payse.ai.provider.ModelFailure;
import com.payse.ai.provider.ModelGateway;
import com.payse.ai.testing.ProviderStub;
import java.nio.file.Path;
import java.util.List;
import org.junit.jupiter.api.Test;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ObjectNode;

/**
 * 금융 입력 전 모델 식별, 항목별 토큰·응답 결합과 재전송 방지를 로컬 HTTP로 검증한다.
 * @created 2026-12-04
 * @usedBy JUnit
 */
class QwenGatewayTest {
    /**
     * 로컬 응답 제한의 최댓값을 검사한다.
     * @created 2026-12-22
     * @usedBy JUnit
     */
    @Test
    void permitsFiveMinuteLocalTimeoutOnlyWithinBounds() {
        assertNotNull(QwenGateway.factory(18081, BEARER, 300, 4000));
        assertThrows(IllegalArgumentException.class,
            () -> QwenGateway.factory(18081, BEARER, 301, 4000));
    }

    private static final String BEARER = "a".repeat(64);
    private static final String IDENTITY = "{\"data\":[{\"id\":\"qwen3.5-9b-q4km-03b74727\"}]}";
    private static final String REPLY = """
        [{"index":0,"content":"i1:급여/*/current/C","tokens_evaluated":3,
          "tokens_predicted":12,"stop":true,"truncated":false,"stop_type":"eos"}]
        """;

    /**
     * 외부 자격·원천 없이 검증 가능한 급여 한 건을 만든다.
     * @created 2026-12-04
     * @usedBy QwenGatewayTest
     */
    private InputMapper fixture() {
        var file = Path.of(System.getProperty("payse.testData"), "service-input.json");
        var original = (ObjectNode) JsonMapper.builder().build().readTree(file.toFile());
        ((ObjectNode) original.at("/transactions/0")).put("description", "근로 급여 입금").put("direction", "in");
        return new InputMapper(original, new AnalysisContract());
    }

    /**
     * 배포 팩토리에서 매 요청에 새 판독기를 얻는다.
     * @created 2026-12-04
     * @usedBy QwenGatewayTest
     */
    private ModelGateway gateway(ProviderStub stub, ObjectNode schema) {
        return QwenGateway.factory(stub.endpoint().getPort(), BEARER, 2, 4000).create("", schema);
    }

    /**
     * 실제 로컬 HTTP 경계에서 ID, 적요, 날짜, 기존 판단, 원천별 힌트가 없는지 검사한다.
     * @created 2026-12-29
     * @usedBy JUnit
     */
    @Test
    void sendsOnlyPartyAndSignedAmountAndBindsOutputLocally() throws Exception {
        try (var stub = new ProviderStub()) {
            var mapper = fixture();
            var input = mapper.groupedInput();
            var tx = (ObjectNode) input.at("/items/0/target");
            tx.put("description", "숨긴적요").put("bookingDate", "2026-01-03");
            tx.put("accountId", "숨긴계좌").put("merchantName", "예시기업").put("amountKRW", 101);
            var model = QwenGateway.factory(stub.endpoint().getPort(), BEARER, 2, 4000,
                QwenGateway.InputScope.PARTY_AMOUNT).create("숨긴지침", mapper.storageSchema());
            stub.sequence(IDENTITY, "{\"prompt\":\"test\"}", "{\"tokens\":[1,2,3]}",
                REPLY.replace("i1:급여/*/", "급여/"));
            assertEquals(3, model.countInput(input));
            var reply = model.generate(input);
            assertNull(reply.failure());
            var messages = stub.requests().get(1).body().path("messages");
            assertEquals(2, messages.size());
            assertEquals("{\"transactions\":[{\"merchantName\":\"예시기업\",\"amountKRW\":101}]}",
                messages.at("/1/content").asString());
            assertFalse(messages.toString().contains("숨긴"));
            assertFalse(messages.toString().contains("2026-01-03"));
            assertFalse(stub.requests().get(3).body().path("grammar").asString().contains("i1:"));
            var restored = mapper.restoreStorage(reply.output(), reply.usage()).output();
            assertEquals("salary", restored.at("/items/0/meaning/value").asString());
            assertEquals(1, restored.at("/items/0/evidenceTransactionIds").size());
        }
    }

    /**
     * 금액이 없으면 기존 경로로 되돌아가거나 원천 텍스트를 전송하지 않는다.
     * @created 2026-12-29
     * @usedBy JUnit
     */
    @Test
    void rejectsMissingAmountBeforeTemplate() throws Exception {
        try (var stub = new ProviderStub()) {
            var mapper = fixture();
            stub.reply(200, IDENTITY);
            var model = QwenGateway.factory(stub.endpoint().getPort(), BEARER, 2, 4000,
                QwenGateway.InputScope.PARTY_AMOUNT).create("", mapper.storageSchema());
            var failure = assertThrows(ModelFailure.class,
                () -> model.countInput(mapper.groupedInput()));
            assertFalse(failure.mayHaveBeenSent());
            var paths = stub.requests().stream().map(ProviderStub.Request::path).toList();
            assertEquals(List.of("/v1/models"), paths);
        }
    }

    /**
     * 포트를 다른 모델이 점유하면 합성 거래 한 건도 보내지 않는다.
     * @created 2026-12-04
     * @usedBy JUnit
     */
    @Test
    void wrongModelStopsBeforeFinancialInput() throws Exception {
        try (var stub = new ProviderStub()) {
            var fixture = fixture();
            stub.reply(200, "{\"data\":[{\"id\":\"other\"}]}");
            var model = gateway(stub, fixture.storageSchema());
            var failure = assertThrows(ModelFailure.class, () -> model.countInput(fixture.groupedInput()));
            assertEquals(ModelFailure.Stage.INPUT_COUNT, failure.stage());
            assertFalse(failure.mayHaveBeenSent());
            assertThrows(ModelFailure.class, () -> model.generate(fixture.groupedInput()));
            assertEquals(List.of("/v1/models"), stub.requests().stream().map(ProviderStub.Request::path).toList());
        }
    }

    /**
     * 의미 조회와 저장 요청에서 같은 원천을 복원하고 계수된 입력당 한 번만 생성한다.
     * @created 2026-12-04
     * @usedBy JUnit
     */
    @Test
    void validatesBothSchemasAndConsumesEachCountOnlyOnce() throws Exception {
        var mapper = fixture();
        for (boolean storage : List.of(false, true)) {
            try (var stub = new ProviderStub()) {
                stub.sequence(IDENTITY, "{\"prompt\":\"test\"}", "{\"tokens\":[1,2,3]}", REPLY);
                var model = gateway(stub, storage ? mapper.storageSchema() : mapper.schema());
                var input = mapper.groupedInput();
                assertEquals(3, model.countInput(input));
                var reply = model.generate(input);
                assertNull(reply.failure());
                var output = storage ? mapper.restoreStorage(reply.output(), reply.usage()).output()
                    : mapper.restore(reply.output());
                assertEquals("salary", output.at("/items/0/meaning/value").asString());
                assertEquals(3, reply.usage().inputTokens());
                assertEquals(12, reply.usage().outputTokens());
                assertThrows(ModelFailure.class, () -> model.generate(input));
                assertEquals(List.of("/v1/models", "/apply-template", "/tokenize", "/completion"),
                    stub.requests().stream().map(ProviderStub.Request::path).toList());
                assertTrue(stub.requests().stream().allMatch(r -> ("Bearer " + BEARER).equals(r.authorization())));
            }
        }
    }

    /**
     * 계수 후 변경된 입력은 전송 전에 거절하고 다른 행으로 향한 모델 응답도 저장하지 않는다.
     * @created 2026-12-04
     * @usedBy JUnit
     */
    @Test
    void rejectsChangedInputAndMisindexedOutput() throws Exception {
        try (var stub = new ProviderStub()) {
            var mapper = fixture();
            var input = mapper.groupedInput();
            var model = gateway(stub, mapper.storageSchema());
            stub.sequence(IDENTITY, "{\"prompt\":\"test\"}", "{\"tokens\":[1,2,3]}");
            assertEquals(3, model.countInput(input));
            assertThrows(ModelFailure.class, () -> model.generate(input.deepCopy().put("different", true)));
            assertThrows(ModelFailure.class, () -> model.generate(input));
            assertEquals(3, stub.requests().size());
            stub.sequence(IDENTITY, "{\"prompt\":\"test\"}", "{\"tokens\":[1,2,3]}",
                REPLY.replace("\"index\":0", "\"index\":1"));
            assertEquals(3, model.countInput(input));
            var reply = model.generate(input);
            assertNotNull(reply.failure());
            assertNull(reply.output());
            assertEquals(7, stub.requests().size());
        }
    }
}

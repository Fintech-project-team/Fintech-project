package com.payse.ai.provider.qwen;

import com.payse.ai.constants.AiCodeConstants.Provider;
import com.payse.ai.constants.AiFieldConstants;
import com.payse.ai.constants.AiFieldConstants.Qwen;
import com.payse.ai.constants.AiMessageConstants;
import com.payse.ai.constants.AiConfigConstants.Llm;
import com.payse.ai.provider.ModelFailure;
import com.payse.ai.provider.ModelFactory;
import com.payse.ai.provider.ModelGateway;
import com.payse.ai.provider.dto.ModelReply;
import com.payse.ai.provider.dto.TokenUsage;
import com.payse.ai.transport.ProviderHttp;
import java.net.URI;
import java.net.http.HttpClient;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Collections;
import java.util.List;
import java.util.Set;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * 요청별 근거·토큰·정답 복원 상태를 격리해 검증한 Qwen 모델로 한 번 생성한다.
 * @created 2026-12-04
 * @usedBy LlmSettings.factory, LocalLlmSmoke, GammaLocalConfig
 * @modified 2026-12-29 - 배포 범위별로 동일한 입력을 계수하고 생성
 */
public final class QwenGateway implements ModelGateway {
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private static final int SEQUENCE_OUTPUT = 128;
    private static final int CONTEXT_TOKENS = 4096;
    private final URI endpoint;
    private final String bearer;
    private final String alias;
    private final ProviderHttp http;
    private final ObjectNode schema;
    private final int outputLimit;
    /**
     * 앱이 지정할 수 없는 서버 측 모델 입력 범위다.
     * @created 2026-12-29
     * @usedBy LlmSettings, GroundedRows
     */
    public enum InputScope { GROUNDED, PARTY_AMOUNT }

    private final InputScope scope;
    private GroundedRows rows;
    private ArrayNode tokens;
    private JsonNode counted;

    /**
     * 루프백에만 연결하며 시스템 프록시·리디렉션을 거치지 않는다. 클라이언트만 공유한다.
     * @created 2026-12-04
     * @usedBy LlmSettings.factory, LocalLlmSmoke.gammaFactory
     * @modified 2026-12-22 - 로컬 모델 최초 실행을 포함한 5분 응답 상한 적용
     * @modified 2026-12-29 - 기존 호출은 전체 근거로 유지
     */
    public static ModelFactory factory(int port, String bearer, int timeout, int outputLimit) {
        return factory(port, bearer, timeout, outputLimit, InputScope.GROUNDED);
    }

    /**
     * 서버가 허용한 범위로만 요청별 게이트웨이를 만든다.
     * @created 2026-12-29
     * @usedBy factory, LlmSettings.localFactory
     */
    public static ModelFactory factory(
        int port, String bearer, int timeout, int outputLimit, InputScope scope
    ) {
        if (port < 1 || port > 65535 || timeout < 1 || timeout > Llm.QWEN_TIMEOUT_SECONDS
            || outputLimit < 1
            || bearer == null || !bearer.matches(Llm.LOCAL_KEY_PATTERN)) {
            throw new IllegalArgumentException(AiMessageConstants.Llm.INVALID_QWEN);
        }
        HttpClient client = HttpClient.newBuilder()
            .proxy(HttpClient.Builder.NO_PROXY)
            .followRedirects(HttpClient.Redirect.NEVER)
            .connectTimeout(Duration.ofSeconds(5))
            .build();
        var transport = new ProviderHttp(client, Duration.ofSeconds(timeout), 1_048_576);
        URI address = URI.create("http://" + Llm.LOCAL_HOST + ":" + port + "/");
        return (instructions, schema) ->
            new QwenGateway(address, bearer, Llm.QWEN_MODEL, transport, schema, outputLimit, scope);
    }

    /**
     * 한 번의 분석에 속하는 템플릿·스키마·토큰만 보관한다. 주소를 금융 입력에서 읽지 않는다.
     * @created 2026-12-04
     * @usedBy factory, LocalLlmSmoke
     * @modified 2026-12-29 - 일반 모델 기본값 유지
     */
    public QwenGateway(
        URI endpoint, String bearer, String alias, ProviderHttp http, ObjectNode schema, int outputLimit
    ) {
        this(endpoint, bearer, alias, http, schema, outputLimit, InputScope.GROUNDED);
    }

    /**
     * 일반 실행과 제한 실행 모두 같은 루프백·주소 검사를 거친다.
     * @created 2026-12-29
     * @usedBy factory, QwenGateway
     */
    private QwenGateway(
        URI endpoint, String bearer, String alias, ProviderHttp http,
        ObjectNode schema, int outputLimit, InputScope scope
    ) {
        if (!"http".equals(endpoint.getScheme()) || !Llm.LOCAL_HOST.equals(endpoint.getHost())
            || endpoint.getPort() < 1 || endpoint.getPort() > 65535
            || !"/".equals(endpoint.getRawPath()) || endpoint.getUserInfo() != null
            || endpoint.getQuery() != null || endpoint.getFragment() != null) {
            throw new IllegalArgumentException(AiMessageConstants.Llm.INVALID_QWEN);
        }
        this.scope = java.util.Objects.requireNonNull(scope);
        this.endpoint = endpoint;
        this.bearer = bearer;
        this.alias = alias;
        this.http = http;
        this.schema = schema;
        this.outputLimit = outputLimit;
    }

    /**
     * 모델 신원을 먼저 확인한 뒤 거래별 근거를 실제 템플릿으로 토큰화한다.
     * @created 2026-12-04
     * @usedBy AnalysisService.generate, CostedModel.countInput
     * @modified 2026-12-29 - 서버가 지정한 입력만 계수
     */
    @Override
    public long countInput(JsonNode input) {
        tokens = null;
        counted = null;
        verifyModel();
        var encoded = JSON.createArrayNode();
        try {
            rows = new GroundedRows(schema, input, scope);
            long total = 0;
            for (ObjectNode packet : rows.sequences()) {
                ArrayNode sequence = tokenize(packet);
                if (sequence.size() + SEQUENCE_OUTPUT > CONTEXT_TOKENS) {
                    throw new ModelFailure(Provider.INPUT_TOKEN_LIMIT, ModelFailure.Stage.INPUT_COUNT, true);
                }
                encoded.add(sequence);
                total += sequence.size();
            }
            counted = input.deepCopy();
            tokens = encoded;
            return total;
        } catch (IllegalArgumentException invalidEvidence) {
            throw new ModelFailure(Provider.INPUT_TOKENS_UNAVAILABLE,
                ModelFailure.Stage.INPUT_COUNT, !encoded.isEmpty());
        } catch (ProviderHttp.ProviderFailure failure) {
            throw new ModelFailure(failure.getMessage(), ModelFailure.Stage.INPUT_COUNT,
                !encoded.isEmpty() || failure.mayHaveBeenSent());
        }
    }

    /**
     * 거래를 전송하기 전에 공개 모델 목록과 고정 별칭을 대조한다.
     * @created 2026-12-04
     * @usedBy countInput
     */
    private void verifyModel() {
        try {
            JsonNode models = http.localModels(endpoint.resolve(Llm.LOCAL_MODELS), bearer).path(Qwen.DATA);
            if (!models.isArray() || models.size() != 1
                || !alias.equals(models.get(0).path(Qwen.ID).asString(""))) {
                throw new ModelFailure(Provider.INVALID_PROVIDER_RESPONSE, ModelFailure.Stage.INPUT_COUNT, false);
            }
        } catch (ProviderHttp.ProviderFailure failure) {
            throw new ModelFailure(failure.getMessage(), ModelFailure.Stage.INPUT_COUNT, false);
        }
    }

    /**
     * 원문으로 채팅 제어 토큰을 삽입할 수 없게 인코딩하고 정수 토큰만 보관한다.
     * @created 2026-12-04
     * @usedBy countInput
     * @modified 2026-12-29 - 이름·금액 시험에는 고정 지침만 연결
     */
    private ArrayNode tokenize(ObjectNode packet) {
        var template = JSON.createObjectNode();
        var messages = template.putArray(Qwen.MESSAGES);
        String instructions = scope == InputScope.PARTY_AMOUNT
            ? AiMessageConstants.Llm.PARTY_INSTRUCTIONS : GroundedRows.instructions(packet);
        messages.addObject().put(Qwen.ROLE, "system").put(Qwen.CONTENT, instructions);
        messages.addObject().put(Qwen.ROLE, "user").put(Qwen.CONTENT, packet.toString().replace("<", "\\u003c"));
        JsonNode prompt = http.post(endpoint.resolve(Llm.LOCAL_TEMPLATE), bearer, template).path(Qwen.PROMPT);
        if (!prompt.isString() || prompt.asString().isBlank()) {
            throw new ModelFailure(Provider.INPUT_TOKENS_UNAVAILABLE, ModelFailure.Stage.INPUT_COUNT, true);
        }
        var body = JSON.createObjectNode()
            .put(Qwen.CONTENT, prompt.asString())
            .put(Qwen.ADD_SPECIAL, true)
            .put(Qwen.PARSE_SPECIAL, true);
        JsonNode ids = http.post(endpoint.resolve(Llm.LOCAL_TOKENIZE), bearer, body).get(Qwen.TOKENS);
        if (!(ids instanceof ArrayNode array) || array.isEmpty()
            || !array.valueStream().allMatch(id -> id.isIntegralNumber() && id.canConvertToInt() && id.asInt() >= 0)) {
            throw new ModelFailure(Provider.INVALID_TOKEN_COUNT, ModelFailure.Stage.INPUT_COUNT, true);
        }
        return array;
    }

    /**
     * 계수 때의 입력·토큰만 한 번 소비하고 순번, 종료 사유와 근거를 검증한다.
     * @created 2026-12-04
     * @usedBy AnalysisService.generate, CostedModel.generate
     */
    @Override
    public ModelReply generate(JsonNode input) {
        ArrayNode issued = tokens;
        tokens = null;
        if (issued == null || !input.equals(counted) || issued.isEmpty() || issued.size() > outputLimit) {
            throw new ModelFailure(Provider.INVALID_TOKEN_COUNT, ModelFailure.Stage.GENERATION, false);
        }
        counted = null;
        int perSequence = Math.min(SEQUENCE_OUTPUT, outputLimit / issued.size());
        var request = JSON.createObjectNode()
            .put(Qwen.PREDICT_LIMIT, perSequence)
            .put(Qwen.TEMPERATURE, 0)
            .put(Qwen.SEED, 42)
            .put(Qwen.CACHE_PROMPT, false)
            .put(Qwen.STREAM, false)
            .put(Qwen.GRAMMAR, rows.sequenceGrammar());
        request.set(Qwen.PROMPT, issued);
        try {
            JsonNode response = http.postLocalBatch(endpoint.resolve(Llm.LOCAL_COMPLETION), bearer, request);
            return restore(response, issued, perSequence);
        } catch (ProviderHttp.ProviderFailure failure) {
            throw new ModelFailure(failure.getMessage(), ModelFailure.Stage.GENERATION, failure.mayHaveBeenSent());
        }
    }

    /**
     * 입력별 응답의 중복·누락, 실측 토큰과 허용된 선택을 확인한 뒤 기존 분석 규격으로 복원한다.
     * @created 2026-12-04
     * @usedBy generate
     */
    private ModelReply restore(JsonNode response, ArrayNode issued, int perSequence) {
        List<JsonNode> replies = response.isArray() ? response.valueStream().toList() : List.of(response);
        if (replies.size() != issued.size()) {
            return new ModelReply(null, null, Provider.INVALID_PROVIDER_RESPONSE);
        }
        List<String> codes = new ArrayList<>(Collections.nCopies(issued.size(), null));
        long inputCount = 0;
        long outputCount = 0;
        boolean complete = true;
        for (JsonNode row : replies) {
            JsonNode position = row.path(Qwen.INDEX);
            int index = position.asInt(-1);
            if (!position.isIntegralNumber() || !position.canConvertToInt() || index < 0
                || index >= issued.size() || codes.get(index) != null) {
                return new ModelReply(null, null, Provider.INVALID_PROVIDER_RESPONSE);
            }
            int expectedInput = issued.get(index).size();
            JsonNode evaluated = row.path(Qwen.EVALUATED);
            JsonNode generated = row.path(Qwen.PREDICTED);
            long predicted = generated.asLong(-1);
            boolean inputMatches = evaluated.isIntegralNumber() && evaluated.canConvertToInt()
                && evaluated.asInt() == expectedInput;
            boolean outputInRange = generated.isIntegralNumber() && generated.canConvertToLong()
                && predicted >= 0 && predicted <= perSequence;
            if (!inputMatches || !outputInRange) {
                return new ModelReply(null, null, Provider.INVALID_PROVIDER_RESPONSE);
            }
            codes.set(index, row.path(Qwen.CONTENT).asString(""));
            inputCount += expectedInput;
            outputCount += predicted;
            complete &= row.path(Qwen.CONTENT).isString() && row.path(Qwen.STOP).asBoolean(false)
                && !row.path(Qwen.TRUNCATED).asBoolean(false)
                && Set.of("eos", "word").contains(row.path(Qwen.STOP_TYPE).asString(""));
        }
        var usage = new TokenUsage(inputCount, null, outputCount);
        if (complete) {
            try {
                ObjectNode restored = rows.restoreSequences(codes);
                boolean forStorage = schema.path(AiFieldConstants.Schema.PROPERTIES).has(AiFieldConstants.Analysis.OUTPUT);
                ObjectNode output = forStorage ? restored : (ObjectNode) restored.get(AiFieldConstants.Analysis.OUTPUT);
                return new ModelReply(output, usage, null);
            } catch (IllegalArgumentException invalidChoice) {
                // 원문을 노출하지 않고 검증에 실패한 응답의 사용량은 유지한다.
            }
        }
        return new ModelReply(null, usage, Provider.INVALID_PROVIDER_RESPONSE);
    }
}

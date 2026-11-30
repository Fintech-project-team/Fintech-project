package com.payse.ai.testing;

import com.payse.ai.analysis.service.AnalysisService;
import com.payse.ai.analysis.mapper.CompactOutput;
import com.payse.ai.analysis.mapper.InputMapper;
import com.payse.ai.analysis.validation.AnalysisContract;
import com.payse.ai.constants.AiCodeConstants.Provider;
import com.payse.ai.provider.CompactModel;
import com.payse.ai.provider.ModelFactory;
import com.payse.ai.provider.ModelFailure;
import com.payse.ai.provider.ModelGateway;
import com.payse.ai.provider.dto.ModelReply;
import com.payse.ai.provider.dto.TokenUsage;
import com.payse.ai.transport.ProviderHttp;
import java.net.URI;
import java.net.http.HttpClient;
import java.nio.file.Files;
import java.nio.file.Path;
import java.time.Duration;
import java.util.ArrayList;
import java.util.List;
import java.util.Set;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * 합성 자료만 처리하는 로컬 추론 검증기. 서버·DB 설정과 운영 JAR에서 분리한다.
 * @created 2026-11-30
 * @usedBy localLlmSmoke Gradle task
 */
public class LocalLlmSmoke implements ModelGateway {
    private static final JsonMapper JSON = JsonMapper.builder().build();
    private final URI endpoint;
    private final String key;
    private final ProviderHttp http;
    private final String instructions;
    private final ObjectNode schema;
    private final int outputLimit;
    private final ObjectNode measurements;
    private final boolean boundEvidence;
    private GroundedRows grounded;
    private ObjectNode wireSchema;
    private ArrayNode tokens;
    private JsonNode counted;

    /**
     * 감마 시험 API에서도 같은 전체 규격과 요청별 토큰 배열을 쓰는 로컬 모델을 만든다.
     * @created 2026-11-30
     * @usedBy GammaLocalConfig.gammaRuntime
     */
    public static ModelFactory gammaFactory(int port, String key, int timeout, int limit) {
        if (port < 1 || port > 65535 || key == null || !key.matches("[a-f0-9]{64}")
            || (timeout != 20 && timeout != 120) || limit != 4000) {
            throw new IllegalArgumentException("INVALID_GAMMA_TRIAL_SETTINGS");
        }
        URI uri = URI.create("http://127.0.0.1:" + port + "/");
        HttpClient client = HttpClient.newBuilder()
            .proxy(HttpClient.Builder.NO_PROXY)
            .followRedirects(HttpClient.Redirect.NEVER)
            .connectTimeout(Duration.ofSeconds(5))
            .build();
        ProviderHttp transport = new ProviderHttp(client, Duration.ofSeconds(timeout), 1_048_576);
        String profile = System.getenv().getOrDefault("PAYSE_GAMMA_QWEN_PROFILE", "full");
        if (!Set.of("full", "separate").contains(profile)) {
            throw new IllegalArgumentException("UNKNOWN_LOCAL_PROFILE");
        }
        return (instructions, schema) -> new LocalLlmSmoke(uri, key, transport, instructions,
            schema, limit, JSON.createObjectNode().put("profile", profile), false);
    }

    /**
     * 한 요청의 지침과 규격을 동일한 모델 템플릿·토크나이저에 연결한다.
     * @created 2026-11-30
     * @usedBy LocalLlmSmoke.main
     */
    LocalLlmSmoke(URI endpoint, String key, ProviderHttp http, String instructions, ObjectNode schema,
        int outputLimit, ObjectNode measurements, boolean boundEvidence) {
        this.endpoint = endpoint;
        this.key = key;
        this.http = http;
        this.instructions = instructions;
        this.schema = schema;
        this.outputLimit = outputLimit;
        this.measurements = measurements;
        this.boundEvidence = boundEvidence;
    }

    /**
     * 로컬 HTTP 오류를 기존 모델 실행 단계와 전송 여부로 전달한다.
     * @created 2026-11-30
     * @usedBy LocalLlmSmoke.countInput, LocalLlmSmoke.generate
     */
    private JsonNode post(String path, JsonNode body, ModelFailure.Stage stage) {
        try {
            return http.post(endpoint.resolve(path), key, body);
        } catch (ProviderHttp.ProviderFailure failure) {
            throw new ModelFailure(failure.getMessage(), stage, failure.mayHaveBeenSent());
        }
    }

    /**
     * 생성에 실제 쓰일 토큰 배열을 확정한다. 원천 문자열은 채팅 제어 토큰으로 해석하지 않는다.
     * @created 2026-11-30
     * @usedBy AnalysisService.analyzeForStorage
     */
    @Override
    public long countInput(JsonNode input) {
        long start = System.nanoTime();
        try {
            long size = countTokens(input);
            measurements.put("countedInputTokens", size);
            return size;
        } finally {
            measurements.put("countMs", (System.nanoTime() - start) / 1_000_000);
        }
    }

    /**
     * 동일한 토큰 배열을 생성 경로에 보관한다.
     * @created 2026-11-30
     * @usedBy LocalLlmSmoke.countInput
     */
    private long countTokens(JsonNode input) {
        wireSchema = boundEvidence ? scopeRows(schema, input) : schema;
        String profile = measurements.path("profile").asString("");
        boolean separate = "separate".equals(profile);
        grounded = separate ? new GroundedRows(schema, input) : null;
        counted = input.deepCopy();
        if (separate) {
            var sequences = JSON.createArrayNode();
            int size = 0;
            for (ObjectNode packet : grounded.sequences()) {
                ArrayNode encoded = tokenize(GroundedRows.instructions(packet), packet);
                if (encoded.size() + 128 > 4096) {
                    throw new ModelFailure(Provider.INPUT_TOKEN_LIMIT, ModelFailure.Stage.INPUT_COUNT, false);
                }
                size += encoded.size();
                sequences.add(encoded);
            }
            tokens = sequences;
            return size;
        }
        tokens = tokenize(instructions + "\nJSON Schema:\n" + wireSchema, input);
        return tokens.size();
    }

    /** Render and count the exact local-model template once, retaining the original token IDs. */
    private ArrayNode tokenize(String system, JsonNode evidence) {
        var template = JSON.createObjectNode();
        var messages = template.putArray("messages");
        messages.addObject().put("role", "system").put("content", system);
        messages.addObject().put("role", "user").put("content", evidence.toString().replace("<", "\\u003c"));
        JsonNode prompt = post("/apply-template", template, ModelFailure.Stage.INPUT_COUNT).get("prompt");
        if (prompt == null || !prompt.isString() || prompt.asString().isBlank()) {
            throw new ModelFailure(Provider.INPUT_TOKENS_UNAVAILABLE, ModelFailure.Stage.INPUT_COUNT, false);
        }
        var body = JSON.createObjectNode().put("content", prompt.asString()).put("add_special", true)
            .put("parse_special", true);
        JsonNode ids = post("/tokenize", body, ModelFailure.Stage.INPUT_COUNT).get("tokens");
        if (!(ids instanceof ArrayNode array) || array.isEmpty()
            || !array.valueStream().allMatch(id -> id.isIntegralNumber() && id.asLong() >= 0)) {
            throw new ModelFailure(Provider.INVALID_TOKEN_COUNT, ModelFailure.Stage.INPUT_COUNT, false);
        }
        return array;
    }

    /**
     * 모델이 인용할 수 있는 ID와 기존 분류의 제약을 항목별 JSON Schema에 담는다.
     * 의미·이유·유보·보존·근거 선택은 여전히 모델의 응답을 검증한다.
     * @created 2026-11-30
     * @usedBy LocalLlmSmoke.countTokens
     */
    private static ObjectNode scopeRows(ObjectNode schema, JsonNode input) {
        ObjectNode scoped = schema.deepCopy();
        var rows = (ObjectNode) scoped.at("/properties/rows");
        var template = (ObjectNode) rows.get("items");
        var definitions = scoped.putObject("$defs");
        Set<String> scopedFields = Set.of("i", "e", "q", "c");
        for (String field : template.get("properties").propertyNames()) {
            if (!scopedFields.contains(field)) {
                definitions.set(field, template.get("properties").get(field));
            }
        }
        var variants = rows.putObject("items").putArray("anyOf");
        for (JsonNode packet : input.get("items")) {
            var variant = template.deepCopy();
            var fields = (ObjectNode) variant.get("properties");
            for (String field : definitions.propertyNames()) {
                fields.putObject(field).put("$ref", "#/$defs/" + field);
            }
            fields.putObject("i").set("const", packet.get("itemKey"));
            if (fields.has("q")) {
                fields.putObject("q").set("const", packet.get("candidateKey"));
            }
            ((ObjectNode) fields.at("/e/items")).set("enum", packet.get("evidenceTransactionIds").deepCopy());
            if (fields.has("c")) {
                JsonNode target = packet.get("targetTransactionId");
                String current = null;
                for (JsonNode entry : packet.get("existingClassifications")) {
                    if (target.equals(entry.get("transactionId"))) {
                        current = entry.path("value").asString(null);
                    }
                }
                boolean paired = packet.get("relations").valueStream().anyMatch(link ->
                    "internal_transfer".equals(link.path("kind").asString())
                        && (target.equals(link.get("fromId")) || target.equals(link.get("toId"))));
                var choice = (ObjectNode) fields.get("c");
                var allowed = choice.get("enum");
                var narrowed = choice.putArray("enum");
                for (JsonNode value : allowed) {
                    String code = value.asString();
                    boolean supported = current == null
                        ? !"card_payment".equals(code) && (!"internal_transfer".equals(code) || paired)
                        : code.equals(current);
                    if (code.startsWith("?") || supported) {
                        narrowed.add(code);
                    }
                }
            }
            variants.add(variant);
        }
        return scoped;
    }

    /**
     * 계수한 토큰만 사용해 구조화 결과를 한 번 생성한다. 기술 실패는 의미 유보와 구별한다.
     * @created 2026-11-30
     * @usedBy AnalysisService.analyzeForStorage
     */
    @Override
    public ModelReply generate(JsonNode input) {
        long start = System.nanoTime();
        try {
            return complete(input);
        } finally {
            long end = System.nanoTime();
            measurements.put("generationMs", (end - start) / 1_000_000);
            measurements.put("providerReturnedNs", end);
        }
    }

    /**
     * 로컬 엔진의 생성 완료 상태와 계측값을 파싱한다.
     * @created 2026-11-30
     * @usedBy LocalLlmSmoke.generate
     */
    private ModelReply complete(JsonNode input) {
        if (tokens == null || !input.equals(counted)) {
            throw new ModelFailure(Provider.INVALID_TOKEN_COUNT, ModelFailure.Stage.GENERATION, false);
        }
        if ("separate".equals(measurements.path("profile").asString(""))) {
            return completeSeparated();
        }
        var request = JSON.createObjectNode().put("n_predict", outputLimit).put("temperature", 0)
            .put("seed", 42).put("cache_prompt", false).put("stream", false);
        request.set("prompt", tokens);
        request.set("json_schema", wireSchema);
        int inputSize = tokens.size();
        tokens = null;
        JsonNode result = post("/completion", request, ModelFailure.Stage.GENERATION);
        JsonNode timing = result.path("timings");
        if (timing.path("prompt_ms").isNumber() && timing.path("predicted_ms").isNumber()) {
            measurements.put("modelPromptMs", timing.get("prompt_ms").asDouble());
            measurements.put("modelDecodeMs", timing.get("predicted_ms").asDouble());
        }
        if (!result.path("tokens_evaluated").isIntegralNumber()
            || result.path("tokens_evaluated").asLong() != inputSize
            || !result.path("tokens_predicted").isIntegralNumber()
            || result.path("tokens_predicted").asLong() < 0) {
            return new ModelReply(null, null, Provider.INVALID_PROVIDER_RESPONSE);
        }
        var usage = new TokenUsage(inputSize, null, result.get("tokens_predicted").asLong());
        if (!result.path("stop").asBoolean(false) || result.path("truncated").asBoolean(false)
            || !java.util.Set.of("eos", "word").contains(result.path("stop_type").asString(""))) {
            return new ModelReply(null, usage, Provider.INCOMPLETE_RESPONSE);
        }
        try {
            if (result.get("content") != null && result.get("content").isString()
                && JSON.readTree(result.get("content").asString()) instanceof ObjectNode output) {
                return new ModelReply(output, usage, null);
            }
        } catch (tools.jackson.core.JacksonException invalid) {
            // 원문이나 파서 예외에 들어 있는 생성 텍스트를 로그로 보내지 않는다.
        }
        return new ModelReply(null, usage, Provider.INVALID_PROVIDER_RESPONSE);
    }

    /**
     * 한 로컬 생성 요청 안에서 거래별 문맥을 분리하고 원래 행 순번과 실측 토큰을 대조한다.
     * @created 2026-11-30
     * @usedBy complete
     */
    private ModelReply completeSeparated() {
        ArrayNode issued = tokens;
        tokens = null;
        int count = issued.size();
        if (count == 0 || count > outputLimit) {
            throw new ModelFailure(Provider.INVALID_TOKEN_COUNT, ModelFailure.Stage.GENERATION, false);
        }
        int perSequence = Math.min(128, outputLimit / count);
        ObjectNode request = JSON.createObjectNode().put("n_predict", perSequence)
            .put("temperature", 0).put("seed", 42).put("cache_prompt", false).put("stream", false)
            .put("grammar", grounded.sequenceGrammar());
        request.set("prompt", issued);
        JsonNode response;
        try {
            response = http.postLocalBatch(endpoint.resolve("/completion"), key, request);
        } catch (ProviderHttp.ProviderFailure failure) {
            throw new ModelFailure(failure.getMessage(), ModelFailure.Stage.GENERATION, failure.mayHaveBeenSent());
        }
        List<JsonNode> replies = response.isArray() ? response.valueStream().toList() : List.of(response);
        if (replies.size() != count) return new ModelReply(null, null, Provider.INVALID_PROVIDER_RESPONSE);
        List<String> codes = new ArrayList<>(java.util.Collections.nCopies(count, null));
        long inputCount = 0;
        long outputCount = 0;
        boolean complete = true;
        for (JsonNode row : replies) {
            long index = row.path("index").asLong(-1);
            long predicted = row.path("tokens_predicted").asLong(-1);
            if (!row.path("index").isIntegralNumber() || index < 0 || index >= count
                    || codes.get((int) index) != null || !row.path("tokens_evaluated").isIntegralNumber()
                    || row.get("tokens_evaluated").asLong() != issued.get((int) index).size()
                    || !row.path("tokens_predicted").isIntegralNumber() || predicted < 0 || predicted > perSequence) {
                return new ModelReply(null, null, Provider.INVALID_PROVIDER_RESPONSE);
            }
            codes.set((int) index, row.path("content").asString(""));
            inputCount += issued.get((int) index).size();
            outputCount += predicted;
            complete &= row.path("content").isString() && row.path("stop").asBoolean(false)
                && !row.path("truncated").asBoolean(false)
                && Set.of("eos", "word").contains(row.path("stop_type").asString(""));
        }
        var usage = new TokenUsage(inputCount, null, outputCount);
        if (complete) {
            try {
                return new ModelReply(grounded.restoreSequences(codes), usage, null);
            } catch (IllegalArgumentException invalidChoice) {
                // A rejected generation is never converted to an uncertain classification.
            }
        }
        return new ModelReply(null, usage, Provider.INVALID_PROVIDER_RESPONSE);
    }

    /**
     * 입력 파일에서 합성 사례만 가져와 실제 저장용 검증 결과의 판정 코드와 계측값만 내보낸다.
     * @created 2026-11-30
     * @usedBy localLlmSmoke Gradle task
     */
    public static void main(String[] args) throws Exception {
        if (args.length == 2 && "--check-scope".equals(args[0])) {
            checkScope(JSON.readTree(Files.readString(Path.of(args[1]))));
            return;
        }
        int port = Integer.parseInt(System.getenv("PAYSE_SMOKE_PORT"));
        URI endpoint = new URI("http", null, "127.0.0.1", port, "/", null, null);
        String key = System.getenv("PAYSE_SMOKE_KEY");
        boolean benchmark = "development".equals(System.getenv("PAYSE_SMOKE_SUITE"));
        JsonNode fixtures = JSON.readTree(Files.readString(Path.of(args[benchmark ? 1 : 0])));
        String[] profiles = System.getenv().getOrDefault("PAYSE_SMOKE_PROFILES", "full").split(",");
        String boundaryRules = Files.readString(Path.of(args[2]));
        var report = JSON.createObjectNode();
        var rows = report.putArray("cases");
        try (var client = HttpClient.newBuilder().proxy(HttpClient.Builder.NO_PROXY)
            .followRedirects(HttpClient.Redirect.NEVER).connectTimeout(Duration.ofSeconds(5))
            .version(HttpClient.Version.HTTP_1_1).build()) {
            var http = new ProviderHttp(client, Duration.ofSeconds(120), 2_000_000);
            int index = 0;
            for (String code : System.getenv("PAYSE_SMOKE_CASES").split(",")) {
                if (!code.matches("C[0-9]{3}") || !(fixtures.get(code) instanceof ObjectNode payload)) {
                    throw new IllegalArgumentException("UNKNOWN_SYNTHETIC_CASE");
                }
                for (int offset = 0; offset < profiles.length; offset++) {
                    String profile = profiles[(index + offset) % profiles.length];
                    var row = rows.addObject().put("case", code).put("profile", profile);
                    boolean bound = "bound".equals(profile);
                    boolean guided = Set.of("guided", "full-guided", "bound").contains(profile);
                    String extra = guided ? "\n" + boundaryRules : "";
                    ModelFactory model = (instructions, schema) -> new LocalLlmSmoke(
                        endpoint, key, http, instructions + extra, schema, benchmark ? 4000 : 1200, row, bound
                    );
                    ModelFactory wire = switch (profile) {
                        case "full", "full-guided", "separate" -> model;
                        case "compact", "guided", "bound" -> CompactModel.factory(model);
                        default -> throw new IllegalArgumentException("UNKNOWN_SMOKE_PROFILE");
                    };
                    var service = new AnalysisService(wire, 12000);
                    report.put("promptVersion", service.promptVersion());
                    if (wire != model) {
                        report.put("compactVersion", CompactModel.version());
                    }
                    runCase(service, payload, row, benchmark);
                    System.out.printf("PAYSE %s %s %s %d ms%n", code, profile,
                        row.has("failure") ? row.get("failure").asString() : "validated",
                        row.get("elapsedMs").asLong());
                }
                index++;
            }
        }
        Files.writeString(Path.of(System.getenv("PAYSE_SMOKE_RESULT")), report.toString());
    }

    /**
     * 승인된 기존 카드대금·실제 이체 관계·대상별 근거를 제약식이 제거하거나 섞지 않는지 검사한다.
     * @created 2026-11-30
     * @usedBy localLlmScopeCheck Gradle task
     */
    private static void checkScope(JsonNode fixtures) {
        for (String name : new String[]{"C061", "C062", "C104", "existing", "C105"}) {
            boolean existing = "existing".equals(name);
            ObjectNode payload = (ObjectNode) fixtures.get(existing ? "C062" : name).deepCopy();
            if (existing) {
                var entry = ((ArrayNode) payload.get("currentClassifications")).addObject();
                entry.set("transactionId", payload.at("/items/0/targetTransactionId"));
                entry.put("value", "card_payment");
            }
            var mapper = new InputMapper(payload, new AnalysisContract());
            JsonNode grouped = mapper.groupedInput();
            var compact = new CompactOutput(mapper.storageSchema());
            var scoped = scopeRows(compact.schema(), grouped);
            JsonNode fields = scoped.at("/properties/rows/items/anyOf/0/properties");
            JsonNode packet = grouped.at("/items/0");
            if (!fields.at("/e/items/enum").equals(packet.get("evidenceTransactionIds"))
                || !fields.at("/i/const").equals(packet.get("itemKey"))) {
                throw new IllegalStateException("EVIDENCE_SCOPE_MISMATCH");
            }
            if (!fields.has("c")) {
                if (!fields.at("/q/const").equals(packet.get("candidateKey"))) {
                    throw new IllegalStateException("CANDIDATE_SCOPE_MISMATCH");
                }
                continue;
            }
            var choices = fields.at("/c/enum").valueStream().map(JsonNode::asString).toList();
            if (choices.contains("card_payment") != existing
                || choices.contains("internal_transfer") != "C061".equals(name)
                || !choices.contains("?insufficient_evidence")
                || ("C104".equals(name) && (!choices.contains("expense") || choices.contains("income")))) {
                throw new IllegalStateException("BASIC_SCOPE_MISMATCH");
            }
        }
    }

    /**
     * 한 묶음을 한 번 호출해 Java 복원·검증을 거친 판단과 단계별 지연만 내보낸다.
     * @created 2026-11-30
     * @usedBy LocalLlmSmoke.main
     */
    private static void runCase(AnalysisService service, ObjectNode payload, ObjectNode row, boolean benchmark) {
        long start = System.nanoTime();
        try {
            var result = service.analyzeForStorage(payload);
            long end = System.nanoTime();
            if (row.has("providerReturnedNs")) {
                row.put("restoreVerifyMs", (end - row.get("providerReturnedNs").asLong()) / 1_000_000.0);
            }
            row.put("elapsedMs", (end - start) / 1_000_000);
            if (result.usage() != null) {
                row.put("inputTokens", result.usage().inputTokens());
                row.put("outputTokens", result.usage().outputTokens());
            }
            if (result.failure() != null) {
                row.put("failure", result.failure());
                return;
            }
            var items = row.putArray("items");
            for (var item : result.output().get("items")) {
                var prediction = items.addObject();
                prediction.set("itemKey", item.get("itemKey"));
                prediction.set("meaning", item.get("meaning").get("value"));
                prediction.set("meaningStatus", item.get("meaning").get("status"));
                prediction.set("meaningReason", item.get("meaning").get("reasonCode"));
                if (item.has("classification")) {
                    prediction.set("basicType", item.get("classification").get("value"));
                    prediction.set("basicStatus", item.get("classification").get("status"));
                }
                prediction.put("evidenceCount", item.get("evidenceTransactionIds").size());
                if (benchmark) {
                    prediction.set("evidenceTransactionIds", item.get("evidenceTransactionIds"));
                }
            }
            row.put("validatedMemories", result.memories().size());
        } catch (ModelFailure failure) {
            row.put("failure", failure.getMessage());
            row.put("stage", failure.stage().name());
            row.put("mayHaveBeenSent", failure.mayHaveBeenSent());
            row.put("elapsedMs", (System.nanoTime() - start) / 1_000_000);
        } finally {
            row.remove("providerReturnedNs");
        }
    }
}

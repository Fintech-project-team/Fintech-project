package com.payse.api.analysis.service;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

import com.payse.ai.analysis.mapper.InputMapper;
import com.payse.ai.analysis.validation.AnalysisContract;
import com.payse.api.ApiTestConstants.AnalysisConfig;
import com.payse.api.ApiTestConstants.AnalysisFields;
import com.payse.api.ApiTestConstants.AnalysisHttp;
import com.payse.api.ApiTestConstants.AnalysisPaths;
import com.payse.api.ApiTestConstants.GammaLocal;
import com.payse.api.ApiTestConstants.FinanceFields;
import com.payse.api.ApiTestConstants.FinancePaths;
import com.payse.api.PayseApiApplication;
import com.payse.api.auth.crypto.AuthCrypto;
import com.payse.api.auth.mapper.AuthRepository;
import com.payse.api.auth.mapper.AuthTransactions;
import com.payse.api.finance.mapper.FinancialRepository;
import com.zaxxer.hikari.HikariConfig;
import com.zaxxer.hikari.HikariDataSource;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.SecureRandom;
import java.time.Duration;
import java.util.ArrayList;
import java.util.Base64;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.ExecutorCompletionService;
import java.util.concurrent.Executors;
import org.junit.jupiter.api.Test;
import org.springframework.boot.SpringApplication;
import org.springframework.boot.web.server.context.WebServerApplicationContext;
import org.springframework.context.ConfigurableApplicationContext;
import org.springframework.jdbc.core.JdbcTemplate;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * 명시 승인한 실행기에서만 실제 OpenAI·폐기 DB·HTTP·로컬 키 저장을 검증한다.
 * @created 2026-11-03
 * @usedBy Gradle gammaLiveTest, gamma_local.py
 */
class GammaLiveTest {
    private ConfigurableApplicationContext context;
    private JdbcTemplate admin;
    private final Map<String, Object> properties = new HashMap<>();
    private final HttpClient client = HttpClient.newBuilder()
        .connectTimeout(Duration.ofSeconds(5))
        .build();
    private String base;
    private String token;
    private final ObjectNode summary = AnalysisJson.JSON.createObjectNode();

    /**
     * 감마 합성 해석을 실제 실행하고 재시작·재조회에서 추가 모델 호출이 없음을 확인한다.
     * @created 2026-11-03
     * @usedBy 명시 승인된 JUnit 실행
     * @modified 2026-11-03 - 동결된 연간 사례의 결과를 정답 없이 수집하고 실패를 보존
     * @modified 2026-11-04 - 감마 전용 제한 동시 실행·전체 경과시간·실패 보존
     * @modified 2026-11-30 - 로컬 모델의 계좌 가져오기와 새 세션의 저장 해석 동일성 확인
     */
    @Test
    void verifiesLiveAnalysisAndEncryptedRecovery() throws Exception {
        assertEquals(GammaLocal.APPROVED, setting(GammaLocal.ENV_LIVE));
        String jdbc = setting(GammaLocal.ENV_JDBC_URL);
        assertTrue(jdbc.matches(
            "jdbc:postgresql://127\\.0\\.0\\.1:[0-9]+/payse_auth_test_gamma_local"
        ));
        HikariConfig config = new HikariConfig();
        config.setJdbcUrl(setting(GammaLocal.ENV_JDBC_URL));
        config.setUsername(setting(GammaLocal.ENV_ADMIN_USER));
        config.setPassword(setting(GammaLocal.ENV_ADMIN_PASSWORD));
        config.setMaximumPoolSize(2);
        try (var pool = new HikariDataSource(config)) {
            admin = new JdbcTemplate(pool);
            assertEquals(
                GammaLocal.DATABASE,
                admin.queryForObject("SELECT current_database()", String.class)
            );
            configure();
            launch();
            summary.set(AnalysisFields.VERSIONS, context.getBean(AnalysisRuntime.class).versions());
            UUID gamma = GammaLocalConfig.owner();
            token = login(gamma);
            long importStarted = System.nanoTime();
            if (localQwen()) {
                var frozen = AnalysisJson.JSON.readTree(Path.of(setting("SOURCE_FILE")).toFile());
                new GammaTrialImport(this, token).run(frozen, summary.putObject("accountImport"));
            }
            var source = source(token);
            assertEquals(1825, source.path(AnalysisFields.TRANSACTIONS).size());
            assertEquals(9, source.path(AnalysisFields.ACCOUNTS).size());
            Map<String, String> before = fingerprint();
            summary.put(
                GammaLocal.SOURCE_TRANSACTIONS,
                source.path(AnalysisFields.TRANSACTIONS).size()
            );
            summary.put(GammaLocal.SOURCE_ACCOUNTS, source.path(AnalysisFields.ACCOUNTS).size());

            JsonNode seeds = AnalysisJson.JSON.readTree(Path.of(GammaLocal.SEEDS).toFile());
            for (JsonNode account : seeds.path(AnalysisFields.USERS)) {
                UUID other = UUID.fromString(account.path(AnalysisFields.USER_ID).asString());
                if (!other.equals(gamma)) {
                    String otherToken = login(other);
                    send(
                        AnalysisHttp.POST,
                        AnalysisPaths.ANALYSIS_JOBS_PATH,
                        AnalysisJson.JSON.createObjectNode(),
                        otherToken,
                        403
                    );
                    send(AnalysisHttp.GET, AnalysisPaths.SNAPSHOT_PATH, null, otherToken, 200);
                }
            }
            send(
                AnalysisHttp.POST,
                AnalysisPaths.ANALYSIS_JOBS_PATH,
                AnalysisJson.JSON.createObjectNode(),
                null,
                401
            );
            assertEquals(0, calls());
            summary.put(GammaLocal.OTHERS_BLOCKED, true);

            Path inputFile = Path.of(setting(GammaLocal.ENV_INPUTS));
            JsonNode cases = AnalysisJson.JSON.readTree(inputFile.toFile());
            boolean evaluation = GammaLocal.APPROVED.equals(
                System.getenv(GammaLocal.ENV_EVALUATION)
            );
            var outcomes = summary.putArray(GammaLocal.CASES);
            List<ObjectNode> requests = new ArrayList<>();
            List<String> resultIds = new ArrayList<>();
            Map<String, String> savedDigests = new HashMap<>();
            int parallel = GammaLocalConfig.parallelism();
            summary.put(GammaLocal.PARALLELISM, parallel);
            long pipelineStarted = System.nanoTime();
            int next = 0;
            int active = 0;
            int maximumActive = 0;
            int consecutiveFailures = 0;
            boolean stopped = false;
            try (var executor = Executors.newFixedThreadPool(parallel)) {
                var completed = new ExecutorCompletionService<CompletedCase>(executor);
                while (next < cases.size() || active > 0) {
                    while (next < cases.size() && active < parallel && !stopped) {
                        JsonNode testCase = cases.get(next++);
                        completed.submit(() -> executeCase(testCase, source, evaluation));
                        active++;
                        maximumActive = Math.max(maximumActive, active);
                    }
                    if (active == 0) {
                        break;
                    }
                    CompletedCase result = completed.take().get();
                    active--;
                    outcomes.add(result.outcome());
                    if (result.resultId() != null) {
                        requests.add(result.input());
                        resultIds.add(result.resultId());
                        if (localQwen()) {
                            savedDigests.put(result.resultId(),
                                result.outcome().get("savedItemsDigest").asString());
                        }
                        consecutiveFailures = 0;
                    } else {
                        consecutiveFailures++;
                        stopped = stopped || consecutiveFailures >= 3;
                    }
                    Files.writeString(
                        Path.of(setting(GammaLocal.ENV_REPORT)),
                        summary.toPrettyString()
                    );
                }
            }
            summary.put(
                GammaLocal.PIPELINE_MILLIS,
                (System.nanoTime() - pipelineStarted) / 1_000_000
            );
            if (localQwen()) {
                summary.put("importThroughLastQueryMs",
                    (System.nanoTime() - importStarted) / 1_000_000);
            }
            summary.put(GammaLocal.MAX_ACTIVE, maximumActive);
            long modelCalls = localDeployment() ? calls() : admin.queryForObject(
                "SELECT count(*) FROM payse.analysis_cost_calls WHERE category='model' "
                    + "AND dispatched_at IS NOT NULL",
                Long.class
            );
            if (evaluation) {
                assertTrue(modelCalls <= cases.size());
                summary.put(GammaLocal.EVALUATION_COMPLETE, outcomes.size() == cases.size());
            } else {
                assertEquals(3L, modelCalls);
            }
            if (localDeployment()) {
                assertEquals(0L, admin.queryForObject("SELECT count(*) FROM payse.analysis_cost_calls", Long.class));
            }
            long kmsCalls = admin.queryForObject(
                "SELECT count(*) FROM payse.analysis_cost_calls WHERE category='kms'",
                Long.class
            );
            assertEquals(0L, kmsCalls);
            long beforeRestart = calls();
            long recoveryStarted = System.nanoTime();
            if (localQwen()) {
                send(AnalysisHttp.DELETE, FinancePaths.CURRENT_SESSION_PATH, null, token, 204);
                send(AnalysisHttp.GET, FinancePaths.SNAPSHOT_PATH, null, token, 401);
            }
            context.close();
            context = null;
            launch();
            if (localQwen()) {
                token = login(gamma);
            }
            for (int index = 0; index < requests.size(); index++) {
                ObjectNode input = requests.get(index);
                if (localQwen()) {
                    ((ObjectNode) input.get(AnalysisFields.CONTEXT))
                        .put(AnalysisFields.LOCAL_SESSION_EPOCH, 2);
                }
                ObjectNode restored = query(input, resultIds.get(index));
                assertEquals(
                    GammaLocal.AVAILABLE,
                    restored.path(AnalysisFields.RESULT_AVAILABILITY).asString()
                );
                assertEquals(
                    resultIds.get(index),
                    restored.path(AnalysisFields.RESULT_ID).asString()
                );
                if (localQwen()) {
                    assertEquals(savedDigests.get(resultIds.get(index)), itemsDigest(restored));
                }
            }
            assertEquals(beforeRestart, calls());
            assertEquals(before, fingerprint());
            summary.put(GammaLocal.RESTART_RECOVERY, true);
            summary.put(GammaLocal.SOURCES_PRESERVED, true);
            summary.put(GammaLocal.KMS_CALLS, 0);
            if (localQwen()) {
                summary.put("newSessionRecoveredResults", resultIds.size());
                summary.put("additionalRecoveryCalls", calls() - beforeRestart);
                long recovered = System.nanoTime();
                summary.put("restartAndRecoveryMs", (recovered - recoveryStarted) / 1_000_000);
                summary.put("importThroughRecoveryMs", (recovered - importStarted) / 1_000_000);
            }
            boolean successful = outcomes.size() == cases.size();
            for (JsonNode outcome : outcomes) {
                successful = successful
                    && GammaLocal.SUCCEEDED.equals(outcome.path(AnalysisFields.STATE).asString())
                    && GammaLocal.AVAILABLE.equals(
                        outcome.path(AnalysisFields.RESULT_AVAILABILITY).asString()
                    );
            }
            summary.put(GammaLocal.PASSED, successful);
            if (!evaluation) {
                assertTrue(successful, GammaLocal.ANALYSIS_FAILED);
            }
        } finally {
            if (context != null) {
                context.close();
            }
            Files.writeString(Path.of(setting(GammaLocal.ENV_REPORT)), summary.toPrettyString());
        }
    }

    /**
     * 한 요청의 입력·결과를 작업 간 공유 없이 수집기에 전달한다.
     * @created 2026-11-04
     * @usedBy executeCase, verifiesLiveAnalysisAndEncryptedRecovery
     */
    private record CompletedCase(ObjectNode input, ObjectNode outcome, String resultId) {}

    /**
     * 실제 인증·허가·공급자·암호화·조회 경로를 한 번만 실행한다.
     * @created 2026-11-04
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     * @modified 2026-11-04 - 사전 동결한 EX-B 갱신 입력의 실행 종류를 보존
     * @modified 2026-11-30 - 계좌 선택 후 모델 입력이 과거 비교 사례와 같은지 확인
     */
    private CompletedCase executeCase(JsonNode testCase, JsonNode source, boolean evaluation) {
        ObjectNode input = ((ObjectNode) testCase.path(AnalysisFields.INPUT)).deepCopy();
        ObjectNode inputContext = (ObjectNode) input.path(AnalysisFields.CONTEXT);
        var versionFields = List.of(
            AnalysisFields.DATA_VERSION,
            AnalysisFields.SOURCE_VERSION,
            AnalysisFields.AS_OF,
            AnalysisFields.RULE_VERSION
        );
        for (String field : versionFields) {
            inputContext.set(field, source.get(field));
        }
        String name = testCase.path(AnalysisFields.NAME).asString();
        ObjectNode outcome = AnalysisJson.JSON.createObjectNode().put(AnalysisFields.NAME, name);
        if (localQwen()) {
            var selected = inputContext.putArray(AnalysisFields.SELECTED_ACCOUNT_IDS);
            source.path(FinanceFields.ACCOUNTS).valueStream()
                .filter(account -> account.path(FinanceFields.INCLUDED).asBoolean())
                .forEach(account -> selected.add(account.get(FinanceFields.ACCOUNT_ID)));
            assertEquals(6, selected.size());
            var archive = ((ObjectNode) testCase.get(AnalysisFields.INPUT)).deepCopy();
            ((ObjectNode) archive.get(AnalysisFields.CONTEXT))
                .set(AnalysisFields.AS_OF, inputContext.get(AnalysisFields.AS_OF));
            var facts = new AnalysisEvidence().modelFacts(
                GammaLocalConfig.owner(),
                (ObjectNode) source,
                input
            );
            var contract = new AnalysisContract();
            var oldInput = new InputMapper(archive, contract, facts);
            var current = new InputMapper(input, contract, facts);
            assertTrue(oldInput.groupedInput().equals(current.groupedInput()));
            assertTrue(oldInput.storageSchema().equals(current.storageSchema()));
            outcome.put("sameModelVisibleInput", true);
        }
        long started = System.nanoTime();
        String resultId = null;
        try {
            String trigger = testCase.path(AnalysisFields.TRIGGER_KIND)
                .asString(GammaLocal.TRIGGER_NORMAL);
            assertTrue(java.util.Set.of("A", "B").contains(trigger));
            outcome.put(AnalysisFields.TRIGGER_KIND, trigger);
            String job = submit(input, trigger);
            ObjectNode status = await(job, GammaLocal.SUCCEEDED);
            outcome.put(AnalysisFields.STATE, status.path(AnalysisFields.STATE).asString());
            if (!status.path(AnalysisFields.STATE).asString().equals(GammaLocal.SUCCEEDED)) {
                outcome.set(AnalysisFields.ERROR, status.path(AnalysisFields.ERROR).deepCopy());
                return new CompletedCase(input, outcome, null);
            }
            String result = status.path(AnalysisFields.RESULT_ID).asString();
            assertFalse(result.isBlank());
            ObjectNode retrieved = query(input, result);
            outcome.set(
                AnalysisFields.RESULT_AVAILABILITY,
                retrieved.path(AnalysisFields.RESULT_AVAILABILITY)
            );
            outcome.set(
                AnalysisFields.ITEM_AVAILABILITY,
                retrieved.path(AnalysisFields.RESULT).path(AnalysisFields.ITEM_AVAILABILITY)
                    .deepCopy()
            );
            if (evaluation) {
                var interpretations = outcome.putArray(GammaLocal.INTERPRETATIONS);
                for (JsonNode item : retrieved.path(AnalysisFields.RESULT)
                    .path(AnalysisFields.ITEMS)) {
                    interpretations.add(item.path(AnalysisFields.INTERPRETATION).deepCopy());
                }
            }
            assertEquals(
                GammaLocal.AVAILABLE,
                retrieved.path(AnalysisFields.RESULT_AVAILABILITY).asString()
            );
            assertEquals(result, retrieved.path(AnalysisFields.RESULT_ID).asString());
            outcome.put(GammaLocal.STORED_AND_RETRIEVED, true);
            if (localQwen()) {
                outcome.put("savedItemsDigest", itemsDigest(retrieved));
            }
            outcome.set(GammaLocal.MEANING_CODES, meaningCodes(retrieved));
            resultId = result;
        } catch (Exception | AssertionError failure) {
            // No exception text: provider data or authentication values must not enter reports.
            outcome.put(AnalysisFields.STATE, GammaLocal.FAILED);
            outcome.put(AnalysisFields.ERROR, failure.getClass().getSimpleName());
        } finally {
            outcome.put(GammaLocal.ELAPSED_MILLIS, (System.nanoTime() - started) / 1_000_000);
        }
        return new CompletedCase(input, outcome, resultId);
    }

    /**
     * DB 자격은 하위 프로세스 환경에서만 읽고 테스트 인증 키는 메모리에 생성한다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     */
    private void configure() {
        properties.put(AnalysisConfig.SERVER_PORT, "0");
        properties.put(AnalysisConfig.SERVER_ADDRESS, GammaLocal.LOOPBACK);
        properties.put(AnalysisConfig.BANNER_MODE, GammaLocal.BANNER_OFF);
        properties.put(AnalysisConfig.PAYSE_AUTH_PEER_MODE, GammaLocal.PEER_DIRECT);
        properties.put(AnalysisConfig.PAYSE_JDBC_URL, setting(GammaLocal.ENV_JDBC_URL));
        properties.put(AnalysisConfig.PAYSE_DB_USER, setting(GammaLocal.ENV_DB_USER));
        properties.put(AnalysisConfig.PAYSE_DB_PASSWORD, setting(GammaLocal.ENV_DB_PASSWORD));
        properties.put(AnalysisConfig.PAYSE_DB_MAX_POOL_SIZE, "5");
        properties.put(AnalysisConfig.PAYSE_DB_CONNECTION_TIMEOUT_MS, "5000");
        properties.put(AnalysisConfig.PAYSE_DB_VALIDATION_TIMEOUT_MS, "1000");
        properties.put(AnalysisConfig.PAYSE_AUTH_CODE_KEY_ID, GammaLocal.AUTH_KEY_ID);
        var secretProperties = List.of(
            AnalysisConfig.PAYSE_AUTH_CODE_KEY_BASE64,
            AnalysisConfig.PAYSE_AUTH_LIMIT_KEY_BASE64,
            AnalysisConfig.PAYSE_FINANCE_CURSOR_KEY_BASE64
        );
        for (String name : secretProperties) {
            byte[] secret = new byte[32];
            new SecureRandom().nextBytes(secret);
            properties.put(name, Base64.getEncoder().encodeToString(secret));
            java.util.Arrays.fill(secret, (byte) 0);
        }
        properties.put(GammaLocal.ENABLED_PROPERTY, GammaLocal.ENABLED);
        var localProperties = Map.of(
            GammaLocal.KEY_FILE_PROPERTY,
            GammaLocal.ENV_KEY_FILE,
            GammaLocal.SOURCE_PROPERTY,
            GammaLocal.ENV_SOURCE_VERSION
        );
        for (var entry : localProperties.entrySet()) {
            properties.put(GammaLocal.PREFIX + entry.getKey(), setting(entry.getValue()));
        }
        if (!localDeployment()) {
            properties.put(GammaLocal.PREFIX + GammaLocal.PROJECT_PROPERTY, setting(GammaLocal.ENV_PROJECT));
            properties.put(GammaLocal.PREFIX + GammaLocal.PRICING_PROPERTY, setting(GammaLocal.ENV_PRICING));
        }
        if (!localQwen() || deploymentProfile()) {
            properties.put(
                GammaLocal.PREFIX + GammaLocal.LLM_FILE_PROPERTY,
                setting(GammaLocal.ENV_LLM_FILE)
            );
        }
    }

    /**
     * 기존 서버와 별개인 임의 loopback 포트에서 배포 또는 비교 구성의 API를 시작한다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     * @modified 2026-11-04 - 실제 배포 프로필과 제한된 독립 재검토 구성 선택
     */
    private void launch() {
        boolean deployment = deploymentProfile();
        SpringApplication application = deployment
            ? new SpringApplication(PayseApiApplication.class)
            : new SpringApplication(PayseApiApplication.class, GammaLocalConfig.class);
        var profiles = new java.util.ArrayList<>(java.util.List.of(
            GammaLocal.PROFILE_DATABASE, GammaLocal.PROFILE_AUTH,
            GammaLocal.PROFILE_FINANCE, GammaLocal.PROFILE_ANALYSIS));
        if (deployment) {
            profiles.add("gamma-local");
            properties.put("payse.gamma-local.state-directory", setting("STATE"));
        }
        String reviewer = System.getenv("PAYSE_GAMMA_REVIEWER");
        if (reviewer != null) {
            properties.put("payse.gamma-local.review-file", reviewer);
        }
        application.setAdditionalProfiles(profiles.toArray(String[]::new));
        application.setDefaultProperties(properties);
        context = application.run();
        base = GammaLocal.HTTP_LOOPBACK
            + ((WebServerApplicationContext) context).getWebServer().getPort();
    }

    /**
     * 검증된 합성 사용자에게만 임시 인증 코드를 부여하고 실제 API로 로그인한다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     */
    private String login(UUID owner) throws Exception {
        var users = AnalysisJson.JSON
            .readTree(Path.of(GammaLocal.SEEDS).toFile())
            .path(AnalysisFields.USERS);
        JsonNode selected = null;
        for (var user : users) {
            if (owner.toString().equals(user.path(AnalysisFields.USER_ID).asString())) {
                assertTrue(selected == null);
                selected = user;
            }
        }
        assertTrue(selected != null);
        String code = String.format(
            java.util.Locale.ROOT,
            "%06d",
            new SecureRandom().nextInt(1_000_000)
        );
        int updated = admin.update(
            "UPDATE payse.users SET code_verifier=? WHERE id=?",
            context.getBean(AuthCrypto.class).codeVerifier(owner, code),
            owner
        );
        assertEquals(1, updated);
        ObjectNode body = AnalysisJson.JSON.createObjectNode()
            .put(AnalysisFields.NAME, selected.path(AnalysisFields.NAME).asString())
            .put(AnalysisFields.PHONE, selected.path(AnalysisFields.PHONE).asString())
            .put(AnalysisFields.CODE, code);
        return send(AnalysisHttp.POST, AnalysisPaths.SESSIONS_PATH, body, null, 201)
            .path(AnalysisFields.ACCESS_TOKEN)
            .asString();
    }

    /**
     * 인증된 동일 DB 연결의 원천을 사용하며 합성 verified 표식을 신뢰하지 않는다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     */
    private ObjectNode source(String bearer) {
        return context.getBean(AuthTransactions.class).run(() -> {
            String digest = context.getBean(AuthCrypto.class).tokenDigest(bearer);
            var session = context.getBean(AuthRepository.class)
                .authorize(digest)
                .orElseThrow();
            return context.getBean(FinancialRepository.class).load(session.userId());
        });
    }

    /**
     * 실제 descriptor→허용→입력 제출 순서를 한 번 실행하고 자동 재시도하지 않는다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     * @modified 2026-11-04 - 최초 연결과 상시 갱신 실행 종류를 별도 시험
     */
    private String submit(ObjectNode input, String trigger) throws Exception {
        String kind = input.path(AnalysisFields.SEMANTIC_TASK_KIND).asString();
        ObjectNode descriptor = AnalysisJson.JSON.createObjectNode()
            .put(AnalysisFields.TRIGGER_KIND, trigger)
            .put(AnalysisFields.SEMANTIC_TASK_KIND, kind)
            .put(AnalysisFields.INPUT_HASH_HINT, new AnalysisIdentity().hint(input))
            .put(AnalysisFields.IDEMPOTENCY_KEY, UUID.randomUUID().toString());
        descriptor.set(AnalysisFields.CONTEXT, input.path(AnalysisFields.CONTEXT));
        descriptor.putArray(AnalysisFields.REASON_CODES);
        var items = descriptor.putArray(AnalysisFields.ITEMS);
        for (var item : input.path(AnalysisFields.ITEMS)) {
            String itemKey = item.path(AnalysisFields.ITEM_KEY).asString();
            var target = items.addObject().put(AnalysisFields.ITEM_KEY, itemKey);
            target.set(
                AnalysisFields.EVIDENCE_TRANSACTION_IDS,
                item.path(AnalysisFields.EVIDENCE_TRANSACTION_IDS)
            );
            var candidates = target.putArray(AnalysisFields.CANDIDATE_IDS);
            if (item.path(AnalysisFields.CANDIDATE_KEY).isString()) {
                candidates.add(item.path(AnalysisFields.CANDIDATE_KEY).asString());
            }
        }
        String job = send(
            AnalysisHttp.POST,
            AnalysisPaths.ANALYSIS_JOBS_PATH,
            descriptor,
            token,
            202
        ).path(AnalysisFields.JOB_ID).asString();
        ObjectNode permit = await(job, GammaLocal.AWAITING_INPUT);
        assertEquals(GammaLocal.SUBMIT_INPUT, permit.path(AnalysisFields.ACTION).asString());
        ObjectNode request = AnalysisJson.JSON.createObjectNode()
            .put(AnalysisFields.IDEMPOTENCY_KEY, UUID.randomUUID().toString())
            .put(AnalysisFields.PERMIT, permit.path(AnalysisFields.PERMIT).asString());
        request.set(AnalysisFields.CONTEXT, input.path(AnalysisFields.CONTEXT));
        request.set(AnalysisFields.INPUT, input);
        String path = AnalysisPaths.ANALYSIS_JOB_PATH + job + AnalysisPaths.INPUT_SUFFIX;
        send(AnalysisHttp.POST, path, request, token, 202);
        return job;
    }

    /**
     * 상태만 관찰하며 실패나 완료 불명일 때 새 공급자 요청을 만들지 않는다.
     * @created 2026-11-03
     * @usedBy submit, verifiesLiveAnalysisAndEncryptedRecovery
     * @modified 2026-11-04 - 선택적 완료 대기 비교에서만 1초 주기 지연 생략
     */
    private ObjectNode await(String job, String expected) throws Exception {
        for (int iteration = 0; iteration < 85; iteration++) {
            ObjectNode state = send(
                AnalysisHttp.GET,
                AnalysisPaths.ANALYSIS_JOB_PATH + job,
                null,
                token,
                200
            );
            String actual = state.path(AnalysisFields.STATE).asString();
            if (actual.equals(expected) || actual.equals(GammaLocal.FAILED)
                || actual.equals(GammaLocal.UNKNOWN)
                || actual.equals(GammaLocal.EXPIRED) || actual.equals(GammaLocal.CANCELLED)) {
                return state;
            }
            boolean observedRunning = actual.equals("running")
                && "approved".equals(System.getenv(GammaLocal.ENV_WAIT));
            if (!observedRunning) {
                Thread.sleep(1000);
            }
        }
        throw new IllegalStateException(GammaLocal.STATE_TIMEOUT);
    }

    /**
     * 현재 입력으로 저장 결과를 복구하며 공급자 호출 여부는 별도 비용 행으로 대조한다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     */
    private ObjectNode query(ObjectNode input, String id) throws Exception {
        String kind = input.path(AnalysisFields.SEMANTIC_TASK_KIND).asString();
        ObjectNode query = AnalysisJson.JSON.createObjectNode()
            .put(AnalysisFields.SEMANTIC_TASK_KIND, kind)
            .put(AnalysisFields.RESULT_ID, id);
        query.set(AnalysisFields.CONTEXT, input.path(AnalysisFields.CONTEXT));
        query.set(AnalysisFields.INPUT, input);
        return send(AnalysisHttp.POST, AnalysisPaths.ANALYSIS_QUERY_PATH, query, token, 200);
    }

    /**
     * 실제 loopback HTTP 요청만 전송하고 오류에도 본문·토큰을 테스트 출력에 넣지 않는다.
     * @created 2026-11-03
     * @usedBy login, submit, await, query
     * @modified 2026-11-04 - 병렬 요청에서 공유 보고서 쓰기 제거
     * @modified 2026-11-04 - 명시 비교 실행의 상태 조회만 대기 헤더 추가
     * @modified 2026-11-30 - 금융 페이지 요청 공유와 로그아웃의 빈 응답 확인
     */
    ObjectNode send(String method, String path, JsonNode body, String bearer, int expected)
        throws Exception {
        var request = HttpRequest.newBuilder(URI.create(base + path))
            .timeout(Duration.ofSeconds(15))
            .header(AnalysisHttp.CONTENT_TYPE, GammaLocal.JSON_TYPE);
        if (bearer != null) {
            request.header(AnalysisHttp.AUTHORIZATION, AnalysisHttp.BEARER_PREFIX + bearer);
        }
        if (method.equals(AnalysisHttp.GET)
            && path.startsWith(AnalysisPaths.ANALYSIS_JOB_PATH)
            && "approved".equals(System.getenv(GammaLocal.ENV_WAIT))) {
            request.header(AnalysisHttp.PREFER, AnalysisHttp.WAIT);
        }
        var publisher = body == null ? HttpRequest.BodyPublishers.noBody()
            : HttpRequest.BodyPublishers.ofString(body.toString());
        request.method(method, publisher);
        var response = client.send(request.build(), HttpResponse.BodyHandlers.ofString());
        assertEquals(expected, response.statusCode(), GammaLocal.HTTP_MISMATCH);
        if (expected == 204) {
            assertTrue(response.body().isEmpty());
            return null;
        }
        return (ObjectNode) AnalysisJson.JSON.readTree(response.body());
    }

    /**
     * 배포 프로필 검사는 운영 설정 파일과 Spring 구성을 함께 사용한다.
     * @created 2026-12-05
     * @usedBy configure, launch
     */
    private static boolean deploymentProfile() {
        return GammaLocal.APPROVED.equals(System.getenv("PAYSE_GAMMA_DEPLOYMENT"));
    }

    /**
     * 배포 Qwen의 전송은 비용 행 대신 실제 분석 시도에서 추적한다.
     * @created 2026-12-05
     * @usedBy configure, calls, verifiesLiveAnalysisAndEncryptedRecovery
     */
    private static boolean localDeployment() {
        return localQwen() && deploymentProfile();
    }

    /**
     * 명시한 감마 로컬 모델 실행에만 계좌 연결과 새 세션 복구를 수행한다.
     * @created 2026-11-30
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery, executeCase, configure
     */
    private static boolean localQwen() {
        return GammaLocal.APPROVED.equals(System.getenv(GammaLocal.QWEN_TRIAL));
    }

    /**
     * 최초와 재시작 후의 해석·저장 메타데이터를 본문 노출 없이 대조한다.
     * @created 2026-11-30
     * @usedBy executeCase, verifiesLiveAnalysisAndEncryptedRecovery
     */
    private static String itemsDigest(ObjectNode result) throws Exception {
        var items = result.path(AnalysisFields.RESULT).get(AnalysisFields.ITEMS);
        byte[] body = AnalysisJson.JSON.writeValueAsBytes(items);
        return java.util.HexFormat.of().formatHex(
            java.security.MessageDigest.getInstance(GammaLocal.HASH_ALGORITHM).digest(body)
        );
    }

    /**
     * 배포 Qwen은 전송한 분석 시도, 비용을 검증하는 구성은 전송한 비용 행을 센다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     */
    private long calls() {
        if (localDeployment()) {
            return admin.queryForObject(
                "SELECT count(*) FROM payse.analysis_attempts WHERE dispatch_state <> 'notSent'", Long.class);
        }
        return admin.queryForObject(
            "SELECT count(*) FROM payse.analysis_cost_calls WHERE dispatched_at IS NOT NULL",
            Long.class
        );
    }

    /**
     * 분석 저장·인증 갱신과 별개인 모든 금융 원천과 설정의 동일성을 대조한다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     */
    private Map<String, String> fingerprint() {
        Map<String, String> result = new HashMap<>();
        var tables = admin.queryForList(
            "SELECT tablename FROM pg_tables WHERE schemaname='payse' "
                + "AND tablename NOT LIKE 'analysis_%' AND tablename NOT IN "
                + "('users','demo_sessions','auth_rate_limits') ORDER BY tablename",
            String.class
        );
        for (String table : tables) {
            assertTrue(table.matches("[a-z_]+"));
            String digest = admin.queryForObject(
                "SELECT md5(coalesce(string_agg(value,E'\\n' "
                    + "ORDER BY value),'')) FROM (SELECT to_jsonb(row)::text value FROM payse."
                    + table + " row) entries",
                String.class
            );
            result.put(table, digest);
        }
        String versions = admin.queryForObject(
            "SELECT md5(string_agg(id::text || ':' "
                + "|| data_version::text,',' ORDER BY id)) FROM payse.users",
            String.class
        );
        result.put(GammaLocal.USER_VERSIONS, versions);
        return result;
    }

    /**
     * 본문·거래 ID·이유를 저장하지 않고 제한된 분류 코드만 보고한다.
     * @created 2026-11-03
     * @usedBy verifiesLiveAnalysisAndEncryptedRecovery
     */
    private JsonNode meaningCodes(JsonNode node) {
        var codes = AnalysisJson.JSON.createArrayNode();
        var fields = List.of(
            AnalysisFields.PAYSE_TRANSACTION_TYPE,
            GammaLocal.EXPENSE_MEANING,
            AnalysisFields.STATUS
        );
        for (String field : fields) {
            for (JsonNode value : node.findValues(field)) {
                if (value.isString() && value.asString().matches("[a-z_]{1,40}")) {
                    codes.addObject()
                        .put(GammaLocal.FIELD, field)
                        .put(AnalysisFields.VALUE, value.asString());
                }
            }
        }
        return codes;
    }

    /**
     * 명시 실행기의 값만 읽고 누락을 다른 서버·자격으로 대체하지 않는다.
     * @created 2026-11-03
     * @usedBy GammaLiveTest
     */
    private static String setting(String name) {
        String value = System.getenv(GammaLocal.ENV_PREFIX + name);
        if (value == null || value.isBlank()) {
            throw new IllegalStateException(GammaLocal.MISSING_SETTING);
        }
        return value;
    }
}

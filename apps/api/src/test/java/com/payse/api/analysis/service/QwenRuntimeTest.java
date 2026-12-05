package com.payse.api.analysis.service;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

import com.payse.api.ApiTestConstants.Execution;
import com.payse.api.analysis.mapper.AnalysisCosts;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

/**
 * 일반 분석 프로필에서 로컬 추론을 선택해도 요청별 예약·운영 KMS 정책이 계속 적용된다.
 * @created 2026-12-04
 * @usedBy JUnit
 */
class QwenRuntimeTest {
    /**
     * 운영 구성 팩토리를 호출해 모델·캐시 버전·요청별 장부·운영 키 보호의 전제들을 확인한다.
     * @created 2026-12-04
     * @usedBy JUnit
     */
    @Test
    void regularProfilePreparesIndependentRequestsAndRequiresKms(@TempDir Path directory) throws Exception {
        String alias = "qwen3.5-9b-q4km-03b74727";
        Path bearer = directory.resolve("bearer");
        Path token = directory.resolve("kms-token");
        Files.writeString(bearer, "a".repeat(64));
        Files.writeString(token, "test-token");
        Path llm = directory.resolve("model.properties");
        Files.writeString(llm, "enabled=true\nprovider=qwen\nmodel=" + alias
            + "\nreasoningEffort=none\nlocalPort=18081\nlocalBearerFile=" + bearer.toString().replace('\\', '/'));
        Path settings = directory.resolve("analysis.properties");
        Files.writeString(settings, "enabled=true\nllmSettingsFile=" + llm.toString().replace('\\', '/')
            + "\nkmsTokenFile=" + token.toString().replace('\\', '/')
            + "\nkmsKey=projects/test/locations/global/keyRings/test/cryptoKeys/test"
            + "\nprojectId=" + Execution.PROJECT + "\npricingVersion=" + Execution.VERSION);
        var policy = AnalysisJson.JSON.createObjectNode().put("model", alias)
            .put("inputMicrosPerMillion", 0).put("cachedMicrosPerMillion", 0).put("outputMicrosPerMillion", 0)
            .put("countingMicros", 0).put("kmsMicros", 11).put("inputLimit", 12000).put("outputLimit", 4000);
        AnalysisCosts ledger = mock(AnalysisCosts.class);
        when(ledger.policy(Execution.PROJECT, Execution.VERSION)).thenReturn(policy);
        var runtime = new AnalysisConfiguration().analysisRuntime(settings.toString(), ledger);
        runtime.requireReady();
        assertEquals(alias, runtime.versions().path("model").asString());
        assertTrue(runtime.versions().path("response").asString().matches("separate-[0-9a-f]{64}"));
        for (int i = 0; i < 2; i++) {
            UUID attempt = UUID.randomUUID();
            runtime.reserve(attempt);
            verify(ledger).reserve(Execution.PROJECT, attempt, Execution.VERSION, "model", 0);
        }
        policy.put("kmsMicros", 0);
        assertThrows(IllegalArgumentException.class,
            () -> new AnalysisConfiguration().analysisRuntime(settings.toString(), ledger));
    }

    /**
     * 테스트폰의 실제 감마 빈에서 전용 키·무과금 단가·모델/결과 지문·재시작 준비를 함께 검증한다.
     * @created 2026-12-05
     * @usedBy JUnit
     */
    @Test
    void phoneGammaUsesLocalPolicyAndReaderWithItsOriginalEncryptionKey(@TempDir Path directory) throws Exception {
        String alias = "qwen3.5-9b-q4km-03b74727";
        String source = "fixture:gamma-fresh:holdout:100";
        Path bearer = directory.resolve("bearer");
        Path master = directory.resolve("master");
        Path config = directory.resolve("qwen.properties");
        Files.writeString(bearer, "c".repeat(64));
        Files.write(master, new byte[32]);
        Files.writeString(config, "enabled=true\nprovider=qwen\nreasoningEffort=none\nmodel=" + alias
            + "\nlocalPort=18081\nlocalBearerFile=" + bearer.toString().replace('\\', '/'));
        var gamma = new GammaDeployment();
        var llm = gamma.gammaLlmSettings(config.toString());
        var ledger = mock(AnalysisCosts.class);
        var policy = AnalysisJson.JSON.createObjectNode().put("model", alias)
            .put("inputMicrosPerMillion", 0).put("cachedMicrosPerMillion", 0).put("outputMicrosPerMillion", 0)
            .put("countingMicros", 0).put("kmsMicros", 0).put("inputLimit", 12000).put("outputLimit", 4000);
        when(ledger.policy(Execution.PROJECT, Execution.VERSION)).thenReturn(policy);
        try (var keys = gamma.deployedGammaKeys(true, master.toString());
             var ready = gamma.gammaReadiness(directory.toString(), llm)) {
            var runtime = gamma.deployedGammaRuntime(keys, ready, ledger, llm, Execution.PROJECT, Execution.VERSION, source, "");
            runtime.requireReady();
            var version = runtime.versions().path("response").asString();
            assertTrue(version.matches("separate-[0-9a-f]{64}"));
            assertEquals(version, ready.profile().path("responseVersion").asString());
            assertEquals(alias, ready.profile().path("model").asString());
            UUID attempt = UUID.randomUUID();
            runtime.reserve(attempt);
            verify(ledger).reserve(Execution.PROJECT, attempt, Execution.VERSION, "model", 0);
            policy.put("countingMicros", 1);
            assertThrows(IllegalArgumentException.class, () -> gamma.deployedGammaRuntime(
                keys, ready, ledger, llm, Execution.PROJECT, Execution.VERSION, source, ""));
        }
        try (var keys = gamma.deployedGammaKeys(true, master.toString());
             var ready = gamma.gammaReadiness(directory.toString(), llm)) {
            policy.put("countingMicros", 0);
            gamma.deployedGammaRuntime(keys, ready, ledger, llm, Execution.PROJECT, Execution.VERSION, source, "");
            var saved = AnalysisJson.JSON.readTree(directory.resolve("ai-status.json").toFile());
            assertTrue(saved.path("preparationReused").asBoolean());
        }
    }
}

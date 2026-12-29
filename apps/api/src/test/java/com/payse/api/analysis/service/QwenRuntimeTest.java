package com.payse.api.analysis.service;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

import com.payse.ai.provider.config.LlmSettings;
import com.payse.api.ApiTestConstants.Execution;
import com.payse.api.analysis.mapper.AnalysisCosts;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.UUID;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;

/**
 * 일반·감마 프로필의 로컬 추론을 외부 모델 비용과 분리하고 키 보호를 확인한다.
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
        AnalysisCosts ledger = mock(AnalysisCosts.class);
        when(ledger.kmsMicros(Execution.PROJECT, Execution.VERSION)).thenReturn(11L);
        var runtime = new AnalysisConfiguration().analysisRuntime(settings.toString(), ledger);
        runtime.requireReady();
        assertEquals(alias, runtime.versions().path("model").asString());
        assertTrue(runtime.versions().path("response").asString().matches("separate-[0-9a-f]{64}"));
        for (int i = 0; i < 2; i++) {
            UUID attempt = UUID.randomUUID();
            runtime.reserve(attempt);
            runtime.cancel(attempt);
        }
        verify(ledger).kmsMicros(Execution.PROJECT, Execution.VERSION);
        verifyNoMoreInteractions(ledger);
        when(ledger.kmsMicros(Execution.PROJECT, Execution.VERSION)).thenReturn(0L);
        assertThrows(IllegalArgumentException.class,
            () -> new AnalysisConfiguration().analysisRuntime(settings.toString(), ledger));
    }

    /**
     * 테스트폰의 실제 감마 빈에서 전용 키·가격표 없는 추론·모델/결과 지문·재시작 준비를 함께 검증한다.
     * @created 2026-12-05
     * @usedBy JUnit
     * @modified 2026-12-22 - 로컬과 일반 요청의 실행 제한 및 준비 상태 대조
     * @modified 2026-12-29 - 일반 Qwen과 감마 버전 분리, 감마 기동 준비 지문 일치 검증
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
        try (var keys = gamma.deployedGammaKeys(true, master.toString());
             var ready = gamma.gammaReadiness(directory.toString(), llm)) {
            var runtime = gamma.deployedGammaRuntime(keys, ready, ledger, llm, "", "", source, "");
            runtime.requireReady();
            var version = runtime.versions().path("response").asString();
            assertTrue(version.matches("separate-[0-9a-f]{64}"));
            assertEquals(version, ready.profile().path("responseVersion").asString());
            assertNotEquals(LlmSettings.read(config).responseVersion(""), version);
            assertEquals(alias, ready.profile().path("model").asString());
            assertEquals(300, ready.profile().path("requestTimeoutSeconds").asInt());
            var start = java.time.Instant.EPOCH;
            var standard = start.plusSeconds(180);
            assertEquals(start.plusSeconds(300), runtime.executionDeadline(start, standard));
            assertEquals(standard, new AnalysisRuntime().executionDeadline(start, standard));
            UUID attempt = UUID.randomUUID();
            runtime.reserve(attempt);
            runtime.cancel(attempt);
            assertEquals("qwen-local-v1", runtime.versions().path("policy").asString());
            assertThrows(IllegalStateException.class, () -> runtime.analyze(AnalysisJson.JSON.createObjectNode()));
            verifyNoInteractions(ledger);
        }
        try (var keys = gamma.deployedGammaKeys(true, master.toString());
             var ready = gamma.gammaReadiness(directory.toString(), llm)) {
            gamma.deployedGammaRuntime(keys, ready, ledger, llm, "", "", source, "");
            var saved = AnalysisJson.JSON.readTree(directory.resolve("ai-status.json").toFile());
            assertTrue(saved.path("preparationReused").asBoolean());
            verifyNoInteractions(ledger);
        }
    }
}

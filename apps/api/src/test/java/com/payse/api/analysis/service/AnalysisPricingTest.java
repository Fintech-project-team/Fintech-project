package com.payse.api.analysis.service;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.Mockito.RETURNS_SELF;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

import com.payse.ai.provider.dto.TokenUsage;
import com.payse.api.ApiTestConstants.Execution;
import com.payse.api.analysis.mapper.AnalysisCosts;
import com.payse.api.auth.mapper.AuthTransactions;
import jakarta.persistence.EntityManager;
import jakarta.persistence.Query;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.function.Supplier;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.io.TempDir;
import tools.jackson.databind.node.ObjectNode;

/**
 * 실제 토큰·할인 미확인·올림·승인 정책 누락의 비용 경계를 검사한다.
 * @created 2026-11-03
 * @usedBy Gradle JUnit
 */
class AnalysisPricingTest {
    /**
     * 로컬 무료 키 정책을 운영 Google KMS 구성으로 잘못 적용하면 시작 전에 거절한다.
     * @created 2026-11-03
     * @usedBy JUnit
     */
    @Test
    void rejectsFreeGoogleKms(@TempDir Path directory) throws Exception {
        Path llm = directory.resolve("llm.properties");
        Path token = directory.resolve("kms.token");
        Path settings = directory.resolve("analysis.properties");
        Files.writeString(llm, "enabled=true\nprovider=openai\nmodel=" + Execution.MODEL
            + "\napiKey=test-key\nreasoningEffort=none\n");
        Files.writeString(token, "test-token");
        Files.writeString(settings, "enabled=true\nllmSettingsFile="
            + llm.toString().replace('\\', '/') + "\nkmsTokenFile="
            + token.toString().replace('\\', '/')
            + "\nkmsKey=projects/test/locations/global/keyRings/test/cryptoKeys/test"
            + "\nprojectId=" + Execution.PROJECT + "\npricingVersion=" + Execution.VERSION);
        AnalysisCosts costs = mock(AnalysisCosts.class);
        ObjectNode policy = prices().put("kmsMicros", 0);
        when(costs.policy(Execution.PROJECT, Execution.VERSION)).thenReturn(policy);
        assertThrows(
            IllegalArgumentException.class,
            () -> new AnalysisConfiguration().analysisRuntime(settings.toString(), costs)
        );
        verify(costs).policy(Execution.PROJECT, Execution.VERSION);
    }

    /**
     * 명시한 무료 키 보호 비용과 누락된 비용은 구분한다.
     * @created 2026-11-03
     * @usedBy JUnit
     */
    @Test
    void acceptsExplicitFreeKeyProtection() {
        ObjectNode policy = prices().put("kmsMicros", 0);
        assertEquals(0, new AnalysisPricing(policy, Execution.MODEL).kmsMicros());
        policy.remove("kmsMicros");
        assertThrows(
            IllegalArgumentException.class,
            () -> new AnalysisPricing(policy, Execution.MODEL)
        );
    }

    /**
     * 입력·출력 최대 예약과 관측 캐시 할인은 독립 기대값과 일치한다.
     * @created 2026-11-03
     * @usedBy JUnit
     */
    @Test
    void reservesMaximumAndSettlesUsage() {
        AnalysisPricing pricing = new AnalysisPricing(prices(), Execution.MODEL);
        assertEquals(16000, pricing.maximum());
        assertEquals(375, pricing.cost(new TokenUsage(100, 25L, 50)));
        assertEquals(400, pricing.cost(new TokenUsage(100, null, 50)));
        assertThrows(IllegalArgumentException.class, () -> pricing.cost(null));
    }

    /**
     * 원화 백만분의 일 미만도 올림하고 누락·음수·모델 불일치를 거절한다.
     * @created 2026-11-03
     * @usedBy JUnit
     */
    @Test
    void roundsUpAndRejectsUnapprovedRates() {
        ObjectNode policy = prices().put("inputMicrosPerMillion", 1)
            .put("cachedMicrosPerMillion", 0);
        assertEquals(
            1,
            new AnalysisPricing(policy, Execution.MODEL).cost(new TokenUsage(1, null, 0))
        );
        assertThrows(IllegalArgumentException.class, () -> new AnalysisPricing(policy, "other"));
        policy.put("inputMicrosPerMillion", -1);
        assertThrows(
            IllegalArgumentException.class,
            () -> new AnalysisPricing(policy, Execution.MODEL)
        );
        ObjectNode missing = prices();
        missing.remove("countingMicros");
        assertThrows(
            IllegalArgumentException.class,
            () -> new AnalysisPricing(missing, Execution.MODEL)
        );
    }

    /**
     * 유료 모델은 단가를 비워 두거나 로컬 실행으로 오인할 수 없도록 0원 정책을 거절한다.
     * @created 2026-12-05
     * @usedBy JUnit
     */
    @Test
    void paidModelRejectsZeroInferenceRates() {
        ObjectNode free = prices().put("inputMicrosPerMillion", 0).put("cachedMicrosPerMillion", 0)
            .put("outputMicrosPerMillion", 0).put("countingMicros", 0);
        assertThrows(IllegalArgumentException.class, () -> new AnalysisPricing(free, Execution.MODEL));
    }

    /**
     * KMS 전용 정책의 JSON 숫자만 허용하고 미지정·문자열·범위 밖 단가를 거절한다.
     * @created 2026-12-05
     * @usedBy JUnit
     */
    @Test
    void readsOnlyPositiveIntegralKmsRates() {
        EntityManager entityManager = mock(EntityManager.class);
        AuthTransactions transactions = mock(AuthTransactions.class);
        doAnswer(call -> call.<Supplier<?>>getArgument(0).get()).when(transactions).run(any());
        Query query = mock(Query.class, RETURNS_SELF);
        when(entityManager.createNativeQuery(contains("->'kmsMicros'"))).thenReturn(query);
        var costs = new AnalysisCosts(entityManager, transactions);
        when(query.getSingleResult()).thenReturn("11");
        assertEquals(11L, costs.kmsMicros(Execution.PROJECT, Execution.VERSION));
        for (String invalid : new String[]{null, "null", "0", "-1", "1.5", "\"11\"", "9223372036854775808"}) {
            when(query.getSingleResult()).thenReturn(invalid);
            assertThrows(IllegalArgumentException.class, () -> costs.kmsMicros(Execution.PROJECT, Execution.VERSION));
        }
    }

    /**
     * 승인 문서를 대신하지 않는 합성 단가를 새 객체로 만든다.
     * @created 2026-11-03
     * @usedBy 테스트 메서드
     */
    private ObjectNode prices() {
        return (ObjectNode) AnalysisJson.JSON.readTree(Execution.PRICES);
    }
}

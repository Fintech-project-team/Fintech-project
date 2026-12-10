package com.payse.api.analysis.service;

import com.payse.ai.analysis.service.AnalysisService;
import com.payse.ai.constants.AiConfigConstants.Llm;
import com.payse.ai.provider.ModelFactory;
import com.payse.ai.provider.config.LlmSettings;
import com.payse.api.analysis.crypto.EnvelopeCipher;
import com.payse.api.constants.ApiConfigConstants.Execution;
import com.payse.api.constants.ApiFieldConstants.Analysis;
import java.util.Objects;
import java.util.UUID;
import java.util.function.UnaryOperator;

/**
 * 서버의 Qwen 엔진을 직접 호출한다. 분석 시도의 소유권과 단일 전송은 AnalysisJobs에서 관리한다.
 * @created 2026-12-05
 * @usedBy AnalysisConfiguration, GammaDeployment
 */
final class LocalInference implements AnalysisRuntime.ModelExecution {
    private final AnalysisService service;

    /**
     * 각 분석에서 입력과 게이트웨이를 새로 만드는 상태 없는 서비스를 보관한다.
     * @created 2026-12-05
     * @usedBy runtime
     */
    private LocalInference(AnalysisService service) {
        this.service = service;
    }

    /**
     * 로컬 실행 한도·모델·판독기 버전을 설정하고 기존 키 보호기와 결과 검증을 연결한다.
     * @created 2026-12-05
     * @usedBy AnalysisConfiguration.analysisRuntime, GammaDeployment.deployedGammaRuntime
     */
    static AnalysisRuntime runtime(LlmSettings llm, EnvelopeCipher cipher,
        UnaryOperator<ModelFactory> observe, AnalysisReadiness readiness) {
        ModelFactory models = observe.apply(llm.localFactory(Llm.QWEN_OUTPUT_LIMIT));
        var service = new AnalysisService(models, Llm.QWEN_INPUT_LIMIT);
        var versions = AnalysisJson.JSON.createObjectNode()
            .put(Analysis.MODEL, llm.model())
            .put(Analysis.PROMPT, service.promptVersion())
            .put(Analysis.RESPONSE, llm.responseVersion(Execution.LOCAL_QWEN_POLICY))
            .put(Analysis.POLICY, Execution.LOCAL_QWEN_POLICY);
        return new AnalysisRuntime(service, cipher, versions, new LocalInference(service), readiness);
    }

    /**
     * 로컬 생성과 토큰 계수에는 외부 요금 예약이 없다.
     * @created 2026-12-05
     * @usedBy AnalysisRuntime.reserve
     */
    @Override
    public void reserve(UUID attempt) {
        Objects.requireNonNull(attempt);
    }

    /**
     * DB가 전송을 허가한 시도에 로컬 분석 서비스를 제공한다.
     * @created 2026-12-05
     * @usedBy AnalysisRuntime.analyze
     */
    @Override
    public AnalysisService forAttempt(UUID attempt) {
        Objects.requireNonNull(attempt);
        return service;
    }

    /**
     * 취소와 실패는 작업 상태에 기록되며 반환할 외부 요금 예약은 없다.
     * @created 2026-12-05
     * @usedBy AnalysisRuntime.cancel
     */
    @Override
    public void cancel(UUID attempt) {
        Objects.requireNonNull(attempt);
    }
}

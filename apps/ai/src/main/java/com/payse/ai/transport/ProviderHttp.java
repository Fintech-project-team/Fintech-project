package com.payse.ai.transport;

import com.payse.ai.constants.AiCodeConstants.Provider;
import com.payse.ai.constants.AiConfigConstants;
import com.payse.ai.constants.AiFieldConstants;
import com.payse.ai.constants.AiMessageConstants;
import java.io.ByteArrayOutputStream;
import java.net.URI;
import java.net.http.HttpClient;
import java.net.http.HttpRequest;
import java.net.http.HttpResponse;
import java.nio.ByteBuffer;
import java.time.Duration;
import java.util.Arrays;
import java.util.List;
import java.util.Objects;
import java.util.concurrent.CompletableFuture;
import java.util.concurrent.CompletionStage;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.Flow;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;

/**
 * 공급자 JSON을 제한된 크기로 한 번 전송한다. 재시도·리디렉션·본문 로그를 만들지 않는다.
 * @created 2026-10-29
 * @usedBy GoogleKms, OpenAiGateway
 */
public final class ProviderHttp {
    private final HttpClient client;
    private final Duration timeout;
    private final int responseLimit;
    private final JsonMapper json = JsonMapper.builder().build();

    /**
     * 연결 제한을 설정한 클라이언트와 응답 읽기 상한을 받는다. 자동 리디렉션은 거절한다.
     * @created 2026-10-29
     * @usedBy 공급자 어댑터 설정, ProviderHttpTest
     * @modified 2026-11-02 - 계약 문자열 상수 분리; 용도별 통합 상수 참조
     */
    public ProviderHttp(HttpClient client, Duration timeout, int responseLimit) {
        this.client = Objects.requireNonNull(client, AiMessageConstants.Http.CLIENT_PARAMETER);
        if (client.followRedirects() != HttpClient.Redirect.NEVER
            || client.connectTimeout()
                .isEmpty()
            || timeout == null
            || timeout.isNegative()
            || timeout.isZero()
            || responseLimit < 1) {
            throw new IllegalArgumentException(AiMessageConstants.Http.INVALID_HTTP_SETTINGS);
        }

        this.timeout = timeout;
        this.responseLimit = responseLimit;
    }

    /**
     * 승인된 어댑터의 주소에 JSON을 한 번 보낸다. 비정상 응답 본문·자격은 예외에 포함하지 않는다.
     * @created 2026-10-29
     * @usedBy GoogleKms.wrap, GoogleKms.unwrap, OpenAiGateway
     * @modified 2026-11-01 - Bearer 형식을 헤더 생성 전 검증하여 잘못된 키의 예외 노출 차단
     * @modified 2026-11-02 - 계약 문자열 상수 분리; 용도별 통합 상수 참조; 상수 타입 명시 참조; 제어문 본문 구분
     */
    public JsonNode post(URI endpoint, String bearer, JsonNode body) {
        return exchange(endpoint, bearer, body, false);
    }

    /**
     * 로컬 추론의 단일 호출에서 순번이 붙은 여러 JSON 결과를 받는다.
     * @created 2026-11-30
     * @usedBy LocalLlmSmoke.completeSeparated
     */
    public JsonNode postLocalBatch(URI endpoint, String bearer, JsonNode body) {
        if (!"http".equals(endpoint.getScheme()) || !AiConfigConstants.Llm.LOCAL_HOST.equals(endpoint.getHost())
            || endpoint.getPort() < 1 || !"/completion".equals(endpoint.getRawPath())
            || endpoint.getUserInfo() != null || endpoint.getQuery() != null || endpoint.getFragment() != null) {
            throw new IllegalArgumentException("INVALID_LOCAL_BATCH_ENDPOINT");
        }
        return exchange(endpoint, bearer, body, true);
    }

    /**
     * 금융 원문 전송 전에 지정된 루프백 엔진이 보고하는 모델 이름만 조회한다.
     * @created 2026-12-04
     * @usedBy QwenGateway.countInput
     */
    public JsonNode localModels(URI endpoint, String bearer) {
        if (!"http".equals(endpoint.getScheme()) || !AiConfigConstants.Llm.LOCAL_HOST.equals(endpoint.getHost())
            || endpoint.getPort() < 1 || endpoint.getPort() > 65535
            || !AiConfigConstants.Llm.LOCAL_MODELS.equals(endpoint.getRawPath())
            || endpoint.getUserInfo() != null || endpoint.getQuery() != null || endpoint.getFragment() != null) {
            throw new IllegalArgumentException(AiMessageConstants.Llm.INVALID_LOCAL_MODELS);
        }
        return readReply(authorized(endpoint, bearer).GET().build(), false);
    }

    /**
     * 공급자에 인증된 JSON 본문을 한 번만 전송한다.
     * @created 2026-11-30
     * @usedBy post, postLocalBatch
     * @modified 2026-12-04 - 본문 없는 로컬 모델 확인과 응답 크기·기한 검사를 공유
     */
    private JsonNode exchange(URI endpoint, String bearer, JsonNode body, boolean localBatch) {
        HttpRequest request = authorized(endpoint, bearer)
            .header(AiFieldConstants.Http.CONTENT_TYPE, AiConfigConstants.Http.JSON_MEDIA_TYPE)
            .POST(HttpRequest.BodyPublishers.ofString(json.writeValueAsString(body)))
            .build();
        return readReply(request, localBatch);
    }

    /**
     * 정해진 기한과 인증 헤더만 붙이고 자격 검증 오류에서 원문을 제거한다.
     * @created 2026-12-04
     * @usedBy exchange, localModels
     */
    private HttpRequest.Builder authorized(URI endpoint, String bearer) {
        if (bearer == null || !bearer.matches(AiConfigConstants.Http.BEARER_PATTERN)) {
            throw new ProviderFailure(Provider.CREDENTIAL_UNAVAILABLE, false);
        }
        return HttpRequest.newBuilder(endpoint).timeout(timeout)
            .header(AiFieldConstants.Http.AUTHORIZATION, AiConfigConstants.Http.BEARER_PREFIX + bearer);
    }

    /**
     * 본문 크기와 전체 수신 기한을 제한하고 허용된 최상위 JSON만 반환한다.
     * @created 2026-12-04
     * @usedBy exchange, localModels
     */
    private JsonNode readReply(HttpRequest request, boolean localBatch) {
        var exchange = client.sendAsync(request, info -> new LimitedBody(responseLimit));
        try {
            // get의 제한시간은 헤더 이후 본문이 멈춘 경우까지 포함한다.
            HttpResponse<byte[]> response = exchange.get(timeout.toMillis(), TimeUnit.MILLISECONDS);
            byte[] bytes = response.body();
            try {
                if (response.statusCode() < 200 || response.statusCode() >= 300) {
                    throw new ProviderFailure(
                        Provider.HTTP_FAILURE_PREFIX + response.statusCode(),
                        true
                    );
                }
                try {
                    JsonNode result = json.readTree(bytes);
                    if (result == null || !(result.isObject() || localBatch && result.isArray())) {
                        throw new ProviderFailure(Provider.INVALID_PROVIDER_JSON, true);
                    }
                    return result;
                } catch (ProviderFailure failure) {
                    throw failure;
                } catch (RuntimeException failure) {
                    throw new ProviderFailure(Provider.INVALID_PROVIDER_JSON, true);
                }
            } finally {
                Arrays.fill(bytes, (byte) 0);
            }
        } catch (InterruptedException failure) {
            exchange.cancel(true);
            Thread.currentThread().interrupt();
            throw new ProviderFailure(Provider.TRANSMISSION_UNKNOWN, true);
        } catch (TimeoutException failure) {
            exchange.cancel(true);
            throw new ProviderFailure(Provider.TRANSMISSION_UNKNOWN, true);
        } catch (ExecutionException failure) {
            if (failure.getCause() instanceof ProviderFailure known) {
                throw known;
            }
            throw new ProviderFailure(Provider.TRANSMISSION_UNKNOWN, true);
        }
    }

    /**
     * 고정 응답 상한을 넘기기 전에 구독을 취소한다. 전체 본문 수신 후 크기를 검사하지 않는다.
     * @created 2026-10-29
     * @usedBy post
     */
    private static final class LimitedBody implements HttpResponse.BodySubscriber<byte[]> {
        private final int limit;
        private final ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        private final CompletableFuture<byte[]> body = new CompletableFuture<>();
        private Flow.Subscription subscription;

        /**
         * 한 응답의 최대 바이트 수를 고정한다.
         * @created 2026-10-29
         * @usedBy post
         */
        private LimitedBody(int limit) {
            this.limit = limit;
        }

        /**
         * 전체 제한 본문의 완료 또는 실패를 HTTP 클라이언트에 전달한다.
         * @created 2026-10-29
         * @usedBy HttpClient BodySubscriber
         */
        @Override
        public CompletionStage<byte[]> getBody() {
            return body;
        }

        /**
         * 한 청크씩 받아 과도한 선행 버퍼링을 하지 않는다.
         * @created 2026-10-29
         * @usedBy HttpClient BodySubscriber
         */
        @Override
        public void onSubscribe(Flow.Subscription value) {
            if (subscription != null) {
                value.cancel();
                return;
            }
            subscription = value;
            subscription.request(1);
        }

        /**
         * 허용 크기 이내 청크만 복사하고 초과하면 즉시 종료한다.
         * @created 2026-10-29
         * @usedBy HttpClient BodySubscriber
         * @modified 2026-11-02 - 계약 문자열 상수 분리; 용도별 통합 상수 참조; 상수 타입 명시 참조
         */
        @Override
        public void onNext(List<ByteBuffer> chunks) {
            for (ByteBuffer chunk : chunks) {
                if (chunk.remaining() > limit - bytes.size()) {
                    subscription.cancel();
                    body.completeExceptionally(
                        new ProviderFailure(Provider.RESPONSE_TOO_LARGE, true)
                    );
                    return;
                }
                byte[] part = new byte[chunk.remaining()];
                chunk.get(part);
                bytes.writeBytes(part);
                Arrays.fill(part, (byte) 0);
            }
            subscription.request(1);
        }

        /**
         * 외부 예외의 민감 본문을 이어붙이지 않고 실패만 전파한다.
         * @created 2026-10-29
         * @usedBy HttpClient BodySubscriber
         * @modified 2026-11-02 - 계약 문자열 상수 분리; 용도별 통합 상수 참조; 상수 타입 명시 참조
         */
        @Override
        public void onError(Throwable failure) {
            body.completeExceptionally(new ProviderFailure(Provider.TRANSMISSION_UNKNOWN, true));
        }

        /**
         * 한 응답의 제한된 바이트를 완료한다.
         * @created 2026-10-29
         * @usedBy HttpClient BodySubscriber
         */
        @Override
        public void onComplete() {
            body.complete(bytes.toByteArray());
        }
    }

    /**
     * 외부 처리 가능성과 공개 가능한 내부 오류 분류만 전달한다. 원인 예외 본문은 보존하지 않는다.
     * @created 2026-10-29
     * @usedBy 공급자 어댑터와 실행 서비스
     */
    public static final class ProviderFailure extends RuntimeException {
        private final boolean mayHaveBeenSent;

        /**
         * 전송 후 실패를 미전송·비용0으로 잘못 환원하지 않게 한다.
         * @created 2026-10-29
         * @usedBy ProviderHttp, GoogleKms, OpenAiGateway
         */
        public ProviderFailure(String reason, boolean mayHaveBeenSent) {
            super(reason);
            this.mayHaveBeenSent = mayHaveBeenSent;
        }

        /**
         * 외부 실행 가능성을 반환하며 실제 과금액을 뜻하지 않는다.
         * @created 2026-10-29
         * @usedBy 미연결: 예정 사용처 분석 시도 상태 서비스
         */
        public boolean mayHaveBeenSent() {
            return mayHaveBeenSent;
        }
    }
}

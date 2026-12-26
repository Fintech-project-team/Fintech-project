package com.payse.api.finance.controller;

import com.payse.api.auth.controller.AuthHttpInput;
import com.payse.api.auth.controller.AuthHttpResponse;
import com.payse.api.auth.dto.AuthResponse;
import com.payse.api.auth.error.AuthStoreException;
import com.payse.api.constants.ApiCodeConstants;
import com.payse.api.constants.ApiConfigConstants;
import com.payse.api.finance.error.FinancialException;
import com.payse.api.finance.error.TransactionStoreException;
import com.payse.api.finance.service.FinancialService;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.context.annotation.Profile;
import org.springframework.http.HttpHeaders;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestMethod;
import org.springframework.web.bind.annotation.RestController;
import tools.jackson.databind.node.ObjectNode;

/**
 * 명시적으로 활성화한 v3 금융 조회·설정 경로를 공개한다. 인증·권한은 서비스에서 검사한다.
 * @created 2026-10-29
 * @usedBy Spring MVC 요청 매핑
 */
@RestController
@Profile("database & auth & finance")
public final class FinancialController {

    private final FinancialService service;
    private final FinancialHttpInput input;
    private final AuthHttpInput auth;

    /**
     * 금융 서비스와 HTTP 파서 및 기존 Bearer 파서를 주입한다.
     * @created 2026-10-29
     * @usedBy Spring 생성자 주입
     */
    public FinancialController(
        FinancialService service,
        FinancialHttpInput input,
        AuthHttpInput auth
    ) {
        this.service = service;
        this.input = input;
        this.auth = auth;
    }

    /**
     * DB의 현재 공개 스냅샷과 첫 거래 페이지를 반환한다.
     * @created 2026-10-29
     * @usedBy GET /snapshot
     */
    @GetMapping("/snapshot")
    public ResponseEntity<ObjectNode> snapshot(HttpServletRequest request) {
        return ok(service.read(auth.bearer(request), () -> input.cursor(request, false), false));
    }

    /**
     * 기존 cursor 후속 조회 또는 명시 기간의 첫/후속 거래 페이지를 반환한다.
     * @created 2026-10-29
     * @usedBy GET /transactions
     * @modified 2026-11-01 - 선택적 날짜 쌍을 인증 후 해석하는 거래 조회 경로 연결
     */
    @GetMapping("/transactions")
    public ResponseEntity<ObjectNode> page(HttpServletRequest request) {
        return ok(service.transactions(auth.bearer(request), () -> input.transactions(request)));
    }

    /**
     * 확정된 쓰기 경로만 서비스의 원자 저장으로 전달한다. 메서드별 허용 경로는 입력에서도 검사한다.
     * @created 2026-10-29
     * @usedBy 공통 HTTP 계약 §3·§4 금융 쓰기 경로
     * @modified 2026-11-04 - 반복 후보의 사용자 승인·제외를 같은 금융 저장 경로에 연결
     */
    @RequestMapping(
        path = {
            ApiConfigConstants.Finance.LINKS_PATH,
            ApiConfigConstants.Finance.SELECTION_PATH,
            ApiConfigConstants.Finance.ACCOUNT_PATH,
            ApiConfigConstants.Finance.SETTINGS_PATH,
            ApiConfigConstants.Finance.OBLIGATIONS_PATH,
            ApiConfigConstants.Finance.RECURRING_DECISIONS_PATH,
            ApiConfigConstants.Finance.OBLIGATION_PATH,
            ApiConfigConstants.Finance.CANCEL_OBLIGATION_PATH,
            ApiConfigConstants.Finance.RESERVES_PATH,
            ApiConfigConstants.Finance.RESERVE_PATH,
            ApiConfigConstants.Finance.CANCEL_RESERVE_PATH
        },
        method = {
            RequestMethod.POST,
            RequestMethod.PATCH,
            RequestMethod.DELETE
        }
    )
    public ResponseEntity<ObjectNode> write(HttpServletRequest request) {
        String path = request.getRequestURI().substring(request.getContextPath().length());
        return ok(
            service
                .write(auth.bearer(request), request.getMethod(), path, () -> input.read(request))
        );
    }

    /**
     * 현 세션과 원천 기준에 맞는 사용자 확인 및 첫 분석 대상을 읽는다.
     * @created 2026-12-26
     * @usedBy 모바일 급여 확인 조회
     */
    @GetMapping(ApiConfigConstants.Finance.SALARY_RECEIPTS_PATH)
    public ResponseEntity<ObjectNode> salaryReceipts(HttpServletRequest request) {
        return ok(service.salaryReceipts(auth.bearer(request), () -> input.cursor(request, false)));
    }

    /**
     * 한 명목 월의 수령 확인을 금융 쓰기와 같은 절차로 교체한다.
     * @created 2026-12-26
     * @usedBy 모바일 급여 확인 저장
     */
    @PutMapping(ApiConfigConstants.Finance.SALARY_RECEIPT_PATH)
    public ResponseEntity<ObjectNode> saveSalaryReceipt(HttpServletRequest request) {
        return write(request);
    }

    /**
     * 허용된 공개 오류와 캐시 금지 헤더를 반환한다.
     * @created 2026-10-29
     * @usedBy Spring MVC 금융 오류 처리
     */
    @ExceptionHandler(FinancialException.class)
    public ResponseEntity<AuthResponse.Error> failure(FinancialException failure) {
        return AuthHttpResponse.error(failure.status(), failure.code(), null);
    }

    /**
     * DB·커밋 장애는 SQL·입력값 없이 재시도 가능한 실패로 전달한다.
     * @created 2026-10-29
     * @usedBy Spring MVC 저장 예외 처리
     * @modified 2026-11-02 - 계약·업무 문자열 상수 분리
     * @modified 2026-11-02 - 용도별 상수 파일 참조
     */
    @ExceptionHandler(
        {
            AuthStoreException.class,
            TransactionStoreException.class,
            RuntimeException.class
        }
    )
    public ResponseEntity<AuthResponse.Error> unavailable() {
        return AuthHttpResponse.error(503, ApiCodeConstants.Finance.TEMPORARILY_UNAVAILABLE, null);
    }

    /**
     * 금융 성공 응답도 중간 캐시에 저장하지 않는다.
     * @created 2026-10-29
     * @usedBy snapshot, page, write
     * @modified 2026-11-02 - 계약·업무 문자열 상수 분리
     * @modified 2026-11-02 - 용도별 상수 파일 참조
     */
    private ResponseEntity<ObjectNode> ok(ObjectNode body) {
        return ResponseEntity.ok()
            .header(HttpHeaders.CACHE_CONTROL, ApiConfigConstants.Finance.NO_STORE)
            .body(body);
    }
}

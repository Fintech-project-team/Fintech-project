package com.payse.api.salary.service;

import com.payse.api.constants.ApiCodeConstants;
import com.payse.api.constants.ApiConfigConstants;
import com.payse.api.constants.ApiFieldConstants.Analysis;
import com.payse.api.constants.ApiFieldConstants.Finance;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.time.ZoneId;
import java.util.HashMap;
import java.util.HashSet;
import java.util.Map;
import java.util.Set;
import tools.jackson.databind.JsonNode;

/**
 * 한 사용자의 현재 공개 범위에서 급여로 확인할 수 있는 실제 입금만 찾는다.
 * @created 2026-12-26
 * @usedBy SalaryConfirmations, SalaryCandidates
 */
public final class SalaryCredits {

    private final Map<String, JsonNode> visible = new HashMap<>();
    private final Set<String> excluded = new HashSet<>();
    private final Set<String> verifiedMonths = new HashSet<>();
    private final Map<String, Set<String>> sourceMonths = new HashMap<>();
    private final Map<Payment, Set<String>> debits = new HashMap<>();
    private final JsonNode salary;
    private final LocalDate today;
    private final Set<String> selected = new HashSet<>();

    /**
     * 권한이 있는 계좌, 반영 시점, 원천 근거와 정정 관계를 한 번씩 색인한다.
     * @created 2026-12-26
     * @usedBy SalaryConfirmations, SalaryCandidates
     */
    public SalaryCredits(JsonNode source) {
        salary = source.path(Finance.SETTINGS).path(Finance.SALARY);
        var asOf = OffsetDateTime.parse(source.path(Finance.AS_OF).asString());
        today = asOf.atZoneSameInstant(ZoneId.of(ApiConfigConstants.Finance.SEOUL_ZONE))
            .toLocalDate();
        Set<String> institutions = new HashSet<>();
        for (JsonNode link : source.path(Finance.INSTITUTION_LINKS)) {
            if (link.path(Finance.DISCONNECTED_AT).isNull()) {
                institutions.add(link.path(Finance.INSTITUTION_CODE).asString());
            }
        }
        Map<String, Boolean> accounts = new HashMap<>();
        for (JsonNode account : source.path(Finance.ACCOUNTS)) {
            if (!institutions.contains(account.path(Finance.INSTITUTION_CODE).asString())) {
                continue;
            }
            String id = account.path(Finance.ACCOUNT_ID).asString();
            if (account.path(Finance.INCLUDED).asBoolean(false)) {
                selected.add(id);
            }
            accounts.put(id, account.path(Finance.AS_OF).isString()
                && asOf.isEqual(OffsetDateTime.parse(account.path(Finance.AS_OF).asString())));
        }
        indexRows(source, accounts);
        for (JsonNode proof : salary.path(Finance.RECEIPT_EVIDENCE)) {
            String month = proof.path(Finance.PAY_MONTH).asString();
            String state = proof.path(Finance.CONFIRMATION).asString("");
            if (ApiCodeConstants.Finance.CONFIRMED.equals(state)) {
                verifiedMonths.add(month);
            }
            for (JsonNode id : proof.path(Finance.TRANSACTION_IDS)) {
                sourceMonths.computeIfAbsent(id.asString(), key -> new HashSet<>()).add(month);
            }
        }
    }

    /**
     * 원천의 정정 대상과 본인 이체 양쪽을 제외한다. 숨긴 내역은 색인에 남기지 않는다.
     * @created 2026-12-26
     * @usedBy 생성자
     */
    private void indexRows(JsonNode source, Map<String, Boolean> accounts) {
        for (JsonNode row : source.path(Finance.TRANSACTIONS)) {
            String id = row.path(Finance.TRANSACTION_ID).asString();
            if (row.path(Finance.ORIGINAL_TRANSACTION_ID).isString()) {
                excluded.add(row.path(Finance.ORIGINAL_TRANSACTION_ID).asString());
                excluded.add(id);
            }
            Boolean current = accounts.get(row.path(Finance.ACCOUNT_ID).asString(""));
            if (current != null) {
                visible.put(id, row);
                if (current && ApiCodeConstants.Finance.OUT.equals(
                    row.path(Finance.DIRECTION).asString("")
                ) && reflected(row)) {
                    debits.computeIfAbsent(payment(row), key -> new HashSet<>())
                        .add(row.path(Finance.ACCOUNT_ID).asString());
                }
                if (!current) {
                    excluded.add(id);
                }
            }
        }
        for (JsonNode relation : source.path(Finance.TRANSACTION_RELATIONS)) {
            String kind = relation.path(Finance.KIND).asString("");
            if (ApiCodeConstants.Finance.INTERNAL_TRANSFER.equals(kind)
                || ApiCodeConstants.Finance.CARD_ACCOUNT_PAIR.equals(kind)) {
                excluded.add(relation.path(Finance.FROM_ID).asString());
                excluded.add(relation.path(Finance.TO_ID).asString());
            }
        }
    }

    /**
     * 없는 거래와 권한 밖 거래를 같은 방식으로 처리한다.
     * @created 2026-12-26
     * @usedBy SalaryConfirmations
     */
    public JsonNode visible(String id) {
        return visible.get(id);
    }

    /**
     * 사용자 확인에는 저장된 급여 계좌와 유효한 원천 회차를 적용한다.
     * @created 2026-12-26
     * @usedBy SalaryConfirmations
     */
    public boolean confirmable(String month, String id) {
        JsonNode row = visible.get(id);
        String account = salary.path(Finance.SALARY_ACCOUNT_ID).asString("");
        return row != null && selected.contains(account)
            && account.equals(row.path(Finance.ACCOUNT_ID).asString())
            && !verifiedMonths.contains(month)
            && sourceMonths.getOrDefault(id, Set.of(month)).equals(Set.of(month))
            && posted(row);
    }

    /**
     * 후보 조회는 급여 설정 전에도 가능하다. 잔액에 반영된 최근 입금만 전달한다.
     * @created 2026-12-26
     * @usedBy SalaryCandidates
     */
    Iterable<JsonNode> recent() {
        LocalDate start = today.minusMonths(3);
        return visible.values().stream()
            .filter(this::posted)
            .filter(row -> !possibleTransfer(row))
            .filter(row -> LocalDate.parse(row.path(Finance.BOOKING_DATE).asString())
                .isAfter(start))
            .toList();
    }

    /**
     * 이미 원천에서 확인한 거래는 과거 근거로만 사용한다.
     * @created 2026-12-26
     * @usedBy SalaryCandidates
     */
    boolean alreadyConfirmed(String id) {
        return sourceMonths.getOrDefault(id, Set.of()).stream().anyMatch(verifiedMonths::contains);
    }

    /**
     * 기장과 잔액 반영을 모두 요구한다. 금액만 보고 급여를 확정하지 않는다.
     * @created 2026-12-26
     * @usedBy confirmable, recent
     */
    private boolean posted(JsonNode row) {
        String type = row.path(Analysis.PAYSE_TRANSACTION_TYPE).asString("");
        return !excluded.contains(row.path(Finance.TRANSACTION_ID).asString())
            && !ApiCodeConstants.Finance.INTERNAL_TRANSFER.equals(type)
            && !ApiCodeConstants.Finance.CARD_PAYMENT.equals(type)
            && ApiCodeConstants.Finance.IN.equals(row.path(Finance.DIRECTION).asString(""))
            && reflected(row);
    }

    /**
     * 같은 날 같은 금액이 다른 연결 계좌에서 나갔다면 우선 추천만 보류한다.
     * @created 2026-12-26
     * @usedBy recent
     */
    private boolean possibleTransfer(JsonNode row) {
        String account = row.path(Finance.ACCOUNT_ID).asString();
        return debits.getOrDefault(payment(row), Set.of()).stream()
            .anyMatch(other -> !other.equals(account));
    }

    /**
     * 기장일과 원화 금액은 이체 가능성 검사에만 사용한다.
     * @created 2026-12-26
     * @usedBy possibleTransfer, indexRows
     */
    private static Payment payment(JsonNode row) {
        return new Payment(
            row.path(Finance.BOOKING_DATE).asString(),
            row.path(Finance.AMOUNT_KRW).asLong()
        );
    }

    /**
     * 기장일과 금액으로 묶는 출금 색인 키다.
     * @created 2026-12-26
     * @usedBy payment, possibleTransfer
     */
    private record Payment(String date, long amount) {}

    /**
     * 잔액에 실제 반영된 기장 거래인지 확인한다.
     * @created 2026-12-26
     * @usedBy indexRows, posted
     */
    private boolean reflected(JsonNode row) {
        return ApiCodeConstants.Finance.ACCOUNT_ENTRY.equals(
            row.path(Finance.RECORD_KIND).asString("")
        )
            && ApiCodeConstants.Finance.POSTED.equals(row.path(Finance.STATUS).asString())
            && row.path(Finance.BALANCE_REFLECTED).asBoolean(false)
            && ApiCodeConstants.Finance.REFLECTED
                .equals(row.path(Finance.REFLECTION_REASON).asString(""))
            && row.path(Finance.AMOUNT_KRW).asLong(0) > 0
            && row.path(Finance.BOOKING_DATE).isString()
            && !LocalDate.parse(row.path(Finance.BOOKING_DATE).asString()).isAfter(today);
    }
}

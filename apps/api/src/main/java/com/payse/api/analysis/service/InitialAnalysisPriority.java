package com.payse.api.analysis.service;

import com.payse.api.constants.ApiCodeConstants;
import com.payse.api.salary.service.SalaryCandidates;
import com.payse.api.constants.ApiConfigConstants;
import com.payse.api.constants.ApiFieldConstants.Analysis;
import com.payse.api.constants.ApiFieldConstants.Finance;
import java.time.DateTimeException;
import java.time.LocalDate;
import java.time.OffsetDateTime;
import java.time.YearMonth;
import java.time.ZoneId;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import tools.jackson.databind.JsonNode;

/**
 * 현재 소유권과 공개 범위가 확인된 원천에서만 최초 연결의 묶음 대기 예외를 판정한다.
 * 사용자 확인이나 금액 계산에는 이 판정을 사용하지 않는다.
 * @created 2026-12-22
 * @usedBy AnalysisJobs.accept, AnalysisJobs.submit
 */
final class InitialAnalysisPriority {
    private final JsonNode source;
    private final LocalDate today;
    private final Map<String, JsonNode> rows = new HashMap<>();
    private final Set<String> excluded = new HashSet<>();

    /**
     * 취소·환불 대상, 본인 이체 및 카드와 중복되는 계좌 거래를 제외한다.
     * @created 2026-12-22
     * @usedBy eligible
     */
    private InitialAnalysisPriority(JsonNode source) {
        this.source = source;
        today = OffsetDateTime.parse(source.path(Finance.AS_OF).asString(""))
            .atZoneSameInstant(ZoneId.of(ApiConfigConstants.Finance.SEOUL_ZONE)).toLocalDate();
        for (JsonNode row : source.path(Finance.TRANSACTIONS)) {
            String id = row.path(Finance.TRANSACTION_ID).asString();
            rows.put(id, row);
            if (row.path(Finance.ORIGINAL_TRANSACTION_ID).isString()) {
                excluded.add(row.path(Finance.ORIGINAL_TRANSACTION_ID).asString());
            }
            String type = row.path(Analysis.PAYSE_TRANSACTION_TYPE).asString("");
            if (ApiCodeConstants.Finance.INTERNAL_TRANSFER.equals(type)
                || ApiCodeConstants.Finance.CARD_PAYMENT.equals(type)) {
                excluded.add(id);
            }
        }
        for (JsonNode relation : source.path(Finance.TRANSACTION_RELATIONS)) {
            String kind = relation.path(Finance.KIND).asString("");
            for (String field : List.of(Finance.FROM_ID, Finance.TO_ID)) {
                String id = relation.path(field).asString("");
                JsonNode row = rows.get(id);
                boolean account = row != null && ApiCodeConstants.Finance.ACCOUNT_ENTRY
                    .equals(row.path(Finance.RECORD_KIND).asString());
                if (ApiCodeConstants.Finance.INTERNAL_TRANSFER.equals(kind)
                    || (ApiCodeConstants.Finance.CARD_ACCOUNT_PAIR.equals(kind) && account)) {
                    excluded.add(id);
                }
            }
        }
    }

    /**
     * 후보가 하나라도 불명확하면 묶음 전체에 일반 대기 규칙을 적용한다.
     * @created 2026-12-22
     * @usedBy AnalysisJobs.accept, AnalysisJobs.submit
     * @modified 2026-12-26 - 최초 급여 묶음은 세 대상까지 허용
     */
    static boolean eligible(JsonNode source, JsonNode descriptor) {
        JsonNode items = descriptor.path(Analysis.ITEMS);
        JsonNode context = descriptor.path(Analysis.CONTEXT);
        if (!context.path(Analysis.DATA_VERSION).equals(source.path(Analysis.DATA_VERSION))
            || !context.path(Analysis.SOURCE_VERSION).equals(source.path(Analysis.SOURCE_VERSION))
            || !context.path(Analysis.AS_OF).equals(source.path(Analysis.AS_OF))) {
            return false;
        }
        String trigger = descriptor.path(Analysis.TRIGGER_KIND).asString("");
        if (!ApiCodeConstants.Analysis.TRIGGER_A.equals(trigger)
            || !items.isArray() || items.isEmpty() || items.size() >= 10) {
            return false;
        }
        String kind = descriptor.path(Analysis.SEMANTIC_TASK_KIND).asString();
        if (ApiCodeConstants.Analysis.TRANSACTION_MEANING.equals(kind)
            && items.size() > SalaryCandidates.LIMIT) {
            return false;
        }
        try {
            var check = new InitialAnalysisPriority(source);
            Set<String> seen = new HashSet<>();
            for (JsonNode item : items) {
                Set<String> ids = new HashSet<>();
                for (JsonNode id : item.path(Analysis.EVIDENCE_TRANSACTION_IDS)) {
                    String key = id.asString();
                    if (!seen.add(key) || check.excluded.contains(key)
                        || !check.rows.containsKey(key)) {
                        return false;
                    }
                    ids.add(key);
                }
                boolean verified = switch (kind) {
                    case ApiCodeConstants.Analysis.RECURRING_MEANING -> check.recurring(ids);
                    case ApiCodeConstants.Analysis.TRANSACTION_MEANING -> check.salary(ids);
                    default -> false;
                };
                if (!verified) {
                    return false;
                }
            }
            return true;
        } catch (DateTimeException missingEvidence) {
            return false;
        }
    }

    /**
     * 같은 금액의 대출 등은 제외하고 현재 급여 계좌의 입금 근거와 직접 대조한다.
     * @created 2026-12-22
     * @usedBy eligible
     */
    private boolean salary(Set<String> ids) {
        JsonNode salary = source.path(Finance.SETTINGS).path(Finance.SALARY);
        String account = salary.path(Finance.SALARY_ACCOUNT_ID).asString("");
        if (ids.isEmpty() || account.isBlank()) {
            return false;
        }
        Set<String> confirmed = new HashSet<>();
        for (JsonNode proof : salary.path(Finance.RECEIPT_EVIDENCE)) {
            String state = proof.path(Finance.CONFIRMATION).asString("");
            if (ApiCodeConstants.Finance.CONFIRMED.equals(state)) {
                proof.path(Finance.TRANSACTION_IDS).forEach(id -> confirmed.add(id.asString()));
            }
        }
        for (String id : ids) {
            JsonNode row = rows.get(id);
            String kind = row.path(Finance.RECORD_KIND).asString("");
            if (!confirmed.contains(id) || !account.equals(row.path(Finance.ACCOUNT_ID).asString())
                || !ApiCodeConstants.Finance.ACCOUNT_ENTRY.equals(kind)
                || !ApiCodeConstants.Finance.IN.equals(row.path(Finance.DIRECTION).asString())
                || !ApiCodeConstants.Finance.POSTED.equals(row.path(Finance.STATUS).asString())
                || !row.path(Finance.BALANCE_REFLECTED).asBoolean(false)
                || LocalDate.parse(row.path(Finance.BOOKING_DATE).asString("")).isAfter(today)) {
                return false;
            }
        }
        return true;
    }

    /**
     * 최근 3개월 동일 수단·거래처의 최신 세 회차를 재구성해 선별 제출과 중복 월을 거른다.
     * @created 2026-12-22
     * @usedBy eligible
     */
    private boolean recurring(Set<String> ids) {
        if (ids.size() != 3) {
            return false;
        }
        JsonNode sample = rows.get(ids.iterator().next());
        String kind = sample.path(Finance.RECORD_KIND).asString();
        boolean card = ApiCodeConstants.Finance.CARD_PURCHASE.equals(kind);
        String field = card ? Finance.CARD_ID : Finance.ACCOUNT_ID;
        String instrument = sample.path(field).asString("");
        String name = merchant(sample);
        LocalDate start = today.minusMonths(3).plusDays(1);
        if ((!card && !ApiCodeConstants.Finance.ACCOUNT_ENTRY.equals(kind)) || name.isBlank()
            || instrument.isBlank() || !covered(instrument, start)) {
            return false;
        }
        var months = new java.util.TreeMap<YearMonth, Occurrence>();
        for (var entry : rows.entrySet()) {
            JsonNode row = entry.getValue();
            if (!instrument.equals(row.path(field).asString(""))
                || !kind.equals(row.path(Finance.RECORD_KIND).asString())
                || !ApiCodeConstants.Finance.OUT.equals(row.path(Finance.DIRECTION).asString())
                || !name.equals(merchant(row))) {
                continue;
            }
            String dateField = card ? Finance.PURCHASE_DATE : Finance.WITHDRAWAL_DATE;
            LocalDate date = LocalDate.parse(row.path(dateField).asString(""));
            if (date.isBefore(start)) {
                continue;
            }
            String status = row.path(Finance.STATUS).asString();
            boolean settled = ApiCodeConstants.Finance.POSTED.equals(status)
                || (card && ApiCodeConstants.Recurring.APPROVED.equals(status));
            long amount = row.path(Finance.AMOUNT_KRW).asLong();
            var occurrence = new Occurrence(entry.getKey(), date, amount);
            if (!settled || date.isAfter(today) || excluded.contains(entry.getKey())
                || months.put(YearMonth.from(date), occurrence) != null) {
                return false;
            }
        }
        List<Occurrence> latest = months.descendingMap().values().stream().limit(3).toList();
        return latest.size() == 3 && latest.stream().allMatch(row -> ids.contains(row.id()))
            && regular(latest);
    }

    /**
     * 연속으로 확보한 조회 범위만 인정한다.
     * @created 2026-12-22
     * @usedBy recurring
     */
    private boolean covered(String instrument, LocalDate start) {
        for (JsonNode coverage : source.path(Finance.COVERAGE)) {
            String status = coverage.path(Finance.STATUS).asString("");
            if (!instrument.equals(coverage.path(Finance.TARGET_ID).asString())
                || !ApiCodeConstants.Finance.COMPLETE.equals(status)) {
                continue;
            }
            for (JsonNode range : coverage.path(Finance.COVERED_RANGES)) {
                if (!LocalDate.parse(range.path(Finance.START).asString("")).isAfter(start)
                    && !LocalDate.parse(range.path(Finance.END).asString("")).isBefore(today)) {
                    return true;
                }
            }
        }
        return false;
    }

    /**
     * 앱과 같은 중앙값 ±10%와 말일 보정 기준일 ±5일을 모두 요구한다.
     * @created 2026-12-22
     * @usedBy recurring
     */
    private static boolean regular(List<Occurrence> latest) {
        long median = latest.stream().mapToLong(Occurrence::amount).sorted().toArray()[1];
        if (median <= 0 || latest.stream().anyMatch(row -> row.amount() <= 0
            || Math.abs(row.amount() - median) > median / 10)) {
            return false;
        }
        for (int day = 1; day <= 31; day++) {
            int proposed = day;
            if (latest.stream().allMatch(row -> Math.abs(row.date().getDayOfMonth()
                - Math.min(proposed, row.date().lengthOfMonth())) <= 5)) {
                return true;
            }
        }
        return false;
    }

    /**
     * 거래처는 공백과 대소문자만 정리한다.
     * @created 2026-12-22
     * @usedBy recurring
     */
    private static String merchant(JsonNode row) {
        return row.path(Finance.MERCHANT_NAME).asString("").strip().toLowerCase(Locale.ROOT)
            .replaceAll("\\s+", " ");
    }

    /**
     * 한 회차의 근거 식별자와 날짜, 원화 금액이다.
     * @created 2026-12-22
     * @usedBy recurring, regular
     */
    private record Occurrence(String id, LocalDate date, long amount) {}
}

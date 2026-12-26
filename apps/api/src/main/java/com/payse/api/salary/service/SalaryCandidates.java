package com.payse.api.salary.service;

import com.payse.api.constants.ApiFieldConstants.Analysis;
import com.payse.api.constants.ApiFieldConstants.Finance;
import java.time.LocalDate;
import java.time.YearMonth;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Pattern;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ArrayNode;

/**
 * 미설정 사용자도 확인할 수 있는 최근 급여 입금을 같은 규칙으로 추천하고 대조한다.
 * @created 2026-12-26
 * @usedBy SalaryConfirmations, InitialAnalysisPriority
 */
public final class SalaryCandidates {

    public static final int LIMIT = 3;
    private static final Pattern PAYROLL = Pattern.compile("급여|월급|salary|payroll");
    private static final Pattern OTHER = Pattern.compile("실업|환급|환불|취소|대출|빌린|상환|지원금|보험금");
    private final List<Candidate> choices = new ArrayList<>();

    /**
     * 거래처별 최근 한 건만 대표로 삼고 과거 거래를 근거에 붙인다.
     * @created 2026-12-26
     * @usedBy SalaryConfirmations.read, InitialAnalysisPriority
     */
    public SalaryCandidates(SalaryCredits credits, Set<String> confirmed) {
        List<Deposit> deposits = new ArrayList<>();
        for (JsonNode row : credits.recent()) {
            String memo = clean(row, Finance.DESCRIPTION);
            String sender = clean(row, Finance.MERCHANT_NAME);
            if (!OTHER.matcher(memo + sender).find()) {
                deposits.add(new Deposit(
                    row.path(Finance.TRANSACTION_ID).asString(),
                    row.path(Finance.ACCOUNT_ID).asString(),
                    sender,
                    LocalDate.parse(row.path(Finance.BOOKING_DATE).asString()),
                    row.path(Finance.AMOUNT_KRW).asLong(),
                    PAYROLL.matcher(memo + sender).find()
                ));
            }
        }
        deposits.sort(Comparator.comparing(Deposit::day).reversed().thenComparing(Deposit::id));
        Set<String> groups = new HashSet<>();
        for (Deposit target : deposits) {
            String group = target.account() + "/" + target.sender();
            if (groups.contains(group)) {
                continue;
            }
            List<String> history = history(target, deposits);
            if (target.payroll() || !history.isEmpty()) {
                groups.add(group);
                if (credits.alreadyConfirmed(target.id()) || confirmed.contains(target.id())) {
                    continue;
                }
                choices.add(new Candidate(target, history));
            }
        }
        choices.sort(Comparator.comparingInt(Candidate::score).reversed());
        if (choices.size() > LIMIT) {
            choices.subList(LIMIT, choices.size()).clear();
        }
    }

    /**
     * 소문자와 공백 차이만 정규화한다.
     * @created 2026-12-26
     * @usedBy 생성자
     */
    private static String clean(JsonNode row, String key) {
        return row.path(key).asString("").toLowerCase(Locale.ROOT).replaceAll("\\s+", "");
    }

    /**
     * 날짜 차이 3일, 대상 금액의 5%까지 허용하고 과거 월마다 최근 한 건만 붙인다.
     * @created 2026-12-26
     * @usedBy 생성자
     */
    private static List<String> history(Deposit target, List<Deposit> deposits) {
        Set<YearMonth> months = new HashSet<>();
        List<String> history = new ArrayList<>();
        for (Deposit old : deposits) {
            YearMonth month = YearMonth.from(old.day());
            if (!month.isBefore(YearMonth.from(target.day()))
                || !old.account().equals(target.account())
                || !old.sender().equals(target.sender())) {
                continue;
            }
            int day = Math.min(target.day().getDayOfMonth(), month.lengthOfMonth());
            if (Math.abs(day - old.day().getDayOfMonth()) <= 3
                && Math.abs(target.amount() - old.amount()) <= target.amount() / 20
                && months.add(month)) {
                history.add(old.id());
            }
        }
        return history;
    }

    /**
     * 대상과 과거 근거를 분리한다. 금액이나 사용자 설정은 복제하지 않는다.
     * @created 2026-12-26
     * @usedBy SalaryConfirmations.read
     */
    public void export(ArrayNode output) {
        for (Candidate candidate : choices) {
            String target = candidate.target().id();
            ArrayNode ids = output.addObject().put(Analysis.TARGET_TRANSACTION_ID, target)
                .putArray(Analysis.EVIDENCE_TRANSACTION_IDS);
            candidate.history().forEach(ids::add);
            ids.add(target);
        }
    }

    /**
     * 접수 시 근거 집합을 확인하고 제출 시 실제 대상도 같은 입금인지 대조한다.
     * @created 2026-12-26
     * @usedBy InitialAnalysisPriority
     */
    public boolean matches(JsonNode items, boolean submitted) {
        if (!items.isArray() || items.isEmpty() || items.size() > LIMIT) {
            return false;
        }
        Set<String> used = new HashSet<>();
        for (JsonNode item : items) {
            Set<String> ids = new HashSet<>();
            for (JsonNode id : item.path(Analysis.EVIDENCE_TRANSACTION_IDS)) {
                if (!used.add(id.asString())) {
                    return false;
                }
                ids.add(id.asString());
            }
            if (choices.stream().noneMatch(candidate -> candidate.matches(ids, item, submitted))) {
                return false;
            }
        }
        return true;
    }

    /**
     * 급여 후보 선별에 필요한 공개 입금 정보만 보관한다.
     * @created 2026-12-26
     * @usedBy 생성자, history
     */
    private record Deposit(
        String id, String account, String sender, LocalDate day, long amount, boolean payroll
    ) {}

    /**
     * 대표 입금과 관련된 과거 입금의 식별자를 묶는다.
     * @created 2026-12-26
     * @usedBy export, matches
     */
    private record Candidate(Deposit target, List<String> history) {

        /**
         * 먼저 적요·반복이 같이 있는 후보를 둔다. 동점은 입력의 날짜·ID 순서를 보존한다.
         * @created 2026-12-26
         * @usedBy SalaryCandidates
         */
        int score() {
            return (target.payroll() ? 4 : 0) + history.size();
        }

        /**
         * 보낸 근거에 무관한 거래가 섞이거나 과거 근거로 대상을 바꾸면 거절한다.
         * @created 2026-12-26
         * @usedBy SalaryCandidates.matches
         */
        boolean matches(Set<String> ids, JsonNode item, boolean submitted) {
            return ids.contains(target.id())
                && (!submitted || target.id().equals(item.path(Analysis.TARGET_TRANSACTION_ID)
                    .asString("")))
                && ids.stream().allMatch(id -> id.equals(target.id()) || history.contains(id));
        }
    }
}

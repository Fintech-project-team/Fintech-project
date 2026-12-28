package com.payse.api.finance.mapper;

import com.payse.api.constants.ApiCodeConstants;
import com.payse.api.constants.ApiConfigConstants;
import com.payse.api.constants.ApiFieldConstants.Finance;
import com.payse.api.finance.dto.WriteChange;
import com.payse.api.finance.service.FinancialJson;
import com.payse.api.finance.validation.FinancialInput;
import com.payse.api.salary.service.SalaryCandidates;
import com.payse.api.salary.service.SalaryCredits;
import jakarta.persistence.EntityManager;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.UUID;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * 원천 급여 근거를 건드리지 않고 사용자 회차별 확인과 현재 거래의 일치 여부를 관리한다.
 * @created 2026-12-26
 * @usedBy FinancialRepository, FinancialService, AnalysisJobs
 */
public final class SalaryConfirmations {

    private final EntityManager manager;
    private final WriteStore store;

    /**
     * 인증 및 쓰기 영수증과 같은 트랜잭션을 공유한다.
     * @created 2026-12-26
     * @usedBy FinancialRepository.salaryReceipts
     */
    SalaryConfirmations(EntityManager manager) {
        this.manager = manager;
        store = new WriteStore(manager);
    }

    /**
     * 소유자의 회차별 상태와 원천 지문만 읽는다.
     * @created 2026-12-26
     * @usedBy read, replace, candidates
     */
    private List<ObjectNode> rows(UUID owner) {
        store.requireOwner(owner);
        return store.rows(
            """
            SELECT jsonb_build_object(
              'payMonth', c.pay_month, 'confirmation', c.confirmation,
              'facts', COALESCE(
                jsonb_object_agg(t.transaction_id, t.facts_hash)
                  FILTER (WHERE t.transaction_id IS NOT NULL),
                CAST('{}' AS jsonb)
              )
            )
            FROM payse.salary_receipt_confirmations c
            LEFT JOIN payse.salary_receipt_transactions t
              ON t.user_id = c.user_id
              AND t.pay_month = c.pay_month
            WHERE c.user_id = ?
            GROUP BY c.user_id, c.pay_month
            ORDER BY c.pay_month
            """,
            owner
        );
    }

    /**
     * 이미 확인한 대상을 최초 분석 대상으로 다시 추천하지 않는다.
     * @created 2026-12-26
     * @usedBy AnalysisJobs
     */
    public SalaryCandidates candidates(UUID owner, ObjectNode source) {
        return new SalaryCandidates(new SalaryCredits(source), confirmed(rows(owner)));
    }

    /**
     * 확정한 근거만 우선 분석에서 제외한다.
     * @created 2026-12-26
     * @usedBy read, candidates
     */
    private Set<String> confirmed(List<ObjectNode> rows) {
        Set<String> result = new HashSet<>();
        for (ObjectNode row : rows) {
            String state = row.path(Finance.CONFIRMATION).asString();
            if (ApiCodeConstants.Finance.CONFIRMED.equals(state)) {
                result.addAll(row.path(Finance.FACTS).propertyNames());
            }
        }
        return result;
    }

    /**
     * 같은 원천·버전에서만 합칠 수 있는 별도 응답을 만든다. 숨긴 묶음은 통째로 제외한다.
     * @created 2026-12-26
     * @usedBy FinancialService.salaryReceipts
     */
    public ObjectNode read(UUID owner, ObjectNode source) {
        var rows = rows(owner);
        var credits = new SalaryCredits(source);
        ObjectNode response = store.select(source, Finance.DATA_VERSION, Finance.SOURCE_VERSION,
            Finance.RULE_VERSION, Finance.AS_OF);
        response.put(Finance.SALARY_VERSION, ApiConfigConstants.Finance.SALARY_VERSION);
        var output = response.putArray(Finance.SALARY_RECEIPTS);
        for (ObjectNode row : rows) {
            JsonNode facts = row.path(Finance.FACTS);
            if (facts.propertyNames().stream().anyMatch(id -> credits.visible(id) == null)) {
                response.put(Finance.SALARY_ACCESS, ApiCodeConstants.Finance.RESTRICTED);
                continue;
            }
            String month = row.path(Finance.PAY_MONTH).asString();
            boolean valid = facts.propertyNames().stream().allMatch(id ->
                credits.confirmable(month, id)
                    && digest(credits.visible(id)).equals(facts.path(id).asString()));
            ObjectNode entry = store.select(row, Finance.PAY_MONTH, Finance.CONFIRMATION);
            entry.put(Finance.REVIEW_STATE,
                valid ? ApiCodeConstants.Finance.VALID : ApiCodeConstants.Finance.REVIEW);
            var ids = entry.putArray(Finance.TRANSACTION_IDS);
            facts.propertyNames().stream().sorted().forEach(ids::add);
            output.add(entry);
        }
        new SalaryCandidates(credits, confirmed(rows))
            .export(response.putArray(Finance.INITIAL_CANDIDATES));
        return response;
    }

    /**
     * 버전 경쟁은 잠긴 사용자 행에서 결정하고 거래 중복은 DB 제약으로도 차단한다.
     * @created 2026-12-26
     * @usedBy FinancialService.write
     */
    public WriteChange replace(UUID owner, String month, ObjectNode body, ObjectNode source) {
        ObjectNode before = rows(owner).stream()
            .filter(row -> month.equals(row.path(Finance.PAY_MONTH).asString()))
            .findFirst().orElse(null);
        var credits = new SalaryCredits(source);
        if (before != null && before.path(Finance.FACTS).propertyNames().stream()
            .anyMatch(id -> credits.visible(id) == null)) {
            throw WriteStore.forbidden();
        }
        String state = body.path(Finance.CONFIRMATION).asString();
        if (ApiCodeConstants.Finance.CANCELLED.equals(state) && before == null) {
            throw WriteStore.conflict();
        }
        ObjectNode after = store.select(body, Finance.CONFIRMATION).put(Finance.PAY_MONTH, month);
        ObjectNode facts = after.putObject(Finance.FACTS);
        for (JsonNode value : body.path(Finance.TRANSACTION_IDS)) {
            String id = FinancialInput.id(value).toString();
            JsonNode row = credits.visible(id);
            if (row == null) {
                throw WriteStore.forbidden();
            }
            if (!credits.confirmable(month, id)) {
                throw WriteStore.conflict();
            }
            facts.put(id, digest(row));
        }
        if (after.equals(before)) {
            throw WriteStore.conflict();
        }
        persist(owner, month, state, source.path(Finance.SOURCE_VERSION).asString(), facts);
        WriteStore.Journal journal = store.journal();
        journal.add(ApiCodeConstants.Finance.SALARY_RECEIPT, UUID.randomUUID(), before, after);
        return new WriteChange(journal.refs, journal.audit);
    }

    /**
     * 이전 연결은 부모와 함께 교체하며 변경 전후의 지문과 참조는 영수증에 남는다.
     * @created 2026-12-26
     * @usedBy replace
     */
    private void persist(UUID owner, String month, String state, String version, ObjectNode facts) {
        manager.createNativeQuery("""
            DELETE FROM payse.salary_receipt_confirmations
            WHERE user_id = ?1
              AND pay_month = ?2
            """)
            .setParameter(1, owner).setParameter(2, month).executeUpdate();
        manager.createNativeQuery("""
            INSERT INTO payse.salary_receipt_confirmations
              (user_id, pay_month, confirmation, source_version)
            VALUES (?1, ?2, ?3, ?4)
            """)
            .setParameter(1, owner).setParameter(2, month)
            .setParameter(3, state).setParameter(4, version).executeUpdate();
        for (String id : facts.propertyNames()) {
            manager.createNativeQuery("""
                INSERT INTO payse.salary_receipt_transactions
                  (user_id, pay_month, transaction_id, facts_hash)
                VALUES (?1, ?2, ?3, ?4)
                """)
                .setParameter(1, owner).setParameter(2, month)
                .setParameter(3, UUID.fromString(id))
                .setParameter(4, facts.path(id).asString()).executeUpdate();
        }
    }

    /**
     * 원천 일괄 갱신만으로 확인이 풀리지 않도록 개별 거래의 실질 변경만 비교한다.
     * @created 2026-12-26
     * @usedBy read, replace
     */
    private String digest(JsonNode row) {
        ObjectNode facts = (ObjectNode) row.deepCopy();
        facts.remove(Finance.SOURCE_VERSION);
        return FinancialJson.digest(facts);
    }
}

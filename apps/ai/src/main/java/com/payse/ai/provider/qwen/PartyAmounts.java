package com.payse.ai.provider.qwen;

import com.payse.ai.constants.AiConfigConstants;
import com.payse.ai.constants.AiFieldConstants.Analysis;
import com.payse.ai.constants.AiFieldConstants.Guide;
import java.util.HashSet;
import java.util.Set;
import tools.jackson.databind.JsonNode;
import tools.jackson.databind.json.JsonMapper;
import tools.jackson.databind.node.ArrayNode;
import tools.jackson.databind.node.ObjectNode;

/**
 * 감마 시험의 거래별 공개 필드를 새 객체로 한정한다. 원천과 공개 API 금액은 바꾸지 않는다.
 * @created 2026-12-29
 * @usedBy GroundedRows, QwenGateway
 */
final class PartyAmounts {
    private static final JsonMapper JSON = JsonMapper.builder().build();

    /**
     * 요청 간 거래나 판정 상태를 보관하지 않는다.
     * @created 2026-12-29
     * @usedBy PartyAmounts
     */
    private PartyAmounts() {}

    /**
     * 대상 거래가 있으면 맨 앞에 두고, 반복 후보는 해당 근거 전체를 한 번씩 보낸다.
     * @created 2026-12-29
     * @usedBy GroundedRows.sequences
     */
    static ObjectNode project(ObjectNode packet) {
        var projected = JSON.createObjectNode();
        ArrayNode pairs = projected.putArray(Analysis.TRANSACTIONS);
        Set<String> seen = new HashSet<>();
        if (!packet.hasNonNull(Analysis.CANDIDATE_KEY)) {
            JsonNode target = packet.path(Guide.TARGET);
            JsonNode targetId = packet.path(Analysis.TARGET_TRANSACTION_ID);
            if (!target.path(Analysis.TRANSACTION_ID).equals(targetId)) {
                throw new IllegalArgumentException();
            }
            append(pairs, target, seen);
        }
        for (JsonNode transaction : packet.path(Analysis.TRANSACTIONS)) {
            append(pairs, transaction, seen);
        }
        JsonNode refs = packet.path(Analysis.EVIDENCE_TRANSACTION_IDS);
        Set<String> expected = new HashSet<>();
        refs.forEach(id -> expected.add(id.asString("")));
        if (seen.isEmpty() || seen.size() != refs.size() || !seen.equals(expected)) {
            throw new IllegalArgumentException();
        }
        return projected;
    }

    /**
     * 이름이 없는 경우 적요로 대체하지 않는다. 금액·방향·근거가 잘못되면 전송 전에 중단한다.
     * @created 2026-12-29
     * @usedBy project
     */
    private static void append(ArrayNode pairs, JsonNode transaction, Set<String> seen) {
        String id = transaction.path(Analysis.TRANSACTION_ID).asString("");
        JsonNode amount = transaction.path(Analysis.AMOUNT_KRW);
        JsonNode name = transaction.path(Analysis.MERCHANT_NAME);
        boolean validAmount = amount.isIntegralNumber() && amount.canConvertToLong()
            && amount.asLong() >= 0;
        if (id.isBlank() || !seen.add(id) || !validAmount || !(name.isString() || name.isNull())) {
            throw new IllegalArgumentException();
        }
        long signed = switch (transaction.path(Analysis.DIRECTION).asString("")) {
            case AiConfigConstants.Analysis.INCOMING -> amount.asLong();
            case AiConfigConstants.Analysis.OUTGOING -> -amount.asLong();
            default -> throw new IllegalArgumentException();
        };
        ObjectNode pair = pairs.addObject();
        pair.set(Analysis.MERCHANT_NAME, name);
        pair.put(Analysis.AMOUNT_KRW, signed);
    }

    /**
     * 이름·금액만으로 확인 불가능한 사건은 모델이 추측해도 소득·지출로 바꾸지 않는다.
     * @created 2026-12-29
     * @usedBy GroundedRows.Row.partyDecision
     */
    static boolean needsReview(ObjectNode packet) {
        JsonNode target = packet.path(Guide.TARGET);
        String id = target.path(Analysis.TRANSACTION_ID).asString("");
        if (id.isEmpty()) {
            return packet.path(Analysis.TRANSACTIONS).valueStream()
                .anyMatch(PartyAmounts::ambiguous);
        }
        if (ambiguous(target)) {
            return true;
        }
        for (JsonNode prior : packet.path(Analysis.EXISTING_CLASSIFICATIONS)) {
            String basic = prior.path(Analysis.VALUE).asString("");
            boolean protectedClass = AiConfigConstants.Analysis.INTERNAL_TRANSFER.equals(basic)
                || AiConfigConstants.Analysis.CARD_PAYMENT.equals(basic);
            if (protectedClass && id.equals(prior.path(Analysis.TRANSACTION_ID).asString(""))) {
                return true;
            }
        }
        for (JsonNode relation : packet.path(Analysis.RELATIONS)) {
            boolean linked = id.equals(relation.path(Analysis.FROM_ID).asString(""))
                || id.equals(relation.path(Analysis.TO_ID).asString(""));
            String kind = relation.path(Analysis.KIND).asString("");
            if (linked && AiConfigConstants.Analysis.INTERNAL_TRANSFER.equals(kind)) {
                return true;
            }
        }
        return false;
    }

    /**
     * 0원과 빈 이름, 환급·승인 취소는 부호만으로 목적을 확정할 수 없다.
     * @created 2026-12-29
     * @usedBy needsReview
     */
    private static boolean ambiguous(JsonNode transaction) {
        String kind = transaction.path(Analysis.RECORD_KIND).asString("");
        return transaction.path(Analysis.AMOUNT_KRW).asLong() == 0
            || transaction.path(Analysis.MERCHANT_NAME).asString("").isBlank()
            || AiConfigConstants.Analysis.CARD_CANCELLATION.equals(kind)
            || AiConfigConstants.Analysis.CARD_REFUND.equals(kind);
    }
}

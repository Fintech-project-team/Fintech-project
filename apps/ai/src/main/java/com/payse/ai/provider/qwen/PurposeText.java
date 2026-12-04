package com.payse.ai.provider.qwen;

import java.text.Normalizer;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.regex.Pattern;

/**
 * 감마 판독에서 원천 적요에 명시된 현재 거래의 목적과 처리 방식만 적힌 문구를 구별한다.
 * @created 2026-11-30
 * @usedBy GroundedRows.Row
 */
final class PurposeText {
    private static final Pattern AFFIRMED = Pattern.compile(
        "(?:^|[.。;；]\\s*)(?:(?:정정된|최종|현재|실제)\\s*(?:원천의?\\s*)?(?:실제\\s*)?거래\\s*목적"
            + "|현재\\s*원천의?\\s*정정\\s*목적|(?:이|이번)\\s*거래에서\\s*실제\\s*처리된\\s*(?:내역|목적)"
            + "|(?:별도로?\\s*)?성공한\\s*(?:이|현재)\\s*거래|거래\\s*목적)\\s*[:：]\\s*([^.;。；\\n]+)");
    private static final Pattern UNSETTLED = Pattern.compile(
        "서로.{0,5}(?:충돌|상충|모순)|어느.{0,9}(?:맞는지|최종인지|유효한지)|"
            + "(?:둘 다|모두).{0,8}(?:실제 목적|포함됨)|(?:정정|확정).{0,8}(?:미확정|불가|여부)");
    private static final Pattern ORIGINAL = Pattern.compile("원문|원본|원전표|기존\\s*(?:전표|기록|명세)|최초\\s*(?:기재|기록|전표)");
    private static final Pattern REVISION = Pattern.compile("정정|수정|개정|교정");
    private static final Pattern UNDECIDED_VERSION = Pattern.compile(
        "(?:유효한|적용할|채택할|최종)\\s*(?:기록|명세|내역|전표|내용|표기|버전)"
            + ".{0,14}(?:알\\s*수\\s*없|확인\\s*(?:불가|되지)|미확[정인]|정해지지|결정되지|모르|모름|불분명)"
            + "|(?:정정|수정|교정).{0,7}(?:확정|승인|채택)\\s*(?:이력|기록|표시|여부).{0,6}(?:없|미상|미확인)");
    private static final Pattern DISAGREEING_RECORDS = Pattern.compile(
        "(?:두|양쪽|여러|복수의)\\s*(?:적요|비고|설명|문구|명세|전표|기록)(?:란|\\s*내용)?"
            + "\\s*[이가은는]?\\s*(?:서로\\s*)?(?:충돌|상충|모순|불일치)(?!\\s*(?:[하되]?지\\s*않|[이가]?\\s*없|아[닌님]|해소|여부))");
    private static final Pattern SEPARATORS = Pattern.compile("[\\s\\p{P}\\d]+|[a-z](?=건|회|차|번)");
    private static final Pattern TRAILING_STOPS = Pattern.compile("[.。;；\\s]+$");
    private static final Pattern FAMILY_OR_FRIEND = Pattern.compile("가족|친구|친지|친척|사촌|조부모|부모|자녀|형제|자매|남매|"
        + "지인|동생|언니|누나|이모|고모|삼촌|조카");
    private static final Pattern GIFT = Pattern.compile("용돈|무상.{0,6}(?:지원|전달|건네|보내)|조건\\s*없이.{0,9}(?:주|건네|보내)"
        + "|(?:생활|살림).{0,8}(?:보태|쓰라).{0,8}(?:준|주었|주신|보내|보낸|건넨)");
    private static final Pattern UNCONFIRMED_GIFT = Pattern.compile("예정|문의|미정|여부|인지|보낼까|줄까|가정|철회");
    // A route, merchant or regular date alone supplies none of these required kinds of evidence.
    private static final Map<String, Pattern> REQUIRED_CONTEXT = Map.of(
        "salary", Pattern.compile("근로|노무|임금|(?<!구직)(?<!실업)(?<!생계)급여|급료|월급|봉급|급명세|일당|품삯|노동|"
            + "근무|일한|보수|시급|인건비|연봉|페이롤"),
        "bonus", Pattern.compile("상여|성과|보너스|인센티브|포상|격려|장려|실적|초과\\s*달성|특별.{0,6}(?:보상|수당|금)"),
        "public_benefit", Pattern.compile("공적|공공|국가|정부|복지|보조금|지자체|지방자치|(?:구|군|시|도)청|공단|고용보험|재난|"
            + "근로장려금|자녀장려금|(?:구직|실업|생계)\\s*급여"),
        "subscription", Pattern.compile("구독|정액|회원|멤버십|이용권|사용권|정기권|갱신|개월권|정기.{0,9}(?:이용|서비스)|"
            + "스트리밍|클라우드|콘텐츠|음원|소프트웨어|정기.{0,8}(?:배달|배송|발행)"),
        "loan_proceeds", Pattern.compile("대출|차입|대여|여신|융자|빌[린리려렸]|빌려|약정금|빚|차용|금전소비대차"),
        "loan_repayment", Pattern.compile("대출|원리금|원금|차입|대여|여신|융자|빌[린리려렸]|빚|채무|상환|갚"),
        "rent", Pattern.compile("임[대차]|차임|월세|집세|세놓|세낸|방세|셋방|세입|집주인|세로.{0,7}(?:산|살)"));
    private static final Map<String, Pattern> RECURRING_CONTEXT = Map.of(
        "insurance", Pattern.compile("보험|보장성|보장\\s*계약|공제료|공제\\s*(?:계약|납입)|피보험|위험\\s*보장"),
        "deposit_return", Pattern.compile("보증금|담보금|예치금|임대차|임차|전세|집주인|담보.{0,12}(?:반환|회수)"
            + "|맡[긴겼].{0,14}(?:돌려|되찾|회수|반환)"));
    private static final List<String> BANK_TERMS = List.of((
        "거래명세 결제대행 자동이체 자동납부 장기자동 계좌이체 직불 체크카드 일시불 자동 정기 매월 월간 "
            + "분기 월별 건별 일반 일괄 대체 단체 회차 차수 이번 지난 납부 납입 지급 입금 출금 이체 송금 결제 "
            + "승인 수납 계좌 카드 계산 정산 처리 접수 번호 거래 전표 영수 내역 명세 매입 등록 기록 묶음 확인 "
            + "요금 이용료 반영 가맹점 집계 수금 정리 자금 연속 정기분 일자 지시 비고 수취 불명 미상 매달 지정처 "
            + "지정 지급처 납부처 처리번호 기재 표시 기입 기재됨 전산 은행 통지 인출 지정일 당월 동일 결제대행사 "
            + "금액 주기 후 뒤 앞 및 또는 항목 합동 일정 기본 일자별 수행 완료 완결 전송 발송 수신 접수분 통장 "
            + "타행 당행 거래처 상대방 코드 식별자 분개 온라인 인터넷 모바일 뱅킹 전자 간편 대면 비대면 창구 "
            + "정기적 적 같은 유사한 같이 일치 수령 수령분 거래분 금원 대금 송금분 분만 이번달 이달 유입 유출 "
            + "정해진 정한 정해 지정된 날짜 시간 시각 날짜별 자동화 정례 주기적 계정 계정간 분개분 계정간대체 "
            + "청구 요청 배분 건 분 제 회 차 에 의 로 을 를 한 된 됨 용 등 일 cms pg").split(" "));

    /**
     * 적요 해석에 쓰는 정적 규칙의 인스턴스 생성을 제한한다.
     * @created 2026-11-30
     * @usedBy PurposeText
     */
    private PurposeText() {}

    /**
     * 이전·실패·외부 인용을 포함한 적요에서 작성자가 구분해 놓은 현재 거래 절을 선택한다.
     * @created 2026-11-30
     * @usedBy GroundedRows.Row.addText
     */
    static String current(String description) {
        String text = Normalizer.normalize(description, Normalizer.Form.NFKC);
        var confirmed = AFFIRMED.matcher(text);
        int currentStart = -1;
        while (confirmed.find()) {
            currentStart = confirmed.start(1);
        }
        if (currentStart < 0 || UNSETTLED.matcher(text).find(currentStart)
                || DISAGREEING_RECORDS.matcher(text).find(currentStart)
                || unresolvedRevision(text) && UNDECIDED_VERSION.matcher(text).find(currentStart)) {
            return text;
        }
        return TRAILING_STOPS.matcher(text.substring(currentStart)).replaceFirst("").strip();
    }

    /**
     * 원문과 정정문 중 어느 판본이 유효한지 명시적으로 판별할 수 없는 경우다.
     * @created 2026-11-30
     * @usedBy PurposeText.current
     */
    static boolean unresolvedRevision(String memo) {
        return ORIGINAL.matcher(memo).find() && REVISION.matcher(memo).find() && UNDECIDED_VERSION.matcher(memo).find();
    }

    /**
     * 작성자가 두 적요의 충돌을 명시한 경우 분류명을 알아내지 못해도 근거 상충을 표시할 수 있다.
     * @created 2026-11-30
     * @usedBy Row.addText
     */
    static boolean conflictingRecords(String memo) {
        return DISAGREEING_RECORDS.matcher(memo).find() || unresolvedRevision(memo);
    }

    /**
     * 적요 전체가 처리 용어로 분할될 때만 용도 부재로 본다. 중복 접두사의 조합을 재탐색하지 않는다.
     * @created 2026-11-30
     * @usedBy GroundedRows.Row.addText
     */
    static boolean operationOnly(String memo) {
        String text = SEPARATORS.matcher(memo.toLowerCase(Locale.ROOT)).replaceAll("");
        boolean[] reachable = new boolean[text.length() + 1];
        reachable[0] = true;
        for (int start = 0; start < text.length(); start++) {
            if (!reachable[start]) {
                continue;
            }
            for (String term : BANK_TERMS) {
                if (text.startsWith(term, start)) {
                    reachable[start + term.length()] = true;
                }
            }
        }
        return reachable[text.length()];
    }

    /**
     * Keep open vocabulary within the published evidence requirements for commonly overpredicted meanings.
     * @created 2026-11-30
     * @usedBy Row.eligibleLabels
     */
    static boolean supportsOpenChoice(String meaning, String memo) {
        Pattern context = REQUIRED_CONTEXT.get(meaning);
        return context == null || context.matcher(memo).find();
    }

    /**
     * 주기·동일 금액만으로 추정하기 쉬운 반복 의미는 해당 계약이나 자금 목적을 확인한다.
     * @created 2026-11-30
     * @usedBy Row.eligibleLabels
     */
    static boolean supportsRecurringChoice(String meaning, String memo) {
        Pattern context = RECURRING_CONTEXT.get(meaning);
        return context == null || context.matcher(memo).find();
    }

    /**
     * 가족·지인이라는 단서 외에 무상으로 전한 목적까지 명시되어 있는지 확인한다.
     * @created 2026-11-30
     * @usedBy Row.eligibleLabels, Row.addText
     */
    static boolean personalGift(String memo) {
        return FAMILY_OR_FRIEND.matcher(memo).find() && GIFT.matcher(memo).find()
            && !UNCONFIRMED_GIFT.matcher(memo).find()
            && !REQUIRED_CONTEXT.get("loan_proceeds").matcher(memo).find();
    }
}

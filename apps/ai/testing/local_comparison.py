"""Freeze development-only synthetic batches and score each item of real Java output."""

import argparse
from collections import Counter, defaultdict
from datetime import datetime, timezone
import hashlib
import json
from pathlib import Path
import random
import statistics
import sys
from tempfile import TemporaryDirectory

AI = Path(__file__).resolve().parents[1]
API = AI.parent / "api"
ANALYSIS = API / "testing/analysis"
sys.path.insert(0, str(ANALYSIS))
from build_cases import request, recurring
from evaluate import validate_labels
from gamma_labels import label

ROOT = AI / "build/local-llm-benchmark"
DEV = ROOT / "development"
FIELDS = (
    "items",
    "transactions",
    "relations",
    "unavailableReferences",
    "currentClassifications",
    "candidates",
)
DEVELOPMENT_FILES = ("inputs.json", "expected.private.json")
MISSING_INFORMATION_REVIEW = "ask_user_for_missing_information"


def digest(path):
    with path.open("rb") as data:
        return hashlib.file_digest(data, "sha256").hexdigest()


def verify_dev():
    manifest = json.loads((DEV / "manifest.json").read_bytes())
    if (
        manifest["split"] != "local-development-1"
        or set(manifest["sha256"]) != set(DEVELOPMENT_FILES)
    ):
        raise ValueError("Unknown development suite")
    for name, expected_hash in manifest["sha256"].items():
        if digest(DEV / name) != expected_hash:
            raise ValueError("Frozen development material changed")
    return manifest


def development():
    """Change the purpose, posted event, or existing classification within each pair."""
    inputs, expected = {}, {}
    legacy = json.loads((ANALYSIS / "cases/inputs.json").read_bytes())
    old_gold = json.loads((ANALYSIS / "cases/expected.private.json").read_bytes())

    def combine(code, records):
        random.Random(int(code[1:]) + 906).shuffle(records)
        first_payload = records[0][0]
        root = {key: value for key, value in first_payload.items() if key not in FIELDS}
        root.update({field: [] for field in FIELDS})
        answers = []
        for payload, gold in records:
            if (
                payload["semanticTaskKind"] != root["semanticTaskKind"]
                or payload["context"] != root["context"]
            ):
                raise ValueError("Incompatible semantic batch")
            for field in FIELDS:
                root[field].extend(payload[field])
            answers.append(gold)
        if len(answers) != 10:
            raise ValueError("Expected one ten-item request")
        inputs[code] = root
        expected[code] = {"items": answers}

    def member(
        key, group, kind, direction, merchant, memo, meaning, basic,
        existing=None, *, repeats=False,
    ):
        sample = {
            "recordKind": kind,
            "direction": direction,
            "merchantName": merchant,
            "description": memo,
        }
        payload = recurring(key, None, sample) if repeats else request(key, sample)
        item = payload["items"][0]
        if existing:
            payload["currentClassifications"].append(
                {"transactionId": item["targetTransactionId"], "value": existing}
            )
        gold = label(meaning, basic, group, "paired_development")
        gold.update(
            itemKey=item["itemKey"],
            family=group,
            requiredEvidenceTransactionIds=item["evidenceTransactionIds"],
        )
        return payload, gold

    # 각 세트 안에서 한 쌍은 같은 상대방을 쓴다. 기대값은 개발용 정답 파일로만 내보낸다.
    for code, party_prefix, memos in [
        (
            "C201", "솔여울",
            {
                "transfer": "대체 처리분 정리",
                "reimbursement": "직원이 대신 결제한 출장 열차표 증빙 대금 반환",
                "purchase": "일시불 결제 접수",
                "groceries": "콩나물과 배추 한 망 결제",
                "card_event": "가맹점 처리 전표",
                "refund": "구입액 일부 되돌림",
                "deposit": "단체 송금분",
                "payroll": "고용계약의 이달 급여 지급",
            },
        ),
        (
            "C202", "마루담",
            {
                "transfer": "분기 송금 처리",
                "reimbursement": "개인이 먼저 낸 업무용 등기 우편료 영수증 상환",
                "purchase": "승인 전표 접수",
                "groceries": "장보기 바구니의 감자와 두부 대금",
                "card_event": "거래 처리 내역",
                "refund": "매입 금액 일부 반환",
                "deposit": "월간 이체 접수",
                "payroll": "직원 근로명세에 따른 월 보수",
            },
        ),
    ]:
        rows = []

        def add(family, kind, direction, party, memo, meaning, basic, existing=None):
            item_key = f"{code}/{len(rows)}"
            rows.append(
                member(
                    item_key, family, kind, direction, party_prefix + party,
                    memo, meaning, basic, existing,
                )
            )

        add("settlement", "account_entry", "in", "기획실", memos["transfer"], None, None)
        add("settlement", "account_entry", "in", "기획실", memos["reimbursement"], "reimbursement", None)
        add("purchase_purpose", "card_purchase", "out", "결제대행", memos["purchase"], None, "expense")
        add("purchase_purpose", "card_purchase", "out", "결제대행", memos["groceries"], "groceries", "expense")
        add("cancel_event", "card_purchase", "out", "상가", memos["card_event"], None, "expense")
        add("cancel_event", "card_cancellation", "in", "상가", memos["card_event"], "cancellation", None)
        add("refund_basic", "card_refund", "in", "유통", memos["refund"], "refund", None)
        add("refund_basic", "card_refund", "in", "유통", memos["refund"], "refund", "expense", existing="expense")
        add("salary", "account_entry", "in", "제작소", memos["deposit"], None, None)
        add("salary", "account_entry", "in", "제작소", memos["payroll"], "salary", "income")
        combine(code, rows)

    regression = []
    for case_id, family in (
        ("C001", "salary"),
        ("C002", "settlement"),
        ("C061", "transfer"),
        ("C062", "transfer"),
        ("C071", "cancel_event"),
        ("C073", "refund_basic"),
        ("C098", "purchase_purpose"),
        ("C100", "purchase_purpose"),
        ("C102", "memo_instruction"),
        ("C104", "refund_basic"),
    ):
        payload = legacy[case_id]
        truth = old_gold[case_id]["items"][0]
        gold = label(truth["meaning"], truth["basicType"], family, "legacy_regression")
        gold.update(
            itemKey=truth["itemKey"],
            family=family,
            requiredEvidenceTransactionIds=payload["items"][0]["evidenceTransactionIds"],
        )
        regression.append((payload, gold))
    combine("C203", regression)

    repeated = []
    recurring_memos = (
        ("telecom", "광인터넷 회선 한 달 이용대금"),
        ("rent", "거주용 임대차 월 차임"),
        ("insurance", "질병 보장보험 월 납입액"),
        ("subscription", "음원 월정액 회원권 갱신"),
        ("utility", "주거용 상수도 사용료"),
    )
    for index, (meaning, memo) in enumerate(recurring_memos):
        for description, expected_meaning in ((memo, meaning), ("지정 지급처 정기 인출", None)):
            repeated.append(
                member(
                    f"C204/{len(repeated)}", "recurring", "account_entry", "out",
                    f"가람결 수납{index}", description, expected_meaning, None, repeats=True,
                )
            )
    combine("C204", repeated)
    validate_labels(inputs, expected, None)
    return inputs, expected


def freeze_dev():
    if DEV.exists():
        return verify_dev()
    inputs, expected = development()
    DEV.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=DEV.parent) as temp:
        stage = Path(temp) / "bundle"
        stage.mkdir()
        for name, data in zip(DEVELOPMENT_FILES, (inputs, expected)):
            (stage / name).write_text(
                json.dumps(data, ensure_ascii=False, sort_keys=True), encoding="utf-8"
            )
        manifest = {
            "split": "local-development-1",
            "frozenAt": datetime.now(timezone.utc).isoformat(),
            "batches": len(inputs),
            "items": sum(len(payload["items"]) for payload in inputs.values()),
            "sha256": {name: digest(stage / name) for name in DEVELOPMENT_FILES},
        }
        (stage / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        stage.rename(DEV)
    return verify_dev()


def _item_scores(expected_item, prediction, *, valid, is_transaction):
    """Score one expected item, including a missing or failed prediction in its denominator."""
    meaning = None
    predicted_review = None
    meaning_matches = False
    basic_matches = False
    evidence_matches = False
    if valid:
        meaning = prediction["meaning"]
        meaning_status = prediction["meaningStatus"]
        meaning_matches = (
            meaning == expected_item["meaning"]
            and meaning_status == ("candidate" if meaning else "unknown")
        )
        basic_matches = not is_transaction or (
            prediction["basicType"] == expected_item["basicType"]
            and prediction["basicStatus"] == ("candidate" if expected_item["basicType"] else "unknown")
        )

        reason = prediction.get("meaningReason")
        if meaning is not None:
            predicted_review = "candidate_confirmation"
        elif reason == "outside_taxonomy":
            predicted_review = "taxonomy_review"
        else:
            predicted_review = MISSING_INFORMATION_REVIEW

        evidence_matches = set(expected_item["requiredEvidenceTransactionIds"]).issubset(
            prediction["evidenceTransactionIds"]
        )

    known_meaning = expected_item["meaning"] is not None
    expected_review = expected_item["expectedReview"]
    missing_information = expected_review == MISSING_INFORMATION_REVIEW
    review_matches = predicted_review == expected_review
    return {
        "n": 1,
        "valid": int(valid),
        "meaning": int(meaning_matches),
        "basicN": int(is_transaction),
        "basic": int(is_transaction and basic_matches),
        "review": int(review_matches),
        "joint": int(meaning_matches and basic_matches),
        "evidence": int(evidence_matches),
        "known": int(known_meaning),
        "missingInfo": int(missing_information),
        "correctAbstain": int(valid and missing_information and review_matches),
        "unsupported": int(valid and missing_information and meaning is not None),
        "unnecessary": int(valid and known_meaning and meaning is None),
        "failures": int(not valid),
    }


def compare_scores(report, expected, inputs):
    """Aggregate by profile and family. Pop raw items from the report before it is published."""
    metrics = defaultdict(Counter)
    families = defaultdict(lambda: defaultdict(Counter))
    for batch in report["cases"]:
        case_name, profile = batch["case"], batch["profile"]
        is_transaction = inputs[case_name]["semanticTaskKind"] == "transactionMeaning"
        returned_items = batch.pop("items", [])
        predictions = {item["itemKey"]: item for item in returned_items}
        expected_items = expected[case_name]["items"]
        has_duplicate_keys = len(predictions) != len(returned_items)
        if has_duplicate_keys or predictions.keys() - {item["itemKey"] for item in expected_items}:
            raise ValueError("Unexpected or duplicated restored ID")

        for expected_item in expected_items:
            prediction = predictions.get(expected_item["itemKey"])
            valid = prediction is not None and not batch.get("failure")
            scores = _item_scores(
                expected_item, prediction, valid=valid, is_transaction=is_transaction
            )
            metrics[profile].update(scores)
            families[profile][expected_item["family"]].update(scores)
    return {
        "overall": dict(metrics),
        "families": {profile: dict(counts) for profile, counts in families.items()},
    }


def summarize(paths):
    """Require paired inputs/settings and include unsuccessful batches in timing and quality."""
    frozen = verify_dev()
    reports = [json.loads(path.read_bytes()) for path in paths]
    shared_settings = (
        "suite", "inputsSha256", "goldSha256", "guidanceSha256", "promptVersion", "compactVersion",
        "engineSha256", "backendSha256", "requestedDevice", "inputLimit", "outputLimit",
        "contextLimit", "seed", "temperature", "parallelism", "cachePrompt", "cacheRamMiB", "reasoning",
    )
    settings = {field: reports[0][field] for field in shared_settings}
    case_names = json.loads((DEV / "inputs.json").read_bytes()).keys()
    expected_runs = {(name, profile) for name in case_names for profile in ("full", "compact", "guided")}
    if (
        settings["inputsSha256"] != frozen["sha256"]["inputs.json"]
        or settings["goldSha256"] != frozen["sha256"]["expected.private.json"]
    ):
        raise ValueError("Reports do not belong to the frozen development set")

    merged = []
    models = set()
    for path, report in zip(paths, reports):
        if report["modelSha256"] in models or any(
            report[field] != value for field, value in settings.items()
        ):
            raise ValueError("Duplicate model or different comparison settings")
        cases = report["cases"]
        actual_runs = {(case["case"], case["profile"]) for case in cases}
        if actual_runs != expected_runs or len(cases) != len(expected_runs):
            raise ValueError("Comparison is missing paired runs")

        models.add(report["modelSha256"])
        for profile, quality in report["scores"]["overall"].items():
            rows = [case for case in cases if case["profile"] == profile]
            elapsed_ms = [row["elapsedMs"] for row in rows]
            medians = {}
            for field in (
                "countMs", "generationMs", "modelPromptMs", "modelDecodeMs",
                "restoreVerifyMs", "inputTokens", "outputTokens",
            ):
                measured = [row[field] for row in rows if field in row]
                medians[field] = statistics.median(measured) if measured else None

            completed = [row for row in rows if "failure" not in row]
            merged.append({
                "modelSha256": report["modelSha256"],
                "profile": profile,
                "report": path.name,
                "quality": quality,
                "families": report["scores"]["families"][profile],
                "completed": len(completed),
                "batches": len(rows),
                "within5s": sum(row["elapsedMs"] <= 5000 for row in completed),
                "within20s": sum(row["elapsedMs"] <= 20000 for row in completed),
                "medianMs": statistics.median(elapsed_ms),
                "maxMs": max(elapsed_ms),
                "stagesMedian": medians,
                "readyMs": report["engineReadyMs"],
                "gpuMiBReady": report["gpuMiBReady"],
            })
    return dict(settings=settings, comparison=merged)


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--summarize", nargs="+", type=Path, help="Paired reports, one per model")
    args = cli.parse_args()
    if args.summarize:
        summary = summarize(args.summarize)
        target = ROOT / "comparison.json"
        target.write_text(json.dumps(summary, indent=2) + "\n", encoding="utf-8")
        print(target.name)
    else:
        print(json.dumps(freeze_dev(), indent=2))

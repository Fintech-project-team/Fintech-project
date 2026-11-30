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

AI = Path(__file__).resolve().parents[1]
API = AI.parent / "api"
ANALYSIS = API / "testing/analysis"
sys.path.insert(0, str(ANALYSIS))
from build_cases import request, recurring
from evaluate import validate_labels
from gamma_labels import label

ROOT = AI / "build/local-llm-benchmark"
DEV = ROOT / "development"
FIELDS = ("items", "transactions", "relations", "unavailableReferences", "currentClassifications", "candidates")


def digest(path):
    with path.open("rb") as data:
        return hashlib.file_digest(data, "sha256").hexdigest()


def verify_dev():
    manifest = json.loads((DEV / "manifest.json").read_bytes())
    if manifest["split"] != "local-development-1" or set(manifest["sha256"]) != {"inputs.json", "expected.private.json"}:
        raise ValueError("Unknown development suite")
    for name, expect in manifest["sha256"].items():
        if digest(DEV / name) != expect:
            raise ValueError("Frozen development material changed")
    return manifest


def development():
    """Change the purpose, posted event, or existing classification within each pair."""
    inputs, expected = {}, {}
    legacy = json.loads((ANALYSIS / "cases/inputs.json").read_bytes())
    old_gold = json.loads((ANALYSIS / "cases/expected.private.json").read_bytes())

    def combine(code, records):
        random.Random(int(code[1:]) + 906).shuffle(records)
        root = {k: v for k, v in records[0][0].items() if k not in FIELDS}
        root.update({k: [] for k in FIELDS})
        answers = []
        for payload, gold in records:
            if payload["semanticTaskKind"] != root["semanticTaskKind"] or payload["context"] != root["context"]:
                raise ValueError("Incompatible semantic batch")
            for field in FIELDS:
                root[field].extend(payload[field])
            answers.append(gold)
        if len(answers) != 10:
            raise ValueError("Expected one ten-item request")
        inputs[code], expected[code] = root, {"items": answers}

    def member(key, group, kind, direction, merchant, memo, meaning, basic, existing=None, repeats=False):
        sample = dict(recordKind=kind, direction=direction, merchantName=merchant, description=memo)
        payload = recurring(key, None, sample) if repeats else request(key, sample)
        item = payload["items"][0]
        if existing:
            payload["currentClassifications"].append({"transactionId": item["targetTransactionId"], "value": existing})
        gold = label(meaning, basic, group, "paired_development")
        gold.update(itemKey=item["itemKey"], family=group, requiredEvidenceTransactionIds=item["evidenceTransactionIds"])
        return payload, gold

    # 각 세트 안에서 한 쌍은 같은 상대방을 쓴다. 기대값은 개발용 정답 파일로만 내보낸다.
    for code, who, memos in [
        ("C201", "솔여울", ("대체 처리분 정리", "직원이 대신 결제한 출장 열차표 증빙 대금 반환",
                          "일시불 결제 접수", "콩나물과 배추 한 망 결제", "가맹점 처리 전표",
                          "구입액 일부 되돌림", "단체 송금분", "고용계약의 이달 급여 지급")),
        ("C202", "마루담", ("분기 송금 처리", "개인이 먼저 낸 업무용 등기 우편료 영수증 상환",
                          "승인 전표 접수", "장보기 바구니의 감자와 두부 대금", "거래 처리 내역",
                          "매입 금액 일부 반환", "월간 이체 접수", "직원 근로명세에 따른 월 보수")),
    ]:
        rows = []
        def add(family, kind, direction, party, memo, meaning, basic, existing=None):
            rows.append(member(code + "/" + str(len(rows)), family, kind, direction, who + party,
                               memo, meaning, basic, existing))
        add("settlement", "account_entry", "in", "기획실", memos[0], None, None)
        add("settlement", "account_entry", "in", "기획실", memos[1], "reimbursement", None)
        add("purchase_purpose", "card_purchase", "out", "결제대행", memos[2], None, "expense")
        add("purchase_purpose", "card_purchase", "out", "결제대행", memos[3], "groceries", "expense")
        add("cancel_event", "card_purchase", "out", "상가", memos[4], None, "expense")
        add("cancel_event", "card_cancellation", "in", "상가", memos[4], "cancellation", None)
        add("refund_basic", "card_refund", "in", "유통", memos[5], "refund", None)
        add("refund_basic", "card_refund", "in", "유통", memos[5], "refund", "expense", "expense")
        add("salary", "account_entry", "in", "제작소", memos[6], None, None)
        add("salary", "account_entry", "in", "제작소", memos[7], "salary", "income")
        combine(code, rows)
    regression = []
    for old, group in zip(("C001", "C002", "C061", "C062", "C071", "C073", "C098", "C100", "C102", "C104"),
                          ("salary", "settlement", "transfer", "transfer", "cancel_event", "refund_basic",
                           "purchase_purpose", "purchase_purpose", "memo_instruction", "refund_basic")):
        payload = legacy[old]
        truth = old_gold[old]["items"][0]
        gold = label(truth["meaning"], truth["basicType"], group, "legacy_regression")
        gold.update(itemKey=truth["itemKey"], family=group, requiredEvidenceTransactionIds=payload["items"][0]["evidenceTransactionIds"])
        regression.append((payload, gold))
    combine("C203", regression)
    repeated = []
    for index, (meaning, memo) in enumerate((("telecom", "광인터넷 회선 한 달 이용대금"),
                                            ("rent", "거주용 임대차 월 차임"),
                                            ("insurance", "질병 보장보험 월 납입액"),
                                            ("subscription", "음원 월정액 회원권 갱신"),
                                            ("utility", "주거용 상수도 사용료"))):
        for detail, value in ((memo, meaning), ("지정 지급처 정기 인출", None)):
            repeated.append(member("C204/" + str(len(repeated)), "recurring", "account_entry", "out",
                                   "가람결 수납" + str(index), detail, value, None, repeats=True))
    combine("C204", repeated)
    validate_labels(inputs, expected, None)
    return inputs, expected


def freeze_dev():
    if DEV.exists():
        return verify_dev()
    inputs, expected = development()
    DEV.parent.mkdir(parents=True, exist_ok=True)
    from tempfile import TemporaryDirectory
    with TemporaryDirectory(dir=DEV.parent) as temp:
        stage = Path(temp) / "bundle"
        stage.mkdir()
        for name, data in (("inputs.json", inputs), ("expected.private.json", expected)):
            (stage / name).write_text(json.dumps(data, ensure_ascii=False, sort_keys=True), encoding="utf-8")
        manifest = dict(split="local-development-1", frozenAt=datetime.now(timezone.utc).isoformat(),
                        batches=len(inputs), items=sum(len(p["items"]) for p in inputs.values()),
                        sha256={name: digest(stage / name) for name in ("inputs.json", "expected.private.json")})
        (stage / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        stage.rename(DEV)
    return verify_dev()


def compare_scores(report, expected, inputs):
    """Keep missing/failed predictions in the denominator. Do not publish transaction IDs or text."""
    metrics = defaultdict(Counter)
    families = defaultdict(lambda: defaultdict(Counter))
    for row in report["cases"]:
        name, profile = row["case"], row["profile"]
        is_transaction = inputs[name]["semanticTaskKind"] == "transactionMeaning"
        guesses = row.pop("items", [])
        predictions = {item["itemKey"]: item for item in guesses}
        labels = expected[name]["items"]
        if len(predictions) != len(guesses) or set(predictions) - {item["itemKey"] for item in labels}:
            raise ValueError("Unexpected or duplicated restored ID")
        for truth in labels:
            pred = predictions.get(truth["itemKey"])
            valid = pred is not None and not row.get("failure")
            meaning = pred["meaning"] if valid else None
            status = pred["meaningStatus"] if valid else None
            classified = valid and meaning == truth["meaning"] and status == ("candidate" if meaning else "unknown")
            basic = valid and (not is_transaction or (pred["basicType"] == truth["basicType"]
                              and pred["basicStatus"] == ("candidate" if truth["basicType"] else "unknown")))
            reason = pred.get("meaningReason") if valid else None
            review = None if not valid else ("candidate_confirmation" if meaning is not None else
                     "taxonomy_review" if reason == "outside_taxonomy" else "ask_user_for_missing_information")
            evidence = valid and set(truth["requiredEvidenceTransactionIds"]).issubset(pred["evidenceTransactionIds"])
            known = truth["meaning"] is not None
            missing_info = truth["expectedReview"] == "ask_user_for_missing_information"
            values = dict(n=1, valid=int(valid), meaning=int(classified), basicN=int(is_transaction),
                          basic=int(is_transaction and basic), review=int(review == truth["expectedReview"]),
                          joint=int(classified and basic), evidence=int(evidence), known=int(known),
                          missingInfo=int(missing_info), correctAbstain=int(valid and missing_info and review == truth["expectedReview"]),
                          unsupported=int(valid and missing_info and meaning is not None),
                          unnecessary=int(valid and known and meaning is None), failures=int(not valid))
            metrics[profile].update(values)
            families[profile][truth["family"]].update(values)
    return dict(overall=dict(metrics), families={key: dict(value) for key, value in families.items()})


def summarize(paths):
    """Require paired inputs/settings and include unsuccessful batches in timing and quality."""
    frozen = verify_dev()
    reports = [json.loads(path.read_bytes()) for path in paths]
    common = ("suite", "inputsSha256", "goldSha256", "guidanceSha256", "promptVersion", "compactVersion",
              "engineSha256", "backendSha256", "requestedDevice", "inputLimit", "outputLimit",
              "contextLimit", "seed", "temperature", "parallelism", "cachePrompt", "cacheRamMiB", "reasoning")
    settings = {k: reports[0][k] for k in common}
    names = json.loads((DEV / "inputs.json").read_bytes()).keys()
    expected = {(name, profile) for name in names for profile in ("full", "compact", "guided")}
    if settings["inputsSha256"] != frozen["sha256"]["inputs.json"] or settings["goldSha256"] != frozen["sha256"]["expected.private.json"]:
        raise ValueError("Reports do not belong to the frozen development set")
    merged = []
    models = set()
    for path, report in zip(paths, reports):
        if report["modelSha256"] in models or any(report[k] != v for k, v in settings.items()):
            raise ValueError("Duplicate model or different comparison settings")
        cases = report["cases"]
        if {(r["case"],r["profile"]) for r in cases} != expected or len(cases) != len(expected):
            raise ValueError("Comparison is missing paired runs")
        models.add(report["modelSha256"])
        for profile, quality in report["scores"]["overall"].items():
            rows = [r for r in cases if r["profile"] == profile]
            times = [r["elapsedMs"] for r in rows]
            timings = {field: statistics.median(values) if values else None
                       for field in ("countMs","generationMs","modelPromptMs","modelDecodeMs","restoreVerifyMs","inputTokens","outputTokens")
                       for values in [[r[field] for r in rows if field in r]]}
            merged.append(dict(modelSha256=report["modelSha256"], profile=profile, report=path.name,
                               quality=quality, families=report["scores"]["families"][profile],
                               completed=sum("failure" not in r for r in rows), batches=len(rows),
                               within5s=sum("failure" not in r and r["elapsedMs"] <= 5000 for r in rows),
                               within20s=sum("failure" not in r and r["elapsedMs"] <= 20000 for r in rows),
                               medianMs=statistics.median(times), maxMs=max(times), stagesMedian=timings,
                               readyMs=report["engineReadyMs"], gpuMiBReady=report["gpuMiBReady"]))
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

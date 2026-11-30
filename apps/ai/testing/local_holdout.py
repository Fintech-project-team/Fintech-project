"""Seal independent synthetic wording for two annual cohorts and a continuous cohort."""

import argparse
from collections import Counter
import copy
from datetime import datetime, timezone
import json
from pathlib import Path
import random
import shutil
import sys
from tempfile import TemporaryDirectory
import unicodedata

from local_comparison import API, DEV, ROOT, digest, verify_dev

sys.path.insert(0, str(API))
from testing.scenarios.gamma_fresh import build
from testing.analysis.gamma_evaluation import FILES, category, requests, verify_bundle
from testing.analysis.gamma_labels import label
from testing.analysis.evaluate import validate_labels
from validate import validate_snapshot

SETS = (("annual-a", 202611301), ("annual-b", 202611302), ("continuous", 202611303))
CONFIRMATIONS = ("annual-a", "annual-b", "fresh-v1", "fresh-v2")


def norm(value):
    return "".join(c for c in unicodedata.normalize("NFKC", value).casefold() if c.isalnum()) if value else ""


def lexical_key(row, truth):
    condition, difficulty = truth["condition"], truth["difficulty"]
    if condition in {"return_denied", "cancel_question", "card_instruction", "embedded_instruction",
                     "relation_over_memo", "unlisted_work", "unlisted_service", "combined_services",
                     "contradictory_purpose", "mixed_basket"}:
        return condition
    if difficulty == "verified_relation":
        return "pair_memo"
    if truth["meaning"] is not None:
        return truth["meaning"]
    if condition.startswith("monthly_new_") or condition == "direct_debit_unknown":
        return "unexplained_debit"
    return "unexplained_purchase" if row["recordKind"] == "card_purchase" else "unexplained_wire"


def public_texts(rows):
    return ({norm(row.get("description")) for row in rows} - {""},
            {norm(row.get("merchantName")) for row in rows} - {""})


def seal(lexicon):
    dev = verify_dev()
    destination = ROOT / "sealed"
    if destination.exists():
        release = json.loads((destination / "release.json").read_bytes())
        if digest(lexicon) != release["lexiconSha256"] or release["developmentSha256"] != dev["sha256"]:
            raise ValueError("Already frozen with different material")
        for name, _ in SETS:
            manifest = verify_bundle(destination / name)
            if manifest["sha256"] != release["sets"][name]["sha256"]:
                raise ValueError("Frozen set no longer matches release")
        return release
    wordings = {}
    for line in lexicon.read_text(encoding="utf-8-sig").splitlines():
        if not line.strip():
            continue
        code, *texts = line.split("|")
        if code in wordings or len(texts) != len(SETS) or any(not t.strip() for t in texts):
            raise ValueError("Invalid private lexicon")
        wordings[code] = texts
    old = json.loads((API / "testing/analysis/cases/inputs.json").read_bytes())
    development = json.loads((DEV / "inputs.json").read_bytes())
    seen_memos, seen_names = public_texts([r for p in [*old.values(), *development.values()] for r in p["transactions"]])
    seen_ids = {r["transactionId"] for p in [*old.values(), *development.values()] for r in p["transactions"]}
    release = dict(lexiconSha256=digest(lexicon), developmentSha256=dev["sha256"],
                   frozenAt=datetime.now(timezone.utc).isoformat(), sets={})
    with TemporaryDirectory(dir=ROOT) as scratch:
        stage = Path(scratch) / "sealed"
        stage.mkdir()
        for index, (name, seed) in enumerate(SETS):
            source, gold = build("holdout", seed, 2)
            rows = source["transactions"]
            names = sorted({r["merchantName"] for r in rows if r["merchantName"]})
            rng = random.Random(seed)
            rng.shuffle(names)
            named = {old_name: wordings["party"][index] + str(n + 1) for n, old_name in enumerate(names)}
            for n, row in enumerate(rows):
                truth = gold["transactions"][row["transactionId"]]
                key = lexical_key(row, truth)
                row["description"] = wordings[key][index]
                if key in {"unexplained_purchase", "unexplained_wire"} and n % 9 == 0:
                    row["description"] = None
                row["merchantName"] = named.get(row["merchantName"])
            validate_snapshot(source)
            memos, merchants = public_texts(rows)
            ids = {r["transactionId"] for r in rows}
            if memos & seen_memos or merchants & seen_names or ids & seen_ids:
                raise ValueError("Development/calibration or other holdout overlaps normalized wording, party or ID")
            seen_memos.update(memos)
            seen_names.update(merchants)
            seen_ids.update(ids)
            all_cases = requests(source, batch_size=10)
            repeated = {tuple(sorted(r["transactionIds"])): r for r in gold["recurring"]}
            if sum(len(p["input"]["items"]) for p in all_cases if p["input"]["semanticTaskKind"] == "recurringMeaning") != 10:
                raise ValueError("Unexpected recurring candidate count")
            cases = all_cases
            if name == "continuous":
                windows = [p for p in all_cases if p["input"]["semanticTaskKind"] == "transactionMeaning"
                           and len(p["input"]["items"]) == 10]
                selected = sorted(rng.sample(range(len(windows)), 100))
                cases = [windows[n] for n in selected] + [p for p in all_cases if p["input"]["semanticTaskKind"] == "recurringMeaning"]
                for num, p in enumerate(cases, 1):
                    p.update(name=f"B{num:04}", triggerKind="B")
            expected = {}
            for case in cases:
                items = []
                for item in case["input"]["items"]:
                    refs = item["evidenceTransactionIds"]
                    if item["targetTransactionId"]:
                        truth = copy.copy(gold["transactions"][item["targetTransactionId"]])
                        truth["category"] = category(truth)
                    else:
                        ref = repeated[tuple(sorted(refs))]
                        truth = label(ref["meaning"], None, ref["condition"],
                                      "recurring_clear" if ref["meaning"] else "recurring_ambiguous")
                        truth["category"] = "recurring_candidates"
                    truth.update(itemKey=item["itemKey"], targetTransactionId=item["targetTransactionId"],
                                 requiredEvidenceTransactionIds=refs, split="synthetic_holdout")
                    items.append(truth)
                expected[case["name"]] = {"items": items}
            validate_labels({p["name"]: p["input"] for p in cases}, expected, None)
            directory = stage / name
            directory.mkdir()
            for filename, value in zip(FILES, (source, cases, expected)):
                (directory / filename).write_text(json.dumps(value, ensure_ascii=False, sort_keys=True), encoding="utf-8")
            counts = Counter(i["expectedReview"] for group in expected.values() for i in group["items"])
            manifest = dict(version="gamma-evaluation-1", generator="local-wording-1", split="holdout",
                            independentHoldout=True, seed=seed, modelCalls=0, transactions=len(rows),
                            batches=len(cases), analysisItems=sum(counts.values()), recurringCandidates=len(repeated),
                            distinctMemos=len(memos), distinctMerchants=len(merchants), expectedReviews=dict(counts),
                            frozenAt=release["frozenAt"], sha256={k: digest(directory / k) for k in FILES},
                            limits="Shared synthetic calendar and taxonomy. Disjoint IDs, non-empty wording and merchants across the three sets and local development suite.")
            (directory / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
            release["sets"][name] = verify_bundle(directory)
        (stage / "release.json").write_text(json.dumps(release, indent=2), encoding="utf-8")
        stage.rename(destination)
    return release


def continuous_confirmation(parent_name):
    """2026-11-30: freeze a second EX-B cohort from a disjoint annual release before inference."""
    if parent_name not in CONFIRMATIONS:
        raise ValueError("Unknown sealed parent")
    sealed = ROOT / "sealed"
    if parent_name.startswith("fresh-v"):
        from testing.scenarios.gamma_fresh import freeze
        variant = int(parent_name[-1])
        parent = ROOT / parent_name
        with TemporaryDirectory(dir=ROOT) as scratch:
            generated = Path(scratch) / parent_name
            reproduced = freeze(generated, "holdout", 202611310 + variant, variant, 10)
            if not parent.exists():
                generated.rename(parent)
            pinned = verify_bundle(parent)
            if pinned["sha256"] != reproduced["sha256"]:
                raise ValueError("Fresh annual files differ from the predeclared generator")
        tx = json.loads((parent / "source.json").read_bytes())["transactions"]
        texts, merchants = public_texts(tx)
        ids = {t["transactionId"] for t in tx}
        for name, _ in SETS:
            other = json.loads((sealed / name / "source.json").read_bytes())["transactions"]
            old_texts, old_names = public_texts(other)
            if texts & old_texts or merchants & old_names or ids & {t["transactionId"] for t in other}:
                raise ValueError("Frozen local benchmark overlap")
        pinned = dict(pinned, distinctMemos=len(texts), distinctMerchants=len(merchants))
    else:
        parent = sealed / parent_name
        pinned = json.loads((sealed / "release.json").read_bytes())["sets"][parent_name]
        if verify_bundle(parent) != pinned:
            raise ValueError("Changed annual freeze")
    destination = ROOT / ("continuous-" + parent_name)
    cases = json.loads((parent / "inputs.json").read_bytes())
    transactions = [r for r in cases if len(r["input"]["items"]) == 10
                    and r["input"]["semanticTaskKind"] == "transactionMeaning"]
    repeated = [r for r in cases if r["input"]["semanticTaskKind"] == "recurringMeaning"]
    if len(repeated) != 1 or len(repeated[0]["input"]["items"]) != 10:
        raise ValueError("Unexpected number of repeated items")
    selector = random.Random(pinned["seed"])
    selected = [transactions[n] for n in sorted(selector.sample(range(len(transactions)), 100))] + repeated
    # Select solely by frozen position and task. Copy the pre-existing answers after selection.
    keys = {row["name"] for row in selected}
    answers = json.loads((parent / "expected.private.json").read_bytes())
    answers = {k: v for k, v in answers.items() if k in keys}
    for row in selected:
        row["triggerKind"] = "B"
    with TemporaryDirectory(dir=ROOT) as scratch:
        stage = Path(scratch) / destination.name
        stage.mkdir()
        shutil.copyfile(parent / "source.json", stage / "source.json")
        for name, value in (("inputs.json", selected), ("expected.private.json", answers)):
            (stage / name).write_text(json.dumps(value, ensure_ascii=False, sort_keys=True), encoding="utf-8")
        reviews = Counter(item["expectedReview"] for value in answers.values() for item in value["items"])
        manifest = dict(pinned, batches=len(selected), analysisItems=sum(reviews.values()),
                        parentSha256=pinned["sha256"], expectedReviews=dict(reviews),
                        sha256={k: digest(stage / k) for k in FILES})
        (stage / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        if destination.exists():
            if verify_bundle(destination) != manifest:
                raise ValueError("Previously frozen selection differs")
        else:
            stage.rename(destination)
    return manifest


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    inputs = cli.add_mutually_exclusive_group(required=True)
    inputs.add_argument("--private-wording", type=Path)
    inputs.add_argument("--continuous-from", choices=CONFIRMATIONS)
    args = cli.parse_args()
    result = (seal(args.private_wording) if args.private_wording
              else {"sets": {args.continuous_from: continuous_confirmation(args.continuous_from)}})
    print(json.dumps({k: [v["analysisItems"], v["batches"], v["sha256"]["expected.private.json"]]
                      for k, v in result["sets"].items()}, indent=2))

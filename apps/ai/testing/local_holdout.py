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
    if not value:
        return ""
    normalized = unicodedata.normalize("NFKC", value).casefold()
    return "".join(char for char in normalized if char.isalnum())


def lexical_key(row, truth):
    condition, difficulty = truth["condition"], truth["difficulty"]
    if condition in {
        "return_denied", "cancel_question", "card_instruction", "embedded_instruction",
        "relation_over_memo", "unlisted_work", "unlisted_service", "combined_services",
        "contradictory_purpose", "mixed_basket",
    }:
        return condition
    if difficulty == "verified_relation":
        return "pair_memo"
    if truth["meaning"] is not None:
        return truth["meaning"]
    if condition.startswith("monthly_new_") or condition == "direct_debit_unknown":
        return "unexplained_debit"
    if row["recordKind"] == "card_purchase":
        return "unexplained_purchase"
    return "unexplained_wire"


def public_texts(rows):
    memos = {norm(row.get("description")) for row in rows} - {""}
    merchants = {norm(row.get("merchantName")) for row in rows} - {""}
    return memos, merchants


def _apply_wording(transactions, labels, wordings, cohort_index, shuffled_merchants):
    """Replace descriptions and merchant names in place using this cohort's vocabulary."""
    replacement_names = {
        merchant: wordings["party"][cohort_index] + str(index)
        for index, merchant in enumerate(shuffled_merchants, start=1)
    }
    for index, transaction in enumerate(transactions):
        truth = labels[transaction["transactionId"]]
        wording_key = lexical_key(transaction, truth)
        transaction["description"] = wordings[wording_key][cohort_index]
        if wording_key in {"unexplained_purchase", "unexplained_wire"} and index % 9 == 0:
            transaction["description"] = None
        transaction["merchantName"] = replacement_names.get(transaction["merchantName"])


def _expected_answers(cases, gold, recurring_by_evidence):
    """Attach pre-existing answers only after the requests have been selected."""
    expected = {}
    for case in cases:
        answers = []
        for item in case["input"]["items"]:
            evidence_ids = item["evidenceTransactionIds"]
            transaction_id = item["targetTransactionId"]
            if transaction_id:
                answer = copy.copy(gold["transactions"][transaction_id])
                answer["category"] = category(answer)
            else:
                recurring = recurring_by_evidence[tuple(sorted(evidence_ids))]
                meaning = recurring["meaning"]
                answer = label(
                    meaning, None, recurring["condition"],
                    "recurring_clear" if meaning else "recurring_ambiguous",
                )
                answer["category"] = "recurring_candidates"
            answer.update(
                itemKey=item["itemKey"],
                targetTransactionId=transaction_id,
                requiredEvidenceTransactionIds=evidence_ids,
                split="synthetic_holdout",
            )
            answers.append(answer)
        expected[case["name"]] = {"items": answers}
    return expected


def seal(lexicon):
    """Freeze all three cohorts together, or verify an existing release before reuse."""
    dev = verify_dev()
    destination = ROOT / "sealed"
    if destination.exists():
        release = json.loads((destination / "release.json").read_bytes())
        if (
            digest(lexicon) != release["lexiconSha256"]
            or release["developmentSha256"] != dev["sha256"]
        ):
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
        if code in wordings or len(texts) != len(SETS) or any(not text.strip() for text in texts):
            raise ValueError("Invalid private lexicon")
        wordings[code] = texts
    calibration = json.loads((API / "testing/analysis/cases/inputs.json").read_bytes())
    development = json.loads((DEV / "inputs.json").read_bytes())
    baseline_transactions = [
        transaction
        for payload in [*calibration.values(), *development.values()]
        for transaction in payload["transactions"]
    ]
    seen_memos, seen_names = public_texts(baseline_transactions)
    seen_ids = {row["transactionId"] for row in baseline_transactions}
    release = {
        "lexiconSha256": digest(lexicon),
        "developmentSha256": dev["sha256"],
        "frozenAt": datetime.now(timezone.utc).isoformat(),
        "sets": {},
    }

    with TemporaryDirectory(dir=ROOT) as scratch:
        stage = Path(scratch) / "sealed"
        stage.mkdir()
        for index, (name, seed) in enumerate(SETS):
            source, gold = build("holdout", seed, 2)
            rows = source["transactions"]
            # Sort first so a seed assigns the same merchant names across processes.
            merchants = sorted({row["merchantName"] for row in rows if row["merchantName"]})
            rng = random.Random(seed)
            rng.shuffle(merchants)
            _apply_wording(rows, gold["transactions"], wordings, index, merchants)
            validate_snapshot(source)
            memos, merchants = public_texts(rows)
            ids = {row["transactionId"] for row in rows}
            if memos & seen_memos or merchants & seen_names or ids & seen_ids:
                raise ValueError(
                    "Development/calibration or other holdout overlaps normalized wording, party or ID"
                )
            seen_memos.update(memos)
            seen_names.update(merchants)
            seen_ids.update(ids)
            all_cases = requests(source, batch_size=10)
            recurring_by_evidence = {
                tuple(sorted(entry["transactionIds"])): entry for entry in gold["recurring"]
            }
            recurring_cases = [
                case for case in all_cases if case["input"]["semanticTaskKind"] == "recurringMeaning"
            ]
            if sum(len(case["input"]["items"]) for case in recurring_cases) != 10:
                raise ValueError("Unexpected recurring candidate count")

            cases = all_cases
            if name == "continuous":
                windows = [
                    case for case in all_cases
                    if case["input"]["semanticTaskKind"] == "transactionMeaning"
                    and len(case["input"]["items"]) == 10
                ]
                # Continue the same RNG after shuffling merchant names.
                positions = sorted(rng.sample(range(len(windows)), 100))
                cases = [windows[position] for position in positions] + recurring_cases
                for number, case in enumerate(cases, start=1):
                    case.update(name=f"B{number:04}", triggerKind="B")

            expected = _expected_answers(cases, gold, recurring_by_evidence)
            validate_labels({case["name"]: case["input"] for case in cases}, expected, None)
            directory = stage / name
            directory.mkdir()
            for filename, contents in zip(FILES, (source, cases, expected)):
                (directory / filename).write_text(
                    json.dumps(contents, ensure_ascii=False, sort_keys=True), encoding="utf-8"
                )
            review_counts = Counter(
                item["expectedReview"] for group in expected.values() for item in group["items"]
            )
            manifest = {
                "version": "gamma-evaluation-1",
                "generator": "local-wording-1",
                "split": "holdout",
                "independentHoldout": True,
                "seed": seed,
                "modelCalls": 0,
                "transactions": len(rows),
                "batches": len(cases),
                "analysisItems": sum(review_counts.values()),
                "recurringCandidates": len(recurring_by_evidence),
                "distinctMemos": len(memos),
                "distinctMerchants": len(merchants),
                "expectedReviews": dict(review_counts),
                "frozenAt": release["frozenAt"],
                "sha256": {filename: digest(directory / filename) for filename in FILES},
                "limits": (
                    "Shared synthetic calendar and taxonomy. Disjoint IDs, non-empty wording and "
                    "merchants across the three sets and local development suite."
                ),
            }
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
        transactions = json.loads((parent / "source.json").read_bytes())["transactions"]
        texts, merchants = public_texts(transactions)
        ids = {row["transactionId"] for row in transactions}
        for name, _ in SETS:
            other = json.loads((sealed / name / "source.json").read_bytes())["transactions"]
            old_texts, old_names = public_texts(other)
            if (
                texts & old_texts
                or merchants & old_names
                or ids & {row["transactionId"] for row in other}
            ):
                raise ValueError("Frozen local benchmark overlap")
        pinned = dict(pinned, distinctMemos=len(texts), distinctMerchants=len(merchants))
    else:
        parent = sealed / parent_name
        pinned = json.loads((sealed / "release.json").read_bytes())["sets"][parent_name]
        if verify_bundle(parent) != pinned:
            raise ValueError("Changed annual freeze")

    destination = ROOT / ("continuous-" + parent_name)
    cases = json.loads((parent / "inputs.json").read_bytes())
    transaction_cases = [
        case for case in cases
        if len(case["input"]["items"]) == 10
        and case["input"]["semanticTaskKind"] == "transactionMeaning"
    ]
    recurring_cases = [
        case for case in cases if case["input"]["semanticTaskKind"] == "recurringMeaning"
    ]
    if len(recurring_cases) != 1 or len(recurring_cases[0]["input"]["items"]) != 10:
        raise ValueError("Unexpected number of repeated items")
    selector = random.Random(pinned["seed"])
    positions = sorted(selector.sample(range(len(transaction_cases)), 100))
    selected = [transaction_cases[position] for position in positions] + recurring_cases

    # Choose by frozen position and task first, then copy only the corresponding answers.
    selected_names = {case["name"] for case in selected}
    parent_answers = json.loads((parent / "expected.private.json").read_bytes())
    answers = {name: group for name, group in parent_answers.items() if name in selected_names}
    for case in selected:
        case["triggerKind"] = "B"

    with TemporaryDirectory(dir=ROOT) as scratch:
        stage = Path(scratch) / destination.name
        stage.mkdir()
        shutil.copyfile(parent / "source.json", stage / "source.json")
        for name, value in (("inputs.json", selected), ("expected.private.json", answers)):
            (stage / name).write_text(
                json.dumps(value, ensure_ascii=False, sort_keys=True), encoding="utf-8"
            )
        reviews = Counter(
            item["expectedReview"] for group in answers.values() for item in group["items"]
        )
        manifest = dict(
            pinned,
            batches=len(selected),
            analysisItems=sum(reviews.values()),
            parentSha256=pinned["sha256"],
            expectedReviews=dict(reviews),
            sha256={filename: digest(stage / filename) for filename in FILES},
        )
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
    if args.private_wording:
        result = seal(args.private_wording)
    else:
        result = {"sets": {args.continuous_from: continuous_confirmation(args.continuous_from)}}
    summary = {
        name: [manifest["analysisItems"], manifest["batches"], manifest["sha256"]["expected.private.json"]]
        for name, manifest in result["sets"].items()
    }
    print(json.dumps(summary, indent=2))

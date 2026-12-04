"""Run a synthetic PAYSE smoke test with the installed llama.cpp server and GGUF."""

import argparse
from contextlib import contextmanager
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time
from urllib.error import URLError
from urllib.request import build_opener, ProxyHandler, Request

AI = Path(__file__).resolve().parents[1]
API = AI.parent / "api"
GOLD = API / "testing/analysis/cases/expected.private.json"
INPUTS = GOLD.with_name("inputs.json")
HIDDEN = getattr(subprocess, "CREATE_NO_WINDOW", 0)
SEPARATE_SLOTS = 10
BENCHMARK_PROFILES = ("full", "compact", "guided")
SUPPORTED_PROFILES = {*BENCHMARK_PROFILES, "bound", "full-guided", "separate"}


def file_digest(path):
    with path.open("rb") as data:
        return hashlib.file_digest(data, "sha256").hexdigest()


def gpu_memory():
    executable = shutil.which("nvidia-smi")
    if not executable:
        return None
    try:
        result = subprocess.run(
            [executable, "--query-gpu=name,memory.used,memory.total", "--format=csv,noheader,nounits"],
            check=True,
            capture_output=True,
            text=True,
            timeout=4,
            creationflags=HIDDEN,
        )
        return result.stdout.strip().splitlines()
    except (subprocess.SubprocessError, OSError):
        return None


def wait_ready(process, port, key, alias):
    opener = build_opener(ProxyHandler({}))
    request = Request(
        f"http://127.0.0.1:{port}/v1/models", headers={"Authorization": f"Bearer {key}"}
    )
    deadline = time.monotonic() + 120
    while process.poll() is None and time.monotonic() < deadline:
        try:
            with opener.open(request, timeout=2) as response:
                models = json.load(response)["data"]
            if not any(model.get("id") == alias for model in models):
                raise RuntimeError("Temporary endpoint did not identify the selected model")
            # Listing can be available while the inference engine is still warming up.
            with opener.open(f"http://127.0.0.1:{port}/health", timeout=2) as response:
                if json.load(response).get("status") == "ok":
                    return
        except (URLError, TimeoutError, ConnectionError):
            pass
        time.sleep(0.25)
    raise RuntimeError(f"Local model did not become ready (process exit {process.poll()})")


def score(result, expected):
    """Compare restored keys to separate gold; consume item keys and add matches in place."""
    for row in result["cases"]:
        answers = {item["itemKey"]: item for item in expected[row["case"]]["items"]}
        predictions = row.get("items", [])
        returned_keys = [item.pop("itemKey") for item in predictions]
        row["matched"] = len(returned_keys) == len(answers) and set(returned_keys) == answers.keys()

        for item_key, prediction in zip(returned_keys, predictions):
            expected_item = answers.get(item_key)
            if expected_item is None:
                row["matched"] = False
                continue
            for field, status_field in (("meaning", "meaningStatus"), ("basicType", "basicStatus")):
                if field == "basicType" and field not in prediction:
                    continue  # Recurring candidates do not have a basic classification.
                expected_value = expected_item[field]
                agrees = (
                    prediction[field] == expected_value
                    and prediction[status_field] == ("unknown" if expected_value is None else "candidate")
                )
                if field == "meaning" and expected_item.get("coverageGap", False):
                    agrees = False
                prediction[field + "Match"] = agrees
                row["matched"] &= agrees
    return all(row["matched"] for row in result["cases"])


def _context_tokens(slots):
    """Return the token limit used by both the launch command and the benchmark report."""
    return 4096 * slots if slots > 1 else 16384


@contextmanager
def local_engine(server, model, backend_lib, device, benchmark, *, ngram=False, slots=1, model_alias=None):
    """Start one authenticated loopback engine and release only the process we own."""
    if slots not in (1, 5, 10):
        raise ValueError("Unsupported local sequence count")
    with tempfile.TemporaryDirectory(prefix="payse-local-ai-") as private_dir:
        scratch = Path(private_dir)
        key = secrets.token_hex(32)
        keyfile = scratch / "bearer"
        keyfile.touch(mode=0o600)
        keyfile.write_text(key, encoding="ascii")
        alias = model_alias or "payse-smoke-" + secrets.token_hex(8)
        with socket.socket() as reserved:
            reserved.bind(("127.0.0.1", 0))
            port = reserved.getsockname()[1]
        native_env = os.environ.copy()
        if backend_lib:
            lib = backend_lib.resolve()
            native_env["GGML_BACKEND_PATH"] = str(lib)
            native_env["PATH"] = os.pathsep.join(
                [str(lib.parent), str(server.resolve().parent), native_env["PATH"]]
            )
        command = [
            str(server.resolve()),
            "--model", str(model.resolve()),
            "--alias", alias,
            "--host", "127.0.0.1",
            "--port", str(port),
            "--api-key-file", str(keyfile),
            "--ctx-size", str(_context_tokens(slots)),
            "--parallel", str(slots),
            "--threads", "4",
            "--offline", "--no-webui", "--no-slots", "--no-mmproj", "--no-context-shift", "--log-disable",
        ]
        if benchmark:
            command.extend([
                "--cache-ram", "0",
                "--reasoning", "off",
                "--chat-template-kwargs", '{"enable_thinking":false}',
            ])
        if device:
            command.extend(["--device", device, "--gpu-layers", "0" if device == "none" else "all"])
        if ngram:
            command.extend([
                "--spec-type", "ngram-simple",
                "--spec-ngram-simple-size-n", "6",
                "--spec-ngram-simple-size-m", "12",
                "--spec-ngram-simple-min-hits", "1",
            ])

        gpu_before = gpu_memory()
        start = time.monotonic()
        process = subprocess.Popen(
            command,
            env=native_env,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            creationflags=HIDDEN,
        )
        try:
            wait_ready(process, port, key, alias)
            ready_ms = round((time.monotonic() - start) * 1000)
            gpu_ready = gpu_memory()
            yield scratch, port, key, ready_ms, gpu_before, gpu_ready
        finally:
            if process.poll() is None:
                process.terminate()
                try:
                    process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    process.kill()
                    process.wait()


def _requested_runs(cli, args, inputs, *, benchmark):
    default_profiles = BENCHMARK_PROFILES if benchmark else ("full",)
    profiles = args.profiles.split(",") if args.profiles else list(default_profiles)
    if (
        len(set(profiles)) != len(profiles)
        or set(profiles) - SUPPORTED_PROFILES
        or ("separate" in profiles and len(profiles) != 1)
        or (not benchmark and profiles != ["full"])
    ):
        cli.error("Invalid profiles for this synthetic suite")

    if args.cases:
        cases = args.cases.split(",")
    elif benchmark:
        cases = list(inputs)
    else:
        cases = ["C001", "C002", "C105"]
    if len(set(cases)) != len(cases) or any(
        not re.fullmatch(r"C[0-9]{3}", case) or case not in inputs for case in cases
    ):
        cli.error("Use distinct synthetic case IDs from the repository fixtures")
    return cases, profiles


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--server", required=True, type=Path, help="Installed llama-server executable")
    cli.add_argument("--model", required=True, type=Path, help="Installed local GGUF")
    cli.add_argument("--backend-lib", type=Path, help="Optional installed GGML backend library")
    cli.add_argument("--device", help="Device from llama-server --list-devices, e.g. CUDA0")
    cli.add_argument("--suite", choices=("smoke", "development"), default="smoke")
    cli.add_argument(
        "--profiles", help="Ordered full,compact,guided conditions, or a follow-up bound or full-guided trial"
    )
    cli.add_argument("--cases", help="Synthetic calibration case IDs, comma-separated")
    args = cli.parse_args()
    paths = [args.server, args.model] + ([args.backend_lib] if args.backend_lib else [])
    if not all(path.is_file() for path in paths):
        cli.error("A local executable, model or backend file does not exist")

    benchmark = args.suite == "development"
    inputs_path, gold_path = INPUTS, GOLD
    if benchmark:
        from local_comparison import DEV, compare_scores, verify_dev

        verify_dev()
        inputs_path, gold_path = DEV / "inputs.json", DEV / "expected.private.json"
    inputs = json.loads(inputs_path.read_bytes())
    cases, profiles = _requested_runs(cli, args, inputs, benchmark=benchmark)

    model_digest = file_digest(args.model)
    engine_digest = file_digest(args.server)
    gold_digest = file_digest(gold_path)
    input_digest = file_digest(inputs_path)
    rules = AI / "testing/local-boundaries.md"
    rules_digest = file_digest(rules)
    wrapper = API / ("gradlew.bat" if os.name == "nt" else "gradlew")
    slots = SEPARATE_SLOTS if "separate" in profiles else 1
    with local_engine(
        args.server, args.model, args.backend_lib, args.device, benchmark, slots=slots,
        model_alias="payse-local-smoke" if "separate" in profiles else None,
    ) as engine:
        scratch, port, key, ready_ms, gpu_before, gpu_ready = engine
        result_path = scratch / "decisions.json"
        env = dict(
            os.environ,
            PAYSE_SMOKE_PORT=str(port),
            PAYSE_SMOKE_KEY=key,
            PAYSE_SMOKE_CASES=",".join(cases),
            PAYSE_SMOKE_RESULT=str(result_path),
            PAYSE_SMOKE_PROFILES=",".join(profiles),
            PAYSE_SMOKE_SUITE=args.suite,
        )
        subprocess.run(
            [
                str(wrapper), "--offline", "--no-daemon", "--max-workers=1",
                "-Dorg.gradle.jvmargs=-Xmx384m", ":ai:localLlmSmoke",
            ],
            cwd=API,
            env=env,
            check=True,
        )
        result = json.loads(result_path.read_bytes())

        # Java rotates the first profile by case position to balance execution order.
        expected_runs = []
        for case_index, case in enumerate(cases):
            for offset in range(len(profiles)):
                profile = profiles[(case_index + offset) % len(profiles)]
                expected_runs.append((case, profile))
        actual_runs = [(row["case"], row["profile"]) for row in result["cases"]]
        if actual_runs != expected_runs:
            raise RuntimeError("Returned cases or profiles differ from the frozen order")
        if (
            file_digest(gold_path) != gold_digest
            or file_digest(inputs_path) != input_digest
            or file_digest(rules) != rules_digest
        ):
            raise RuntimeError("Evaluation inputs or frozen answers changed during inference")
        expected = json.loads(gold_path.read_bytes())
        if benchmark:
            verify_dev()
            result["scores"] = compare_scores(result, expected, inputs)
            # Mismatches are benchmark results. In a smoke test they fail the example.
            matched = True
        else:
            matched = score(result, expected)

    result.update(
        suite=args.suite,
        modelSha256=model_digest,
        engineSha256=engine_digest,
        backendSha256=file_digest(args.backend_lib) if args.backend_lib else None,
        requestedDevice=args.device,
        inputsSha256=input_digest,
        goldSha256=gold_digest,
        engineReadyMs=ready_ms,
        gpuMiBBefore=gpu_before,
        gpuMiBReady=gpu_ready,
        gpuMiBAfter=gpu_memory(),
    )
    if benchmark:
        result.update(
            guidanceSha256=rules_digest,
            inputLimit=12000,
            outputLimit=4000,
            contextLimit=_context_tokens(slots),
            modelSlots=slots,
            seed=42,
            temperature=0,
            parallelism=1,
            cachePrompt=False,
            cacheRamMiB=0,
            reasoning="off",
            outputOrder=profiles,
            localSequenceSlots=slots,
        )

    output = AI / ("build/local-llm-benchmark/runs" if benchmark else "build/local-llm-smoke")
    output.mkdir(parents=True, exist_ok=True)
    filename = output / f"result-{time.time_ns()}.json"
    report = json.dumps(result, ensure_ascii=True, indent=2)
    filename.write_text(report + "\n", encoding="utf-8")
    print(json.dumps(result["scores"]["overall"]) if benchmark else report, flush=True)
    print(f"Report: {filename.name}", flush=True)
    return 0 if matched else 1


if __name__ == "__main__":
    sys.exit(main())

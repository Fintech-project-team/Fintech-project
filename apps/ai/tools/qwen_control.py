"""Manage one private PAYSE Qwen installation and display its local engine health."""

import argparse
import csv
from datetime import datetime, timezone
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time
from types import SimpleNamespace
from urllib.error import URLError
from urllib.request import ProxyHandler, Request, build_opener

import psutil
import qwen_server as engine

if not Path(__file__).with_name("server_runtime.py").is_file():
    sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "api" / "tools"))
import server_runtime as runtime


CONFIG = "control.json"
STATE = "engine-state.json"
READY_TIMEOUT = 120
PHASES = {
    "ready": "실행 중 · 인증 및 모델 확인",
    "warming": "초기 추론 확인 중",
    "warmup_failed": "초기 추론 실패 · 시작을 눌러 다시 확인하세요",
    "starting": "모델 준비 중",
    "stopped": "종료",
    "failed": "기동 실패 또는 예기치 않은 종료",
    "unhealthy": "인증 또는 엔진 상태 확인 실패",
    "occupied": "다른 프로세스가 포트를 사용 중",
    "foreign": "프로세스 식별 정보 불일치",
    "stopping": "종료 중",
}
COUNTERS = {
    "llamacpp:requests_processing": "processing",
    "llamacpp:requests_deferred": "queued",
}


def load_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def get_state(home):
    path = home / STATE
    if path.exists():
        return load_json(path)
    return {"phase": "stopped", "process": None}


def save_state(home, phase, record):
    runtime.write_json(home / STATE, {
        "phase": phase,
        "process": record,
        "updated": datetime.now(timezone.utc).isoformat(timespec="seconds"),
    })


def configure(home, args):
    """Save only path references. Reinstalling with identical settings retains existing state."""
    if not 1 <= args.port <= 65535:
        raise ValueError("포트 범위를 확인하세요.")
    key_file = engine.key_path(runtime.outside_git(args.key_file))
    values = {
        "server": str(args.server.resolve(strict=True)),
        "model": str(args.model.resolve(strict=True)),
        "backend_lib": str(args.backend_lib.resolve(strict=True)) if args.backend_lib else None,
        "port": args.port,
        "device": args.device,
        "key_file": str(key_file),
    }
    with runtime.lock(home):
        previous = home / CONFIG
        if previous.exists() and values != load_json(previous):
            if runtime.owned_process(get_state(home)["process"]):
                raise ValueError("설정을 바꾸려면 이 설치의 엔진을 먼저 종료하세요.")
        if not key_file.exists():
            engine.initialize(key_file)
        engine.read_key(key_file)
        runtime.write_json(previous, values)


def settings(home):
    cfg = SimpleNamespace(**load_json(home / CONFIG))
    cfg.server = Path(cfg.server)
    cfg.model = Path(cfg.model)
    if cfg.backend_lib:
        cfg.backend_lib = Path(cfg.backend_lib)
    cfg.key_file = engine.key_path(cfg.key_file)
    return cfg


def command(cfg):
    return [*engine.engine_command(cfg, cfg.key_file), "--metrics"]


def owner(record, cfg):
    """Require both the saved process identity and this installation's exact engine arguments."""
    process = runtime.owned_process(record)
    if process is not None:
        if os.path.normcase(record["exe"]) != os.path.normcase(str(cfg.server)) or record["argv"] != command(cfg):
            raise RuntimeError("이 설치에서 시작한 엔진인지 확인할 수 없습니다.")
    return process


def counter_values(text):
    """Return only two aggregate counters. Missing counters are unknown, distinct from zero."""
    result = {"processing": None, "queued": None}
    for line in text.splitlines():
        fields = line.split()
        if len(fields) == 2 and fields[0] in COUNTERS:
            value = float(fields[1])
            if value.is_integer() and value >= 0:
                result[COUNTERS[fields[0]]] = int(value)
    return result


def request_counts(port, key):
    opener = build_opener(ProxyHandler({}), engine.NoRedirect())
    request = Request(f"http://127.0.0.1:{port}/metrics", headers={"Authorization": "Bearer " + key})
    try:
        with opener.open(request, timeout=2) as response:
            return counter_values(response.read(65536).decode("ascii"))
    except (OSError, URLError, ValueError):
        return counter_values("")


def engine_status(home, cfg, *, starting=False):
    state = get_state(home)
    info = {
        "phase": state["phase"], "model": engine.MODEL_ALIAS, "port": cfg.port,
        "pid": None, "uptimeSeconds": None, "engineMiB": None,
        "processing": None, "queued": None, "lastChange": state.get("updated"),
    }
    record = state["process"]
    try:
        process = owner(record, cfg)
        if process is None:
            if not runtime.port_free(cfg.port):
                info["phase"] = "occupied"
            elif record:
                info["phase"] = "failed"
            return info
        info["pid"] = process.pid
        info["uptimeSeconds"] = max(0, int(time.time() - record["created"]))
        info["engineMiB"] = round(process.memory_info().rss / 1024**2)
        if state["phase"] == "stopping":
            return info
        listener = runtime.owns_listener(record, cfg.port)
    except (RuntimeError, psutil.AccessDenied):
        info["phase"] = "foreign"
        return info
    except psutil.NoSuchProcess:
        info["phase"] = "failed"
        return info
    if listener:
        try:
            key = engine.read_key(cfg.key_file)
            if engine.readiness(cfg.port, key):
                info.update(request_counts(cfg.port, key), phase="ready")
                if not starting and state["phase"] in ("starting", "warming", "warmup_failed"):
                    info["phase"] = state["phase"]
                return info
        except (ValueError, OSError):
            info["phase"] = "unhealthy"
            return info
    info["phase"] = "unhealthy" if state["phase"] == "ready" or info["uptimeSeconds"] > READY_TIMEOUT else "starting"
    return info


def gpu_usage():
    """Inspect device-wide usage without reading prompts, processes or per-user data."""
    executable = shutil.which("nvidia-smi")
    if not executable:
        return []
    try:
        result = subprocess.run(
            [executable, "--query-gpu=name,memory.used,memory.total,utilization.gpu", "--format=csv,noheader,nounits"],
            capture_output=True, text=True, timeout=2, check=True,
            creationflags=getattr(subprocess, "CREATE_NO_WINDOW", 0),
        )
        return [
            {"name": name.strip(), "usedMiB": int(used), "totalMiB": int(total), "utilizationPct": int(util)}
            for name, used, total, util in csv.reader(result.stdout.splitlines(), skipinitialspace=True)
        ]
    except (OSError, ValueError, subprocess.SubprocessError):
        return []


def start(home, cfg):
    """Reuse a healthy or loading engine and persist ownership before waiting for it."""
    with runtime.lock(home, wait_seconds=READY_TIMEOUT + engine.WARMUP_TIMEOUT):
        record = get_state(home)["process"]
        try:
            process = owner(record, cfg)
        except RuntimeError:
            # A recycled PID after reboot is harmless when our port is free. Never signal it.
            if not runtime.port_free(cfg.port):
                raise
            process = None
        if process is None:
            if not runtime.port_free(cfg.port):
                raise ValueError(PHASES["occupied"])
            engine.read_key(cfg.key_file)
            try:
                engine.verify_model(cfg.model)
                environment = engine.engine_environment(cfg.server, cfg.backend_lib)
                record = runtime.launch(command(cfg), home, subprocess.DEVNULL, environment=environment)
            except (OSError, ValueError, RuntimeError, psutil.Error):
                save_state(home, "failed", None)
                raise
            save_state(home, "starting", record)
    deadline = time.monotonic() + READY_TIMEOUT
    while time.monotonic() < deadline:
        info = engine_status(home, cfg, starting=True)
        if info["pid"] != record["pid"] or info["phase"] not in ("starting", "ready"):
            raise ValueError(PHASES[info["phase"]])
        if info["phase"] == "ready":
            with runtime.lock(home, wait_seconds=READY_TIMEOUT + engine.WARMUP_TIMEOUT):
                state = get_state(home)
                if state["process"] != record or state["phase"] == "stopping":
                    raise ValueError("다른 작업에서 엔진 상태를 변경했습니다.")
                if state["phase"] != "ready":
                    save_state(home, "warming", record)
                    try:
                        engine.warmup(cfg.port, engine.read_key(cfg.key_file))
                    except (OSError, ValueError):
                        save_state(home, "warmup_failed", record)
                        raise
                    save_state(home, "ready", record)
            return
        time.sleep(0.4)
    raise ValueError("모델 준비 확인 시간이 지났습니다. 상태를 확인하거나 종료 후 다시 시작하세요.")


def stop(home, cfg):
    """Stop only our engine; let ongoing and queued inference finish before another stop."""
    with runtime.lock(home, wait_seconds=READY_TIMEOUT):
        record = get_state(home)["process"]
        if owner(record, cfg) is None:
            if not runtime.port_free(cfg.port):
                raise ValueError(PHASES["occupied"])
        else:
            info = engine_status(home, cfg)
            if any((info[name] or 0) > 0 for name in ("processing", "queued")):
                raise ValueError("진행 또는 대기 중인 분석이 있습니다. 완료 후 종료하세요.")
            save_state(home, "stopping", record)
            try:
                runtime.stop(record, home)
            except (OSError, RuntimeError, psutil.Error):
                save_state(home, "failed", record)
                raise
        save_state(home, "stopped", None)


def display(info):
    def metric(value):
        return "확인 불가" if value is None else str(value)

    print(f'PAYSE AI   {PHASES[info["phase"]]}')
    print(f'모델  {info["model"]}   주소  127.0.0.1:{info["port"]}')
    print(f'진행  {metric(info["processing"])}   대기  {metric(info["queued"])}')
    print(f'PID  {metric(info["pid"])}   가동 시간(초)  {metric(info["uptimeSeconds"])}   엔진 메모리(MiB)  {metric(info["engineMiB"])}')
    print(f'시스템 여유 메모리(GiB)  {info["physicalFreeGiB"]}   커밋 여유(GiB)  {info["commitFreeGiB"]}')
    for gpu in info["gpu"]:
        print(f'GPU  {gpu["name"]}   사용률  {gpu["utilizationPct"]}%   VRAM  {gpu["usedMiB"]}/{gpu["totalMiB"]} MiB')
    if not info["gpu"]:
        print("GPU 사용량  확인 불가")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--home", type=Path, default=Path(__file__).resolve().parent)
    commands = parser.add_subparsers(dest="action", required=True)
    install = commands.add_parser("configure")
    install.add_argument("--server", type=Path, required=True)
    install.add_argument("--model", type=Path, required=True)
    install.add_argument("--backend-lib", type=Path)
    install.add_argument("--key-file", type=Path, required=True)
    install.add_argument("--device", default="CUDA0")
    install.add_argument("--port", type=int, default=18081)
    commands.add_parser("start")
    commands.add_parser("stop")
    status = commands.add_parser("status")
    mode = status.add_mutually_exclusive_group()
    mode.add_argument("--watch", action="store_true")
    mode.add_argument("--json", action="store_true")
    args = parser.parse_args()
    try:
        home = runtime.outside_git(args.home)
        if args.action == "configure":
            configure(home, args)
            return 0
        cfg = settings(home)
        if args.action == "start":
            start(home, cfg)
            print("PAYSE AI 준비 완료.")
        elif args.action == "stop":
            stop(home, cfg)
            print("PAYSE AI 종료 완료.")
        else:
            while True:
                info = {**engine_status(home, cfg), **runtime.memory(), "gpu": gpu_usage()}
                if args.json:
                    print(json.dumps(info, ensure_ascii=False))
                else:
                    if args.watch and sys.stdout.isatty():
                        os.system("cls" if os.name == "nt" else "clear")
                    display(info)
                if not args.watch:
                    return 0 if info["phase"] in ("ready", "stopped") else 1
                print("3초마다 갱신합니다. 이 창을 닫아도 엔진은 계속 실행됩니다.", flush=True)
                time.sleep(3)
        return 0
    except KeyboardInterrupt:
        return 0
    except (ValueError, RuntimeError) as error:
        print(str(error), file=sys.stderr)
    except (OSError, psutil.Error, KeyError, TypeError):
        print("설치 경로·파일·프로세스 접근 권한을 확인하세요.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

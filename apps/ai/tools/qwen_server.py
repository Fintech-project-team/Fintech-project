"""Start the pinned PAYSE Qwen inference process, or inspect its authenticated readiness."""

import argparse
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import sys
import time
from urllib.error import HTTPError, URLError
from urllib.request import HTTPRedirectHandler, ProxyHandler, Request, build_opener


MODEL_SHA256 = "03b74727a860a56338e042c4420bb3f04b2fec5734175f4cb9fa853daf52b7e8"
MODEL_ALIAS = "qwen3.5-9b-q4km-03b74727"
SLOTS = 10
CONTEXT_PER_SLOT = 4096
WARMUP_TIMEOUT = 300
WARMUP_REPLY = "PAYSE 1 2 3 4 5"


class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def key_path(value):
    """Resolve an absolute key path outside all Git work trees."""
    path = Path(value)
    if not path.is_absolute() or path.is_symlink():
        raise ValueError("키 파일에 비공개 폴더의 절대 경로를 지정하세요.")
    resolved = path.resolve()
    if any((parent / ".git").exists() for parent in resolved.parents):
        raise ValueError("키는 Git 작업 폴더 밖에 보관하세요.")
    return resolved


def initialize(path):
    """Create one bearer file, preserving any key already in use."""
    # On Windows the enclosing directory's ACL must grant only the service/operator access.
    descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(descriptor, "w", encoding="ascii", newline="\n") as output:
        output.write(secrets.token_hex(32) + "\n")
    print("Qwen 인증 키 파일을 생성했습니다.", flush=True)


def read_key(path):
    """Read the one approved local bearer value without logging it."""
    if not path.is_file() or path.stat().st_size > 128:
        raise ValueError("인증 키 파일을 확인하세요.")
    value = path.read_text(encoding="ascii").strip()
    if not re.fullmatch(r"[0-9a-f]{64}", value):
        raise ValueError("인증 키 파일 형식이 올바르지 않습니다.")
    return value


def readiness(port, key):
    """Return true only for the pinned engine after authenticated readiness checks."""
    opener = build_opener(ProxyHandler({}), NoRedirect())
    base = f"http://127.0.0.1:{port}"
    for endpoint in ("/v1/models", "/health"):
        request = Request(base + endpoint, headers={"Authorization": "Bearer " + key})
        try:
            with opener.open(request, timeout=2) as response:
                payload = json.loads(response.read(65536))
        except HTTPError as error:
            if error.code in (401, 403):
                raise ValueError("Qwen 인증이 거부됐습니다.") from None
            if error.code == 503:
                return False
            raise ValueError("Qwen 상태 응답을 확인할 수 없습니다.") from None
        except (URLError, TimeoutError, ConnectionError):
            return False
        if not isinstance(payload, dict):
            raise ValueError("Qwen 상태 응답 형식이 올바르지 않습니다.")
        if endpoint == "/v1/models":
            models = payload.get("data")
            if not isinstance(models, list) or len(models) != 1 or not isinstance(models[0], dict):
                raise ValueError("검증한 Qwen 모델을 확인할 수 없습니다.")
            if models[0].get("id") != MODEL_ALIAS:
                raise ValueError("다른 모델이 이 포트를 사용합니다.")
        elif payload.get("status") != "ok":
            return False
    return True


def warmup(port, key):
    """새 엔진의 병렬 입력과 생성을 합성 문장으로 한 번 확인한다. 사용자 자료는 읽지 않는다."""
    prompts = [f"Slot {index}. " + "sample " * 600 for index in range(SLOTS)]
    body = {
        "prompt": prompts,
        "grammar": f'root ::= "{WARMUP_REPLY}"',
        "n_predict": 24,
        "temperature": 0,
        "cache_prompt": False,
        "stream": False,
    }
    request = Request(
        f"http://127.0.0.1:{port}/completion",
        data=json.dumps(body).encode("utf-8"),
        headers={"Authorization": "Bearer " + key, "Content-Type": "application/json"},
    )
    opener = build_opener(ProxyHandler({}), NoRedirect())
    try:
        with opener.open(request, timeout=WARMUP_TIMEOUT) as response:
            replies = json.loads(response.read(262144))
    except (OSError, ValueError) as failure:
        raise ValueError("Qwen 초기 추론 확인에 실패했습니다.") from failure

    if not isinstance(replies, list) or len(replies) != SLOTS:
        raise ValueError("Qwen 초기 추론 응답 수가 다릅니다.")
    indices = set()
    for reply in replies:
        if (not isinstance(reply, dict) or reply.get("content") != WARMUP_REPLY
                or type(reply.get("index")) is not int or reply.get("stop_type") != "eos"
                or reply.get("truncated") is not False):
            raise ValueError("Qwen 초기 추론 응답을 확인할 수 없습니다.")
        indices.add(reply["index"])
    if indices != set(range(SLOTS)):
        raise ValueError("Qwen 초기 추론의 순서가 올바르지 않습니다.")


def verify_model(model):
    """Check the entire GGUF before starting a new engine."""
    with model.open("rb") as source:
        if hashlib.file_digest(source, "sha256").hexdigest() != MODEL_SHA256:
            raise ValueError("모델 SHA-256이 검증된 Qwen 파일과 다릅니다.")


def engine_environment(server, backend_lib):
    """Use the selected native libraries in the child only."""
    env = os.environ.copy()
    if backend_lib:
        backend = backend_lib.resolve(strict=True)
        env["GGML_BACKEND_PATH"] = str(backend)
        env["PATH"] = os.pathsep.join((str(backend.parent), str(server.parent), env.get("PATH", "")))
    return env


def engine_command(args, path):
    """Build the same pinned inference arguments for foreground and managed operation."""
    return [
        str(args.server), "--model", str(args.model), "--alias", MODEL_ALIAS, "--host", "127.0.0.1",
        "--port", str(args.port), "--api-key-file", str(path),
        "--ctx-size", str(SLOTS * CONTEXT_PER_SLOT), "--parallel", str(SLOTS), "--threads", "4",
        "--device", args.device, "--gpu-layers", "0" if args.device == "none" else "all",
        "--cache-ram", "0", "--reasoning", "off", "--chat-template-kwargs", '{"enable_thinking":false}',
        "--offline", "--no-webui", "--no-slots", "--no-mmproj", "--no-context-shift", "--log-disable",
    ]


def serve(args, path, key):
    """Verify the model and supervise only this foreground command’s inference child."""
    args.server = args.server.resolve(strict=True)
    args.model = args.model.resolve(strict=True)
    verify_model(args.model)
    if readiness(args.port, key):
        raise ValueError("해당 포트에 Qwen이 이미 실행 중입니다.")
    env = engine_environment(args.server, args.backend_lib)
    command = engine_command(args, path)
    hidden = getattr(subprocess, "CREATE_NO_WINDOW", 0)
    with subprocess.Popen(command, env=env, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                          stderr=subprocess.DEVNULL, creationflags=hidden) as engine:
        try:
            deadline = time.monotonic() + 120
            while engine.poll() is None and time.monotonic() < deadline:
                if readiness(args.port, key):
                    warmup(args.port, key)
                    print(f"Qwen 준비 완료 (127.0.0.1:{args.port}). Ctrl+C로 종료합니다.", flush=True)
                    break
                time.sleep(0.25)
            else:
                raise ValueError("120초 이내에 엔진을 준비하지 못했습니다. 실행 파일·GPU·포트를 확인하세요.")
            while engine.poll() is None:
                time.sleep(0.25)
            return engine.returncode
        except KeyboardInterrupt:
            return 0
        finally:
            if engine.poll() is None:
                engine.terminate()
                try:
                    engine.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    engine.kill()
                    engine.wait()


def main():
    cli = argparse.ArgumentParser(description=__doc__)
    commands = cli.add_subparsers(dest="command", required=True)
    for name in ("init-key", "serve", "status"):
        parser = commands.add_parser(name)
        parser.add_argument("--key-file", required=True)
        if name != "init-key":
            parser.add_argument("--port", type=int, default=18081)
        if name == "serve":
            parser.add_argument("--server", required=True, type=Path)
            parser.add_argument("--model", required=True, type=Path)
            parser.add_argument("--backend-lib", type=Path)
            parser.add_argument("--device", default="CUDA0")
    args = cli.parse_args()
    try:
        path = key_path(args.key_file)
        if args.command == "init-key":
            initialize(path)
            return 0
        if not 1 <= args.port <= 65535:
            raise ValueError("유효한 포트를 지정하세요.")
        key = read_key(path)
        if args.command == "serve":
            return serve(args, path, key)
        if readiness(args.port, key):
            print(f"준비 완료: {MODEL_ALIAS} (127.0.0.1:{args.port})")
            return 0
        print("Qwen에 연결할 수 없거나 모델 준비 중입니다.", file=sys.stderr)
        return 1
    except ValueError as error:
        print(str(error), file=sys.stderr)
    except FileExistsError:
        print("이미 존재하는 키 파일은 교체하지 않습니다.", file=sys.stderr)
    except OSError:
        print("지정한 파일·접근 권한·실행 환경을 확인하세요.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())

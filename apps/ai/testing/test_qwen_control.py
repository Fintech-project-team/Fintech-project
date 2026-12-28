"""Check ownership, duplicate operations and the operator's view without requiring a GPU."""

from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack
from io import BytesIO
import json
from pathlib import Path
import sys
import tempfile
import threading
import time
from types import SimpleNamespace
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
import qwen_control as control


class QwenControlTest(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.home = Path(temporary.name).resolve()
        self.cfg = SimpleNamespace(
            server=self.home / "engine", model=self.home / "model", backend_lib=None,
            key_file=self.home / "bearer.key", device="none", port=18081,
        )
        self.cfg.key_file.write_text("ab" * 32, encoding="ascii")
        self.process = Mock(pid=4701)
        self.process.memory_info.return_value = SimpleNamespace(rss=7 * 1024**2)
        self.record = {
            "pid": self.process.pid, "created": time.time(), "exe": str(self.cfg.server),
            "argv": control.command(self.cfg),
        }
        self.stack = self.enterContext(ExitStack())
        self.warmup = self.fake(control.engine, "warmup")

    def fake(self, module, name, **kwargs):
        return self.stack.enter_context(patch.object(module, name, **kwargs))

    def running(self, phase="ready"):
        control.save_state(self.home, phase, self.record)
        self.fake(control.runtime, "owned_process", return_value=self.process)
        self.fake(control.runtime, "owns_listener", return_value=True)
        self.fake(control.engine, "readiness", return_value=True)
        self.fake(control, "request_counts", return_value={"processing": 0, "queued": 0})

    def test_ready_start_reuses_the_process_without_hashing_or_launching(self):
        self.running()
        verify = self.fake(control.engine, "verify_model")
        launch = self.fake(control.runtime, "launch")
        control.start(self.home, self.cfg)
        self.assertEqual(self.record, control.get_state(self.home)["process"])
        verify.assert_not_called()
        launch.assert_not_called()
        self.warmup.assert_not_called()

    def test_initial_inference_failure_is_visible_until_operator_restarts(self):
        self.running("starting")
        self.warmup.side_effect = ValueError("incomplete response")
        with self.assertRaises(ValueError):
            control.start(self.home, self.cfg)
        self.assertEqual(control.engine_status(self.home, self.cfg)["phase"], "warmup_failed")
        self.warmup.assert_called_once()
        self.warmup.side_effect = None
        control.start(self.home, self.cfg)
        self.assertEqual(control.engine_status(self.home, self.cfg)["phase"], "ready")
        self.assertEqual(self.warmup.call_count, 2)

    def test_first_start_verifies_model_and_uses_pinned_arguments_then_authenticates(self):
        self.fake(control.runtime, "owned_process", side_effect=lambda record: self.process if record else None)
        self.fake(control.runtime, "port_free", return_value=True)
        self.fake(control.runtime, "owns_listener", return_value=True)
        ready = self.fake(control.engine, "readiness", return_value=True)
        self.fake(control, "request_counts", return_value={"processing": 0, "queued": 0})
        verify = self.fake(control.engine, "verify_model")
        launch = self.fake(control.runtime, "launch", return_value=self.record)
        control.start(self.home, self.cfg)
        verify.assert_called_once_with(self.cfg.model)
        self.assertEqual(launch.call_args.args[0], control.command(self.cfg))
        self.assertIn("--no-slots", launch.call_args.args[0])
        self.assertIn("--offline", launch.call_args.args[0])
        self.assertNotIn("ab" * 32, str(launch.call_args.args))
        self.assertTrue(ready.called)
        self.assertEqual(control.get_state(self.home)["phase"], "ready")

    def test_bad_model_fingerprint_records_failure_without_starting(self):
        self.fake(control.runtime, "port_free", return_value=True)
        self.fake(control.engine, "verify_model", side_effect=ValueError("fingerprint"))
        launch = self.fake(control.runtime, "launch")
        with self.assertRaisesRegex(ValueError, "fingerprint"):
            control.start(self.home, self.cfg)
        self.assertEqual(control.get_state(self.home)["phase"], "failed")
        launch.assert_not_called()

    def test_stop_is_idempotent_and_signals_only_the_saved_record(self):
        self.running()
        stop = self.fake(control.runtime, "stop")
        control.stop(self.home, self.cfg)
        with patch.object(control.runtime, "owned_process", return_value=None):
            with patch.object(control.runtime, "port_free", return_value=True):
                control.stop(self.home, self.cfg)
        stop.assert_called_once_with(self.record, self.home)
        self.assertIsNone(control.get_state(self.home)["process"])

    def test_busy_engine_remains_running(self):
        self.running()
        stop = self.fake(control.runtime, "stop")
        for processing, queued in [(2, 0), (0, 1)]:
            with self.subTest(processing=processing, queued=queued):
                with patch.object(control, "request_counts", return_value={"processing": processing, "queued": queued}):
                    with self.assertRaisesRegex(ValueError, "분석"):
                        control.stop(self.home, self.cfg)
        stop.assert_not_called()
        self.assertEqual(control.get_state(self.home)["phase"], "ready")

    def test_unmanaged_listener_is_neither_adopted_nor_stopped(self):
        self.fake(control.runtime, "port_free", return_value=False)
        launch = self.fake(control.runtime, "launch")
        stop = self.fake(control.runtime, "stop")
        for action in [control.start, control.stop]:
            with self.assertRaisesRegex(ValueError, "다른 프로세스"):
                action(self.home, self.cfg)
        self.assertEqual(control.engine_status(self.home, self.cfg)["phase"], "occupied")
        launch.assert_not_called()
        stop.assert_not_called()

    def test_start_after_pid_reuse_never_signals_the_other_process(self):
        control.save_state(self.home, "ready", dict(self.record, created=123))
        def process_for(record):
            if record["created"] == 123:
                raise RuntimeError("unrelated PID")
            return self.process

        self.fake(control.runtime, "owned_process", side_effect=process_for)
        self.fake(control.runtime, "port_free", return_value=True)
        self.fake(control.runtime, "owns_listener", return_value=True)
        self.fake(control.engine, "readiness", return_value=True)
        self.fake(control, "request_counts", return_value={"processing": 0, "queued": 0})
        self.fake(control.engine, "verify_model")
        self.fake(control.runtime, "launch", return_value=self.record)
        stop = self.fake(control.runtime, "stop")
        control.start(self.home, self.cfg)
        self.assertEqual(self.record, control.get_state(self.home)["process"])
        stop.assert_not_called()

    def test_two_concurrent_start_clicks_wait_for_the_same_model_load(self):
        checking = threading.Event()
        resume = threading.Event()

        def check_model(model):
            checking.set()
            if not resume.wait(5):
                raise RuntimeError("test model load timed out")

        self.fake(control.runtime, "owned_process", side_effect=lambda rec: self.process if rec else None)
        self.fake(control.runtime, "port_free", return_value=True)
        self.fake(control.runtime, "owns_listener", return_value=True)
        self.fake(control.engine, "readiness", return_value=True)
        self.fake(control, "request_counts", return_value={"processing": 0, "queued": 0})
        verify = self.fake(control.engine, "verify_model", side_effect=check_model)
        launch = self.fake(control.runtime, "launch", return_value=self.record)
        with ThreadPoolExecutor(max_workers=2) as workers:
            first = workers.submit(control.start, self.home, self.cfg)
            self.assertTrue(checking.wait(5))
            second = workers.submit(control.start, self.home, self.cfg)
            resume.set()
            first.result(timeout=8)
            second.result(timeout=8)
        launch.assert_called_once()
        verify.assert_called_once()
        self.warmup.assert_called_once()
        self.assertEqual(control.get_state(self.home)["phase"], "ready")

    def test_wrong_arguments_and_recycled_pid_fail_closed(self):
        self.running()
        stop = self.fake(control.runtime, "stop")
        other = dict(self.record, argv=["different"])
        control.save_state(self.home, "ready", other)
        self.assertEqual(control.engine_status(self.home, self.cfg)["phase"], "foreign")
        with self.assertRaises(RuntimeError):
            control.stop(self.home, self.cfg)
        with patch.object(control.runtime, "owned_process", side_effect=RuntimeError("PID reused")):
            with self.assertRaisesRegex(RuntimeError, "PID reused"):
                control.stop(self.home, self.cfg)
        stop.assert_not_called()

    def test_unexpected_exit_differs_from_operator_stop(self):
        control.save_state(self.home, "ready", self.record)
        self.fake(control.runtime, "owned_process", return_value=None)
        self.fake(control.runtime, "port_free", return_value=True)
        self.assertEqual(control.engine_status(self.home, self.cfg)["phase"], "failed")
        control.save_state(self.home, "stopped", None)
        self.assertEqual(control.engine_status(self.home, self.cfg)["phase"], "stopped")

    def test_authentication_error_reports_no_counts_and_does_not_leak_key(self):
        self.running()
        with patch.object(control.engine, "readiness", side_effect=ValueError("private diagnostic")):
            info = control.engine_status(self.home, self.cfg)
        self.assertEqual(info["phase"], "unhealthy")
        self.assertIsNone(info["processing"])
        self.assertNotIn("ab" * 32, str(info))
        self.assertNotIn("private diagnostic", str(info))

    def test_metrics_distinguish_zero_from_unavailable_and_discard_unknown_fields(self):
        data = "llamacpp:requests_processing 0.0\nllamacpp:requests_deferred 3\nunrelated 999\n"
        self.assertEqual(control.counter_values(data), {"processing": 0, "queued": 3})
        self.assertEqual(control.counter_values("unrelated 0\n"), {"processing": None, "queued": None})


class QwenWarmupTest(unittest.TestCase):
    """초기 생성 검사는 금융 입력이나 사용자 작업 없이 로컬에서만 수행한다."""

    def setUp(self):
        self.replies = [
            {"index": i, "content": control.engine.WARMUP_REPLY,
             "stop_type": "eos", "truncated": False}
            for i in range(control.engine.SLOTS)
        ]

    def check_response(self, replies):
        with patch.object(control.engine, "build_opener") as create:
            send = create.return_value.open
            send.return_value = BytesIO(json.dumps(replies).encode())
            control.engine.warmup(18081, "ab" * 32)
            send.assert_called_once()
            request = send.call_args.args[0]
            self.assertEqual(request.full_url, "http://127.0.0.1:18081/completion")
            self.assertEqual(send.call_args.kwargs["timeout"], 300)
            body = json.loads(request.data)
            self.assertEqual(len(set(body["prompt"])), control.engine.SLOTS)
            self.assertFalse(body["cache_prompt"])
            self.assertNotIn("ab" * 32, str(body))

    def test_distinct_complete_responses_in_any_order(self):
        self.check_response(self.replies[::-1])

    def test_partial_duplicate_or_truncated_response_is_not_ready(self):
        for replies in (
            self.replies[:-1],
            self.replies[1:] + [self.replies[1]],
            [dict(self.replies[0], truncated=True), *self.replies[1:]],
            [dict(self.replies[0], stop_type="limit"), *self.replies[1:]],
        ):
            with self.assertRaises(ValueError):
                self.check_response(replies)


if __name__ == "__main__":
    unittest.main()

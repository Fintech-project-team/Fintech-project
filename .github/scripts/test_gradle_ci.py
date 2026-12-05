"""Exercise CI retry decisions without network access or a real Gradle invocation."""
from io import StringIO
import unittest
from unittest.mock import MagicMock, patch

import gradle_ci

RATE_LIMIT = ("Could not GET 'https://repo.maven.apache.org/maven2/org/test/lib.pom'. "
              "Received status code 429 from server: Too Many Requests\n")


class GradleCiTests(unittest.TestCase):
    def output(self, lines, exit_code):
        process = MagicMock()
        process.__enter__.return_value = process
        process.stdout = StringIO(lines)
        process.wait.return_value = exit_code
        return process

    def run_checks(self, results):
        processes = [self.output(lines, code) for lines, code in results]
        with (patch.object(gradle_ci.subprocess, "Popen", side_effect=processes) as run,
              patch.object(gradle_ci.time, "sleep") as sleep, patch("sys.stdout", new_callable=StringIO)):
            status = gradle_ci.main()
        return status, run.call_count, [args.args[0] for args in sleep.call_args_list]

    def test_recovers_from_a_throttled_configuration_without_rerunning_a_test(self):
        self.assertEqual(self.run_checks([(RATE_LIMIT, 1), ("BUILD SUCCESSFUL", 0)]),
                         (0, 2, [30]))

    def test_persistent_throttling_preserves_the_last_failure(self):
        self.assertEqual(self.run_checks([(RATE_LIMIT, 1), (RATE_LIMIT, 1), (RATE_LIMIT, 2)]),
                         (2, 3, [30, 60]))

    def test_non_retryable_failures_and_completed_checks_run_once(self):
        for log, code in [
            ("> Task :test FAILED\n" + RATE_LIMIT, 1), (RATE_LIMIT + "> Task :compileJava\n", 1),
            (RATE_LIMIT.replace("repo.maven.apache.org", "example.invalid"), 1),
            (RATE_LIMIT.replace("429", "403"), 1), ("AssertionError: expected 2\n", 1),
            ("BLOCKED: JDK 21 is required\n", 2), (RATE_LIMIT, 0),
        ]:
            with self.subTest(log=log):
                self.assertEqual(self.run_checks([(log, code)]), (code, 1, []))

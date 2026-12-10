"""Run the existing CI check, retrying only a throttled Gradle configuration download."""
import re
import subprocess
import sys
import time

CHECK = ["node", "scripts/harness/run-api.mjs", "check"]
DELAYS = (30, 60)
MAVEN_THROTTLED = re.compile(
    r"Could not (?:GET|HEAD) 'https://(?:repo\.maven\.apache\.org/maven2|plugins\.gradle\.org/m2)/"
    r"[^'\s]+'.*?Received status code 429\b"
)


def run_once():
    """Stream ordinary build output and remember whether any Gradle task started."""
    task_started = False
    throttled = False
    with subprocess.Popen(CHECK, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                          text=True, encoding="utf-8", errors="replace") as check:
        for line in check.stdout:
            print(line, end="", flush=True)
            if line.startswith("> Task "):
                task_started = True
            if MAVEN_THROTTLED.search(line):
                throttled = True
        return check.wait(), throttled and not task_started


def main():
    """Preserve the check exit code. A test failure or a different download error returns immediately."""
    for attempt in range(len(DELAYS) + 1):
        status, retryable = run_once()
        if status == 0 or not retryable or attempt == len(DELAYS):
            return status
        delay = DELAYS[attempt]
        print(f"Gradle configuration download received HTTP 429; retrying in {delay}s.", flush=True)
        time.sleep(delay)


if __name__ == "__main__":
    sys.exit(main())

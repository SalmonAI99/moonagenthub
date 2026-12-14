"""Executed from a clean copy of the full suite by the generated verify.sh."""
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile


def grade(work):
    # Never copy agent-controlled build products, tests or runner scripts.
    for directory, dirs, files in os.walk(work):
        dirs[:] = [d for d in dirs if not d.startswith('.') and d not in ('_build', 'target')]
        package = Path(directory).relative_to(work)
        if not (package / 'moon.pkg').is_file():
            continue
        for name in files:
            if not name.endswith('.mbt') or name.endswith(('_test.mbt', '_wbtest.mbt')):
                continue
            source = Path(directory) / name
            target = package / name
            if not target.exists() and source.is_file() and not source.is_symlink():
                shutil.copyfile(source, target)

    custom = Path('try.py').is_file()
    cmd = ['moon', 'test']
    if custom:
        cmd.append('--build-only')
    with tempfile.TemporaryFile() as log:
        code = subprocess.run(cmd, stdout=log, stderr=subprocess.STDOUT).returncode
        log.seek(max(0, log.tell() - 4096))
        detail = log.read().decode(errors='replace')
        # moon test exits 2 for failed tests on current toolchains. Avoid
        # putting private test inputs and stack traces into exported rollouts.
        summary = re.search(r'Total tests: (\d+), passed: (\d+), failed: (\d+)\.\s*$', detail)
        if not custom and summary:
            total, passed, failed = map(int, summary.groups())
            print(summary.group().strip())
            if not total:
                return 2
            if failed:
                return 1
            return 0 if code == 0 and passed == total else 2
        if code or not custom:
            print(detail)
            return 1 if code == 1 else 2

    # Some upstream try.py runners exit zero even when cases failed.
    with subprocess.Popen([sys.executable, 'try.py', '--json'], stdout=subprocess.PIPE) as proc:
        summary = None
        for line in proc.stdout:
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if isinstance(event, dict) and event.get('summary') is True:
                summary = event
        if proc.wait() or not summary or summary.get('total', 0) <= 0:
            print('SWE-AGI runner failed or reported no tests')
            return 2
        print(json.dumps(summary))
        return 0 if summary['passed'] == summary['total'] else 1


if __name__ == '__main__':
    try:
        sys.exit(grade(Path('/work')))
    except Exception as error:
        print('SWE-AGI verifier error:', error, file=sys.stderr)
        sys.exit(2)

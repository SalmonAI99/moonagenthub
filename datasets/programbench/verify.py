"""ProgramBench MoonHarbor verifier.

Runs inside the task container at /workspace:
1. Removes any file matching eval_clean_hashes (reference executable copies) and
   any pre-existing ./executable so compile.sh must build a fresh binary.
2. Runs ./compile.sh offline (container has --network=none).
3. Stashes the built ./executable, then for each non-ignored test branch extracts
   its test archive into a scratch copy of the built workspace, restores
   ./executable, runs eval/run.sh (with --timeout-method=signal), and parses
   eval/results.xml.
4. Writes a MoonHarbor v1 per-test report to report_path (if given), respecting
   tests.json ignored branches and ignored_tests.

Exit codes:
  0 = all required tests passed
  1 = compile failed or at least one required test failed
  2 = verifier / harness error
"""

import hashlib
import json
import os
import shutil
import stat
import subprocess
import sys
import tarfile
import tempfile
import xml.etree.ElementTree as ET
from pathlib import Path

WORKSPACE = Path("/workspace")


def sha256_file(path: Path) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def remove_hashed_files(root: Path, hashes: set[str]) -> None:
    if not hashes:
        return
    for dirpath, _, filenames in os.walk(root):
        if "/.git" in dirpath or dirpath.endswith("/.git"):
            continue
        for name in filenames:
            p = Path(dirpath) / name
            if p.is_symlink() or not p.is_file():
                continue
            try:
                if sha256_file(p) in hashes:
                    p.unlink()
            except OSError:
                pass


def load_expected_tests(tests_json: Path) -> dict[str, list[str]]:
    data = json.loads(tests_json.read_text())
    expected: dict[str, list[str]] = {}
    for branch, info in sorted(data.get("branches", {}).items()):
        if info.get("ignored"):
            continue
        ignored = set()
        for item in info.get("ignored_tests", []):
            if isinstance(item, dict):
                ignored.add(item.get("name", ""))
            elif isinstance(item, str):
                ignored.add(item)
        tests = [t for t in info.get("tests", []) if t not in ignored]
        expected[branch] = tests
    return expected


def parse_junit(xml_path: Path) -> dict[str, tuple[str, str]]:
    """Return {classname.name: (status, message)} from a JUnit XML file."""
    results: dict[str, tuple[str, str]] = {}
    if not xml_path.is_file():
        return results
    try:
        root = ET.parse(xml_path).getroot()
    except ET.ParseError as e:
        print(f"verifier: junit parse error in {xml_path}: {e}", file=sys.stderr)
        return results
    for case in root.iter("testcase"):
        cls = case.get("classname") or ""
        name = case.get("name") or ""
        full = f"{cls}.{name}" if cls else name
        status = "passed"
        message = ""
        for child in case:
            if child.tag in ("failure", "error"):
                status = "failed"
                msg = (child.get("message") or "").strip()
                body = (child.text or "").strip()
                message = f"{msg}\n{body}".strip() if msg and body else (msg or body)
                break
            if child.tag == "skipped":
                status = "skipped"
                message = (child.get("message") or "").strip()
                break
        results[full] = (status, message[:2000])
    return results


def write_report(report_path: str, cases: list[dict]) -> None:
    if not report_path:
        return
    with open(report_path, "w") as f:
        json.dump({"version": 1, "tests": cases}, f)


def fail_all(expected: dict[str, list[str]], reason: str, report_path: str) -> int:
    cases = [
        {"suite": branch, "name": name, "status": "failed", "message": reason}
        for branch, names in expected.items()
        for name in names
    ]
    write_report(report_path, cases)
    return 1


def main(verifier_dir: str, report_path: str) -> int:
    vdir = Path(verifier_dir)
    meta = json.loads((vdir / "meta.json").read_text())
    hashes = set(meta.get("eval_clean_hashes", []))
    expected = load_expected_tests(vdir / "tests.json")
    if not expected:
        print("verifier error: no active test branches in tests.json", file=sys.stderr)
        return 2

    os.chdir(WORKSPACE)
    remove_hashed_files(WORKSPACE, hashes)
    exe = WORKSPACE / "executable"
    if exe.exists() or exe.is_symlink():
        exe.unlink()

    compile_sh = WORKSPACE / "compile.sh"
    if not compile_sh.is_file():
        print("compile_failed: missing ./compile.sh", file=sys.stderr)
        return fail_all(expected, "compile_failed: missing ./compile.sh", report_path)

    compile_sh.chmod(compile_sh.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    env = dict(os.environ)
    env.setdefault("HOME", "/tmp")
    env["MOON_HOME"] = "/opt/moon"
    env["PATH"] = f"/opt/moon/bin:{env.get('PATH', '')}"

    try:
        proc = subprocess.run(
            ["/bin/bash", "./compile.sh"],
            cwd=WORKSPACE,
            env=env,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            timeout=900,
        )
    except subprocess.TimeoutExpired:
        print("compile_failed: ./compile.sh timed out", file=sys.stderr)
        return fail_all(expected, "compile_failed: timeout", report_path)

    if proc.returncode != 0 or not exe.is_file():
        tail = (proc.stdout or "")[-2000:]
        print(f"compile_failed (exit {proc.returncode}):\n{tail}", file=sys.stderr)
        return fail_all(expected, f"compile_failed (exit {proc.returncode}): {tail}", report_path)

    exe.chmod(exe.stat().st_mode | stat.S_IXUSR | stat.S_IXGRP | stat.S_IXOTH)
    exe_hash = sha256_file(exe)
    if exe_hash in hashes:
        print("compile_failed: built executable matches reference hash", file=sys.stderr)
        return fail_all(expected, "disqualified: executable matches reference hash", report_path)

    stashed = Path(tempfile.mkdtemp(prefix="pb-stash-")) / "executable"
    shutil.copy2(exe, stashed)
    stashed.chmod(0o755)

    blobs_dir = vdir / "blobs"
    cases: list[dict] = []
    passed_count = 0
    total_count = 0

    for branch, test_names in expected.items():
        tar_path = blobs_dir / f"{branch}.tar.gz"
        if not tar_path.is_file():
            print(f"verifier error: missing blob {tar_path}", file=sys.stderr)
            return 2

        # Snapshot current workspace (without .git/eval) into a scratch dir for this branch
        # so branches don't pollute each other while keeping build artifacts.
        with tempfile.TemporaryDirectory(prefix=f"pb-{branch}-") as tmp:
            run_dir = Path(tmp) / "workspace"
            shutil.copytree(
                WORKSPACE,
                run_dir,
                symlinks=True,
                ignore=shutil.ignore_patterns(".git", "eval"),
            )
            with tarfile.open(tar_path, "r:gz") as tf:
                tf.extractall(run_dir)
            target_exe = run_dir / "executable"
            if target_exe.exists() or target_exe.is_symlink():
                target_exe.unlink()
            shutil.copy2(stashed, target_exe)
            target_exe.chmod(0o755)

            run_sh = run_dir / "eval" / "run.sh"
            if not run_sh.is_file():
                for name in test_names:
                    total_count += 1
                    cases.append({
                        "suite": branch,
                        "name": name,
                        "status": "failed",
                        "message": "missing eval/run.sh",
                    })
                continue

            text = run_sh.read_text().replace(
                "--timeout-method=thread", "--timeout-method=signal"
            )
            run_sh.write_text(text)
            run_sh.chmod(0o755)

            run_env = dict(env)
            run_env["PYTEST_ADDOPTS"] = "--max-worker-restart=4"
            try:
                subprocess.run(
                    ["/bin/bash", str(run_sh)],
                    cwd=run_dir,
                    env=run_env,
                    stdout=subprocess.PIPE,
                    stderr=subprocess.STDOUT,
                    text=True,
                    timeout=600,
                )
            except subprocess.TimeoutExpired:
                print(f"branch {branch}: timed out", file=sys.stderr)

            parsed = parse_junit(run_dir / "eval" / "results.xml")
            for name in test_names:
                total_count += 1
                got = parsed.get(name)
                if got is None:
                    cases.append({
                        "suite": branch,
                        "name": name,
                        "status": "failed",
                        "message": "not run",
                    })
                else:
                    status, message = got
                    if status == "passed":
                        passed_count += 1
                    elif status == "skipped":
                        status = "failed"
                        message = message or "skipped"
                    cases.append({
                        "suite": branch,
                        "name": name,
                        "status": status,
                        "message": message,
                    })

    write_report(report_path, cases)
    print(f"ProgramBench: passed {passed_count}/{total_count} tests across {len(expected)} branches")
    return 0 if passed_count == total_count else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else ""))

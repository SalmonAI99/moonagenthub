"""Upstream output.json + config.json -> MoonHarbor tests.json (version 1).

One entry per required test: suite "fail_to_pass" or "pass_to_pass", status
"passed" only if upstream's parser reported it PASSED, as upstream grades.
"""
import ast
import json
import sys


def tests(value):
    if isinstance(value, list):
        return value
    if isinstance(value, str):
        try:
            return json.loads(value)
        except json.JSONDecodeError:
            try:
                return ast.literal_eval(value)
            except (ValueError, SyntaxError):
                return []
    return []


def main(output, config, report):
    with open(output) as f:
        results = json.load(f)
    with open(config) as f:
        cfg = json.load(f)
    status = {}
    for t in results.get("tests", []):
        status.setdefault(t.get("name", ""), []).append(t.get("status", ""))
    cases, seen = [], set()
    for suite in ("fail_to_pass", "pass_to_pass"):
        for name in tests(cfg.get(suite, [])):
            if name in seen:
                continue
            seen.add(name)
            got = status.get(name)
            ok = got is not None and "PASSED" in got
            message = "" if ok else ("not run" if got is None else ",".join(got))
            cases.append({"suite": suite, "name": name,
                          "status": "passed" if ok else "failed",
                          "message": message})
    with open(report, "w") as f:
        json.dump({"version": 1, "tests": cases}, f)


if __name__ == "__main__":
    main(*sys.argv[1:4])

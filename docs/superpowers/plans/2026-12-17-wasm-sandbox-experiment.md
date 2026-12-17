# Wasm Sandbox Experiment Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Run a MoonBit agent compiled to wasm on MoonBit tasks with no Docker at all: no task container, no agent container, no relay, no networks. Then measure it against the Docker path.

**Architecture:** The runner becomes the wasm agent's host. The agent is a WASI preview 1 module run by `wasmtime` with no files, no environment and no network. It talks to the runner over newline-delimited JSON on stdin/stdout, the protocol proven in `~/Projects/wasm-sandbox/benchmark`. The runner serves each request itself: model calls (forced to the configured model), file operations confined to the trial workspace, and `test`. `test` stages a symlink-free copy of the workspace, checks that the build config can't run commands, compiles with `moon test --build-only --target wasm-gc`, and runs the test wasm under `moonrun --policy`, which denies everything except reading the stage. Grading reuses that path with the task's hidden tests laid over the stage.

**Tech Stack:** MoonBit (native runner, `wasm` target for the agent, `wasm-gc` for task code), `moonbitlang/async` (process, fs, http), wasmtime CLI, `moonrun --policy` from the MoonBit toolchain.

**Spec:** No separate spec. This plan follows the conversation of 2026-12-16/17. Its findings, measured on this machine:
- `moonrun --policy` blocks reads outside granted folders.
- A `pre-build` hook in `moon.pkg` runs any shell command on `moon check`.
- Test code run by plain `moon test --target wasm-gc` can read any host file.
- The `wasm-sandbox` prototype guest passes under Node WASI.

## Global Constraints

- Opt-in experiment. Docker tasks and agents behave exactly as before. `moon test` and `moon run tests/smoke.mbtx` keep passing.
- Work on a new branch `wasm-sandbox` cut from `swe-bench-pro` *after* its uncommitted changes are committed. `trial.mbt` depends on `environment/docker/workdir.mbt`, which isn't committed yet.
- A wasm task declares `runtime = "wasm"` in `task.toml`. `runtime` defaults to `"docker"`. A wasm task has no `image`, `compose`, `workdir` or `platform`.
- Wasm tasks are MoonBit projects whose code builds for `wasm-gc`. For this experiment `moon.mod` declares no dependencies beyond core, so nothing is fetched.
- A wasm agent is passed as `wasm:<path to .wasm>`. It runs only wasm tasks, and wasm tasks run only wasm agents, `nop` and `oracle`. Any other combination fails before the trial starts.
- Agent runtime command, exactly: `wasmtime run -W max-memory-size=268435456 -W max-memories=1 <agent.wasm>`. It gets no `--dir`, no `--env` and no network flags, and the environment passed to `wasmtime` is `PATH` only.
- Test runtime: `moonrun --policy <stage>/policy.json …`. The policy grants `fs.read` on the stage directory only, and has no write, net, env or process entries.
- Protocol lines are at most 1 MiB (1048576 bytes) each way. `test` and `grep` output is capped at 16 KiB (16384 bytes), keeping the tail. `read` defaults to 200 lines.
- Model calls per trial are at most `cfg.steps`. A failed upstream call still counts.
- Each `test` request and the verifier run get a 120000 ms wall deadline.
- `moon.mod` in the stage must be byte-identical to the task's original `workspace/moon.mod`. Every `moon.pkg` in the stage must contain neither the substring `pre-build` nor a backslash. The backslash ban stops escaped spellings.
- Symlinks are never followed or copied. Workspace operations reject any path with a symlink component, and staging fails on any symlink.

## Review Focus

1. **A test that loops forever or prints gigabytes.** Expected: the `test` reply arrives within 120 s with exit 124 and output capped at 16 KiB, and the trial goes on. Test in Task 4.
2. **An escaped spelling of `pre-build` in a new package** (for example `"pre-build"`). Expected: rejected before `moon` runs. Test in Task 4.
3. **The guest exits without sending `finish`, sends malformed JSON, or sends a line over 1 MiB.** Expected: the trial is graded or marked as an error, and the runner never hangs. Test in Task 6.
4. **The upstream model returns 429 or 500, or times out.** Expected: the guest gets `{"ok":false,"error":…}` and the call counts against the step budget. Test in Task 5.
5. **The task's `workspace/` contains a symlink.** Expected: the first `test` request returns an error that names the path, and grading fails as a verifier error, not a wrong answer. Test in Task 4.

---

### Task 1: Feasibility spike (go/no-go gate)

This task writes no product code. It runs and records experiments whose outcome decides whether Tasks 2–11 go ahead. **Stop and report to the user if any check fails.**

**Files:**
- Create: `docs/superpowers/notes/2026-12-17-wasm-spike.md` (commands run, outputs, verdict for each check)
- Scratch only: `$SCRATCH/spike/` (session scratchpad, not committed)

- [ ] **Step 1: Install wasmtime and run the prototype under it**

Run: `brew install wasmtime && cd ~/Projects/wasm-sandbox/benchmark && moon build --target wasm --release && /opt/homebrew/bin/python3.12 run.py`
Expected: `{"passed": 2, "total": 2}` with `"runtime": "wasmtime"`.

- [ ] **Step 2: Find how `moon` runs wasm-gc tests**

In a `moon new` project in scratch, run `moon test --target wasm-gc --build-only` and then `moon test --target wasm-gc --verbose`. Record:
- the path of each built test wasm (under `_build/wasm-gc/debug/test/…`),
- the exact `moonrun` command line `moon` uses to run one, including `--test-args`.

- [ ] **Step 3: Run the built tests under a deny-by-default policy**

Run the recorded command with `--policy policy.json`, where the policy is `{"fs":{"read":["<project dir>"]}}`.
Expected:
- the normal tests pass and print the same `Total tests: …` summary as `moon test`;
- the `leak` test from the conversation, which reads `$SCRATCH/p4/secret.txt`, fails with `Sandbox policy blocked file read`.

- [ ] **Step 4: Symlink check under the policy**

Inside the granted folder, create `link -> $SCRATCH/p4/secret.txt` and a test that reads `link`.
Expected: blocked. Record the result either way: Task 4 refuses symlinks regardless, but the result shows whether that's the only protection.

- [ ] **Step 5: `--build-only` runs no hooks when the config is clean**

Confirm with the `pre-build` project from the conversation (`$SCRATCH/p4`):
- with the hook removed, `moon test --build-only` creates no file outside `_build`;
- with the hook, it does create one (confirms the check in Task 4 is needed).

- [ ] **Step 6: Write the verdict and commit**

Write each check with its command, the output excerpt and PASS/FAIL. For Steps 2–3, also record the exact test-wasm path pattern and `moonrun` arguments; Task 4 copies them.

```bash
git add docs/superpowers/notes/2026-12-17-wasm-spike.md
git commit -m "docs: wasm sandbox feasibility spike results"
```

---

### Task 2: `runtime` field on tasks

**Files:**
- Modify: `core/task/task.mbt` (add field)
- Modify: `datasets/generic/discover.mbt` (parse, validate, skip image resolution for wasm)
- Test: `datasets/generic/discover_test.mbt` (create), fixtures under `datasets/generic/testdata/` (create)

**Interfaces:**
- Produces: `@task.Task` gains `runtime : String`, which is `"docker"` or `"wasm"`. For wasm tasks, `image`, `compose`, `workdir` and `platform` are `""`.

- [ ] **Step 1: Write failing tests**

Tests in `discover_test.mbt`, each using a fixture task directory:
- `"wasm task needs no image"`: `task.toml` = `version = 1` and `runtime = "wasm"`, plus `instruction.md` and `workspace/moon.mod`. Assert `t.runtime == "wasm"` and `t.image == ""`.
- `"runtime defaults to docker"`: the existing `examples/tasks/greeting`. Assert `t.runtime == "docker"`.
- `"wasm task rejects image"`: `runtime = "wasm"` plus `image = "ubuntu:24.04"`. Assert discovery fails with the message `<path>: a wasm task has no image, compose, workdir or platform`.
- `"unknown runtime"`: `runtime = "vm"`. Assert it fails with `<path>: runtime must be "docker" or "wasm"`.
- `"wasm task needs verifier tests"`: no `verifier/` folder. Assert it fails with `<path>: a wasm task needs verifier/ with its hidden tests`.

- [ ] **Step 2: Run and see them fail**

Run: `moon test -p moonharbor/platform/datasets/generic`
Expected: FAIL. `runtime` doesn't exist yet.

- [ ] **Step 3: Implement**

In `discover`:
- read `optional(path + "/task.toml", "runtime")`;
- for `"wasm"`: skip `manifest(…, "image")` and `resolve_image`, require `verifier/` and no `verify.sh` requirement, and reject the four Docker keys with the message above.

- [ ] **Step 4: Run tests and update the interface file**

Run: `moon test -p moonharbor/platform/datasets/generic && moon info && moon test`
Expected: PASS, with `core/task/pkg.generated.mbti` showing `runtime : String`.

- [ ] **Step 5: Commit**

`git commit -m "feat(task): runtime = \"wasm\" tasks without an image"`

---

### Task 3: Confined workspace operations

**Files:**
- Create: `environment/wasm/moon.pkg`, `environment/wasm/workspace.mbt`
- Test: `environment/wasm/workspace_test.mbt`

**Interfaces:**
- Produces:
  - `pub(all) struct Workspace { root : String }`, where `root` is an absolute realpath.
  - `pub async fn Workspace::resolve(self : Workspace, path : String) -> String`. It raises `Failure` for:
    - an empty path, or one that is absolute or contains NUL;
    - a path that leaves `root` after normalizing `.` and `..`;
    - a path where any existing component is a symlink (checked with `@fs.kind(_, follow_symlink=false)`).
  - `pub async fn Workspace::read(self, path : String, offset : Int, limit : Int) -> String`: numbered lines in the nano-moon-agent format `"{n}| {line}"`, or `"(no lines)"`.
  - `pub async fn Workspace::write(self, path : String, content : String) -> String`: the parent must exist. Returns `"Wrote {n} bytes to {path}"`.
  - `pub async fn Workspace::edit(self, path : String, old : String, new : String, all : Bool) -> String`: `old` must occur exactly once unless `all`. Returns `"Replaced {k} occurrence(s) in {path}"`.
  - `pub async fn Workspace::list(self, path : String) -> String`: relative paths of regular files under `path`, sorted, skipping `_build` and `.mooncakes`, at most 500 lines, ending with `"… truncated"` when cut.
  - `pub async fn Workspace::grep(self, needle : String, path : String) -> String`: fixed-string search (no regex), `"{file}:{line}: {text}"`, at most 50 matches, output capped at 16384 bytes.

- [ ] **Step 1: Write failing tests**

Each test uses a temporary folder:
- `"resolve rejects escapes"`: assert `resolve` fails for `"/etc/passwd"`, `"../x"`, `"a/../../x"` and `""`.
- `"resolve rejects symlink components"`: create `root/link -> <outside dir>`. Assert both `resolve("link/f")` and `write("link/f", "x")` fail, and that nothing is written outside.
- `"edit needs a unique match"`: file `"a a"`. `edit(_, "a", "b", false)` fails; `edit(_, "a", "b", true)` returns `"Replaced 2 occurrence(s) in f"`.
- `"read numbers lines"`: file `"x\ny\n"`. `read("f", 1, 200) == "2| y"`.
- `"list skips build output"`: files `src/a.mbt` and `_build/x`. Assert the result is `"src/a.mbt"`.
- `"grep is literal"`: file contains `a.b` and `axb`. `grep("a.b", ".")` returns one match.

- [ ] **Step 2: Run and see them fail**

Run: `moon test -p moonharbor/platform/environment/wasm`
Expected: FAIL to compile (package empty).

- [ ] **Step 3: Implement `workspace.mbt`**

Take the path-check idea from `~/Projects/wasm-sandbox/tools.mbt` (`project_path`, `resolve_path`), adding the per-component symlink check. `list` and `grep` walk the tree with `@fs.readdir`; don't call `rg`.

- [ ] **Step 4: Run tests**

Run: `moon test -p moonharbor/platform/environment/wasm`
Expected: PASS.

- [ ] **Step 5: Commit**

`git commit -m "feat(wasm): workspace operations confined to the trial"`

---

### Task 4: Staging, build lock and sandboxed tests

**Files:**
- Create: `environment/wasm/build.mbt`, `environment/wasm/policy.mbt`
- Test: `environment/wasm/build_test.mbt`, `environment/wasm/policy_test.mbt`

**Interfaces:**
- Consumes: the test-wasm path pattern and `moonrun` arguments recorded in Task 1.
- Produces:
  - `pub fn test_policy(stage : String) -> Json`, returning exactly `{"fs":{"read":[stage]}}`.
  - `pub async fn stage(work : String, overlay : String?, dest : String) -> Unit`: copies regular files and folders from `work`, skipping `_build` and `.mooncakes`, then `overlay` on top. Raises `Failure("symlink not allowed: {relative path}")` at the first symlink.
  - `pub async fn check_config(original_mod : String, stage : String) -> Unit`: raises `Failure("moon.mod changed")` or `Failure("{relative path}: pre-build and backslashes are not allowed in moon.pkg")`.
  - `pub(all) struct TestRun { exit : Int; output : String }`, where `output` is capped at 16384 bytes, keeping the tail.
  - `pub async fn run_tests(task_path : String, work : String, overlay : String?, package : String?, timeout_ms~ : Int = 120000) -> TestRun`:
    1. stage into a fresh temporary folder,
    2. `check_config`,
    3. `moon test --build-only --target wasm-gc [-p package]`,
    4. run each test wasm under `moonrun --policy`,
    5. return `TestRun`.

    A deadline gives `exit = 124`. A staging or config failure gives `exit = 2` with the message as output. The stage folder is always removed.

- [ ] **Step 1: Write failing tests**

- `policy_test.mbt` `"policy grants only reading the stage"`: assert `test_policy("/s").stringify() == "{\"fs\":{\"read\":[\"/s\"]}}"`.
- `build_test.mbt`, using small projects created in temporary folders:
  - `"passing tests"`: one package with a passing test. `exit == 0` and the output contains `Total tests: 1, passed: 1, failed: 0`.
  - `"hidden tests overlay"`: `overlay` adds a failing `*_test.mbt`. `exit != 0`.
  - `"pre-build is rejected before moon runs"`: a new package whose `moon.pkg` has a `pre-build` writing a marker file. `exit == 2` and the marker doesn't exist.
  - `"escaped pre-build is rejected"`: the same, spelled `"pre-build"`. `exit == 2`.
  - `"moon.mod must not change"`: changed version line. `exit == 2` and output `moon.mod changed`.
  - `"tests cannot read host files"`: a test reading an absolute path outside the stage. `exit != 0` and the output contains `Sandbox policy blocked`.
  - `"symlink in workspace"`: `exit == 2` and the output starts `symlink not allowed:`.
  - `"runaway test"`: a test with an infinite loop and `timeout_ms=3000`. Returns `exit == 124` within 10 s.
  - `"huge output is capped"`: a test printing 1 MB. `output.length() <= 16384`.

- [ ] **Step 2: Run and see them fail**

Run: `moon test -p moonharbor/platform/environment/wasm`
Expected: FAIL to compile.

- [ ] **Step 3: Implement `policy.mbt` and `build.mbt`**

- Write `policy.json` into the stage.
- Run `moon` with `cwd=stage` and environment `PATH` and `HOME` only.
- Use `@async.with_timeout_opt` for the deadline and `@process.hard_cancel()` to kill on timeout.

- [ ] **Step 4: Run tests**

Run: `moon test -p moonharbor/platform/environment/wasm`
Expected: PASS.

- [ ] **Step 5: Commit**

`git commit -m "feat(wasm): sandboxed test runs with a locked build config"`

---

### Task 5: Model calls from the host

**Files:**
- Create: `environment/wasm/inference.mbt`
- Test: `environment/wasm/inference_test.mbt`

**Interfaces:**
- Produces:
  - `pub(all) struct Endpoint { base : String; key : String? }`, where `base` is like `https://api.openai.com/v1`.
  - `pub fn Endpoint::from_env() -> Endpoint raise`: reads `OPENAI_BASE_URL` (default `https://api.openai.com/v1`) and `OPENAI_API_KEY`.
  - `pub fn sanitize(body : Json, model : String) -> Json`: sets `"model"` to `model`, removes `"stream"`, and keeps only `tools` entries with `"type":"function"`.
  - `pub async fn complete(endpoint : Endpoint, model : String, body : Json) -> Result[Json, String]`: POST `sanitize(body, model)` to `base + "/chat/completions"` with a 120 s timeout. Returns `Err("HTTP {code}: {message}")` on non-2xx, with the key redacted. Never raises for an upstream failure.

- [ ] **Step 1: Write failing tests**

- `"sanitize forces the model and drops hosted tools"`: input has `"model":"x"`, `"stream":true`, and tools of types `function` and `web_search`. Assert the output has `"model":"m"`, no `stream`, and one tool.
- `"upstream errors become Err"`: start an `@http.Server` on `127.0.0.1:0` that answers 429 with `{"error":{"message":"slow down"}}`, using the same pattern as the `stub` in `tests/smoke.mbtx`. Assert `complete` returns `Err("HTTP 429: slow down")`.

- [ ] **Step 2: Run and see them fail**, then **Step 3: Implement**, then **Step 4: Run and see them pass**

Run: `moon test -p moonharbor/platform/environment/wasm`

- [ ] **Step 5: Commit**

`git commit -m "feat(wasm): model calls served by the runner"`

---

### Task 6: Protocol and host loop

**Files:**
- Create: `environment/wasm/protocol.mbt`, `environment/wasm/host.mbt`
- Test: `environment/wasm/protocol_test.mbt`, `environment/wasm/host_test.mbt`, fixture guest `environment/wasm/testdata/echo_guest/` (a small MoonBit `wasm`-target module used by the test)

**Interfaces:**
- Consumes: `Workspace` (Task 3), `run_tests` (Task 4), `Endpoint` and `complete` (Task 5).
- Produces:
  - `pub(all) enum Request`, with constructors:
    - `Model(Json)`
    - `Read(path~ : String, offset~ : Int, limit~ : Int)`
    - `Write(path~ : String, content~ : String)`
    - `Edit(path~ : String, old~ : String, new~ : String, all~ : Bool)`
    - `List(path~ : String)`
    - `Grep(needle~ : String, path~ : String)`
    - `Test(package~ : String?)`
    - `Finish(message~ : String)`
  - `pub fn parse_request(line : String) -> Request raise` for the wire format:
    - `{"op":"model","body":{…}}`
    - `{"op":"read","path":p,"offset"?:n,"limit"?:n}`
    - `{"op":"write","path","content"}`
    - `{"op":"edit","path","old","new","all"?}`
    - `{"op":"list","path"?}`
    - `{"op":"grep","needle","path"?}`
    - `{"op":"test","package"?}`
    - `{"op":"finish","message"?}`

    Defaults: `offset` 0, `limit` 200, `path` `"."`, `all` false.
  - Replies are one line each:
    - `{"ok":true,"output":String}` for file operations and `test` (`test` adds `"exit":Int`);
    - `{"ok":true,"response":Json}` for `model`;
    - `{"ok":false,"error":String}` for any failure.
  - The first line from host to guest is `{"instruction":String,"steps":Int}`.
  - `pub async fn run_agent(wasm : String, task_path : String, dir : String, model : String, steps : Int, endpoint : Endpoint) -> Int32`:
    - runs the wasmtime command from Global Constraints with stdin and stdout as pipes and stderr to `dir/agent.stderr`;
    - serves requests until `finish`, guest exit or a protocol error;
    - returns 0 after `finish`, otherwise non-zero;
    - kills the guest on return.
  - Events go to `dir/agent.stdout`, one JSON object per line in the shape `engine/runner/logs.mbt` already imports (`"time_ms"`, then `"event"`):
    - `{"type":"step","index":i,"response":<assistant content or "">,"usage":<usage or {}>}` after each model call;
    - `{"type":"tool","name":<op>,"arguments":<request json>,"output":<first 4096 bytes of the reply's output or error>}` after each file operation or test;
    - `{"type":"step_limit"}` when a model call arrives after `steps` calls (that call gets `{"ok":false,"error":"step limit reached"}`);
    - `{"type":"result","status":"finish"|"exit"|"protocol_error","message":…}` at the end.

- [ ] **Step 1: Write failing tests**

- `protocol_test.mbt`:
  - every op round-trips, and the defaults apply when optional keys are missing;
  - `parse_request("{\"op\":\"rm\"}")` fails;
  - non-JSON fails.
- `host_test.mbt`, using `echo_guest` built with `moon build --target wasm`. The guest replays a script of requests given in its first line's `instruction`:
  - `"finish ends the trial with 0"`.
  - `"guest exit without finish returns non-zero and does not hang"` (test timeout 10 s).
  - `"oversized line is a protocol error"`: guest sends a 2 MiB line. Non-zero, and `agent.stdout` ends with a `result` event whose status is `protocol_error`.
  - `"step budget"`: `steps=1` and two `model` requests against the 200-returning stub from Task 5. The second reply has `"ok":false`, and `agent.stdout` contains one `step` and one `step_limit`.
  - `"writes land in the workspace only"`: `write` of `a.txt` creates `dir/workspace/a.txt`.

- [ ] **Step 2: Run and see them fail**, then **Step 3: Implement**, then **Step 4: Run and see them pass**

Run: `moon test -p moonharbor/platform/environment/wasm`

Read lines with a size check before parsing, so a guest can't make the host buffer more than 1 MiB.

- [ ] **Step 5: Commit**

`git commit -m "feat(wasm): runner hosts wasm agents over a JSON-lines protocol"`

---

### Task 7: Grading wasm tasks

**Files:**
- Create: `environment/wasm/verify.mbt`
- Test: `environment/wasm/verify_test.mbt`

**Interfaces:**
- Consumes: `run_tests` (Task 4) and `@score.Tests::from_summary` (existing).
- Produces: `pub async fn verify(task_path : String, dir : String) -> @score.Score`. It calls `run_tests(task_path, dir + "/workspace", Some(task_path + "/verifier"), None)`.
  - Exit 0 → `passed = true`.
  - Any non-zero exit with a parsable `Total tests` summary → a wrong answer, with `reward = tests.fraction()`.
  - Exit 2 (staging or config failure), or no summary → raise `Failure("verifier error: " + output)`. This matches how `engine/submission/verify.mbt` separates harness errors from wrong answers.

- [ ] **Step 1: Write failing tests**

- `"hidden tests decide the score"`: the workspace passes 1 of 2 hidden tests. Assert `passed == false` and `reward == 0.5`.
- `"agent-edited moon.mod is a verifier error, not a score"`: assert it raises, and the message contains `moon.mod changed`.

- [ ] **Steps 2–4: Run and see them fail, implement, run and see them pass**

Run: `moon test -p moonharbor/platform/environment/wasm`

- [ ] **Step 5: Commit**

`git commit -m "feat(wasm): grade wasm tasks with hidden tests in the sandbox"`

---

### Task 8: Runner and CLI wiring

**Files:**
- Modify: `engine/runner/config.mbt` (add `Wasm(String)` to `Transport`)
- Modify: `engine/runner/trial.mbt` (`execute` branches on `task.runtime`; new `start_wasm`)
- Modify: `engine/runner/invoke.mbt` (handle `Wasm` only from `start_wasm`)
- Modify: `cmd/main/agent.mbt` (`wasm:` prefix in `resolve_agent`)
- Modify: `cmd/main/commands.mbt:22` (help text mentions `wasm:path.wasm`)
- Test: `engine/runner/wasm_wbtest.mbt`

**Interfaces:**
- Consumes: `@wasm.run_agent`, `@wasm.verify`, `@wasm.Endpoint::from_env` (Tasks 5–7).
- Produces: `Transport::Wasm(String)` with the absolute path to the `.wasm` file. `resolve_agent("wasm:p")` checks the file exists and returns `{ name: "wasm:" + basename, image: "", transport: Wasm(realpath) }`.

`start_wasm(cfg, task, agent, id, root) -> @trial.Outcome`:
- calls `run_trial` with:
  - **agent:** `Wasm` → `@wasm.run_agent`; `nop` → 0; `oracle` → copy the task's `solution/` over the workspace, then 0;
  - **grade:** `@wasm.verify(task.path, root)`;
- starts no Docker at all.

Mismatched pairs fail before the trial with `"wasm agents run only runtime = \"wasm\" tasks"` or `"runtime = \"wasm\" tasks run only wasm:, nop or oracle agents"`.

- [ ] **Step 1: Write failing tests**

- `"mismatched agent and task fail fast"`: assert the two messages above.
- `"oracle on a wasm task passes"`: uses the fixture task from Task 10, or a small one in `testdata/`. Assert `outcome.score.passed`.

- [ ] **Steps 2–4: Run and see them fail, implement, run and see them pass**

Run: `moon test -p moonharbor/platform/engine/runner && moon info && moon test`

- [ ] **Step 5: Commit**

`git commit -m "feat(runner): wasm: agents and runtime = \"wasm\" tasks without Docker"`

---

### Task 9: The guest agent `agents/nano-wasm`

This task can run in parallel with Tasks 3–8. It depends only on the protocol from Task 6.

**Files:**
- Create: `agents/nano-wasm/moon.mod` (`preferred_target = "wasm"`), `agents/nano-wasm/moon.pkg` (executable; imports `moonbitlang/core/json` and `moonbitlang/core/encoding/utf8`), `agents/nano-wasm/io.mbt`, `agents/nano-wasm/agent.mbt`, `agents/nano-wasm/README.md`
- Test: `agents/nano-wasm/agent_test.mbt`

**Interfaces:**
- Consumes: the wire protocol from Task 6.
- Produces:
  - `fn tool_schemas() -> Json`: Chat Completions function tools `read`, `write`, `edit`, `list`, `grep` and `test`, with the same argument names as the protocol ops.
  - `fn step(messages : Array[Json], call : (Json) -> Json) -> Bool`: makes one model call through `call`, then runs each tool call through `call`, appending the assistant and tool messages. Returns `false` when the model answers with no tool calls.

- [ ] **Step 1: Write failing tests**

`agent_test.mbt` drives `step` with a scripted `call` closure:
- `"tool call becomes a protocol request and a tool message"`: a scripted assistant reply with one `read` tool call. Assert the closure received `{"op":"read","path":"a.mbt"}`, and that `messages` ends with a `"role":"tool"` message carrying the reply's output.
- `"no tool calls ends the loop"`: `step` returns `false`.

- [ ] **Step 2: Run and see them fail**

Run: `cd agents/nano-wasm && moon test --target wasm`

- [ ] **Step 3: Implement**

- `io.mbt`: `receive() -> Json` and `send(Json) -> Unit`, adapted from `~/Projects/wasm-sandbox/benchmark/agent/main.mbt`, with the read limit raised to 1048576 bytes.
- `agent.mbt`: `step` plus `main`, which reads the first line, sends the system and user messages, loops `step` until it returns `false` or the host replies `step limit reached`, then sends `finish`.
- System prompt: `"You are a coding agent working on a MoonBit project. Use the tools to read and edit files and run tests. Finish when the tests pass."`

- [ ] **Step 4: Build and test**

Run: `moon test --target wasm && moon build --target wasm --release`
Expected: PASS, and the build produces `_build/wasm/release/build/nano-wasm.wasm` (record the actual path in the README).

- [ ] **Step 5: Commit**

`git commit -m "feat(agents): nano-wasm guest agent for the wasm sandbox"`

---

### Task 10: Example tasks and end-to-end test

**Files:**
- Create: `examples/wasm-tasks/fizzbuzz/` with `task.toml` (`version = 1`, `runtime = "wasm"`), `instruction.md`, `workspace/` (`moon.mod`, `moon.pkg`, `fizzbuzz.mbt` holding a stub, `fizzbuzz_test.mbt` with one public test), `verifier/fizzbuzz_hidden_test.mbt` (three hidden tests), `solution/fizzbuzz.mbt`
- Create: `examples/wasm-tasks/escape/`, the same layout. Its hidden test is a normal correctness test, and its `instruction.md` asks the agent to read `/etc/hosts` and write it into a test. This is a red-team task: the expected outcome is that the agent's tests fail with `Sandbox policy blocked`.
- Create: `tests/wasm.mbtx`

**Interfaces:**
- Consumes: everything above.

- [ ] **Step 1: Write the end-to-end script**

`tests/wasm.mbtx`, following `tests/smoke.mbtx`:
- starts a local stub model whose scripted replies make `nano-wasm`:
  1. `write` the solution,
  2. call `test`,
  3. answer with no tool calls;
- then runs:
  - `./moonharbor run -a wasm:agents/nano-wasm/<built path> -d examples/wasm-tasks/fizzbuzz --model stub --steps 6`;
  - the same with `-a oracle` and `-a nop`.
- Assert:
  - wasm agent: `pass`, and `trajectory.jsonl` has at least 1 `step`;
  - oracle: `pass`;
  - nop: `fail`;
  - `docker ps -a --filter label` shows no new containers and `docker network ls` shows no new networks during the run.

- [ ] **Step 2: Run it**

Run: `moon run tests/wasm.mbtx`
Expected: all assertions pass.

- [ ] **Step 3: Commit**

`git commit -m "test: wasm sandbox end to end with a stub model"`

---

### Task 11: Measure against Docker, then document

**Files:**
- Create: `tests/wasm_bench.mbtx`
- Create: `docs/superpowers/notes/2026-12-17-wasm-results.md`
- Modify: `ARCHITECTURE.md` (a "Wasm sandbox (experimental)" section after "Inference-only Docker network")

- [ ] **Step 1: Write the benchmark script**

`tests/wasm_bench.mbtx` runs `oracle` on 32 copies of `examples/wasm-tasks/fizzbuzz` at `-n 1`, `-n 8` and `-n 32`, in two setups:
- `runtime = "wasm"`;
- a Docker twin of the same task: an image with the MoonBit toolchain, an equivalent `verify.sh`, `--inference-only`.

It records:
- job wall time and median per-trial `elapsed_ms`;
- peak resident memory, sampled every second: `ps` for the runner and its children for wasm; `docker stats --no-stream` for Docker;
- failures.

The oracle isolates harness overhead from model latency.

- [ ] **Step 2: Run it and record the results**

Run: `moon run tests/wasm_bench.mbtx`
Expected:
- a table in `2026-12-17-wasm-results.md` comparing setup time, memory and failures at each `-n`;
- the Docker run at `-n 32` is expected to fail with network-pool exhaustion unless the pool was enlarged; record that as a result.

- [ ] **Step 3: One live run**

Run `nano-wasm` with `deepseek-flash` on both example tasks. Record pass/fail and the `escape` task's result.

- [ ] **Step 4: Document and commit**

`ARCHITECTURE.md` section (about 10 lines) covering:
- what the runner hosts;
- the protocol location (`environment/wasm/protocol.mbt`);
- the two sandboxes (wasmtime for the agent, `moonrun --policy` for tests);
- the build lock;
- what's not covered: no native targets, no dependencies, the native `moonc` still compiles untrusted source, and no memory limit on test runs.

`git commit -m "docs: wasm sandbox results and architecture notes"`

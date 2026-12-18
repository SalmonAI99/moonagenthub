# MoonHarbor

MoonHarbor benchmarks autonomous programs. It prepares a fresh workspace, **invokes the agent once**, waits for it to exit, and grades the files it leaves behind. The agent owns inference, tools, memory and stopping. No SDK, JSON replies or per-step callbacks are required.

New to the codebase? See the [execution flow and source map](ARCHITECTURE.md) to follow a job from CLI arguments to verified results.

## Quick start

Use a current native MoonBit toolchain, a local Docker daemon and a Unix host. Run from the repository root. These commands require no model:

```sh
# Build once for the demo agent and the intervals exercise.
docker build --target toolchain -f environment/docker/native.Dockerfile -t moonharbor-toolchain:local environment/docker
./moonharbor compare --agent oracle --agent nop --dataset examples/tasks -n 4
./moonharbor run --agent examples/agent --dataset examples/tasks
./moonharbor view
```

`view` starts the [MoonHarbor Hub](#results-hub-view-and-upload) at http://127.0.0.1:8080. `oracle` runs the task author's `solution.sh`, while `nop` leaves the workspace untouched. The MoonBit script in `examples/agent/agent.mbtx` solves both demo tasks without a protocol or SDK.

## Terminal CLI

```sh
./moonharbor --help
./moonharbor run --help               # defaults and command-specific options
./moonharbor help init agent
./moonharbor schema                   # JSON description of the command tree
./moonharbor completion zsh           # also bash or fish
./moonharbor run -a oracle -d examples/swe -n 1
./moonharbor jobs                     # newest first
./moonharbor show                     # latest job, including trial IDs
./moonharbor show <job-id>            # or pass a job directory
./moonharbor trace <trial-id>         # look up the trial across saved jobs
./moonharbor trace --job <job-id>     # single-trial jobs only
./moonharbor view                     # results hub over every local job
./moonharbor view <job-id> --static   # single-file HTML report
./moonharbor upload <job-id>          # trajectories to Hugging Face, pull request to the registry
```

The CLI uses [mizchi/admiral 0.1.3](https://mooncakes.io/docs/mizchi/admiral@0.1.3) for its command definitions, schema and shell completions. To use completions, put this checkout on `PATH` and load the generated script for your shell (e.g. `source <(moonharbor completion bash)` in Bash). Run commands from the project root.

`trace` with no arguments uses the latest job if it has one trial. Use `show` to select an ID for multi-trial runs. `jobs`, `show`, and `trace` accept `--json` for scripts. `trace --json` returns the original event records as an array. These commands read `MOONHARBOR_JOBS` (default `.moonharbor/jobs`) and require no inference or Docker daemon. Evaluation flags also accept `-a` (agent), `-d` (dataset), `-m` (model), `-n` (concurrency).

## Bring an existing agent

Agents run in separate Docker containers by default. Pass an image, source directory, `mini-swe`, `react` (Mini-SWE alias), `openseek`, `codex`, `claude-code` (alias `claude`) or `pi`. `docker:<directory>` is equivalent to a bare source directory. The built-in baselines need no agent process: `oracle` runs the solution in the task container and `nop` does nothing.

To opt into **trusted host execution** explicitly:

```sh
./moonharbor run --agent local:examples/moonagent --dataset examples/tasks/greeting
./moonharbor run --agent exec:./my-agent --dataset examples/tasks/greeting
```

`exec:` takes an executable path, not a shell command. The program runs in a fresh working directory with **no arguments** and stdin closed. Use an executable wrapper if your agent needs arguments:

```sh
#!/bin/sh
exec my-coding-cli --instruction "$MOONHARBOR_INSTRUCTION" --workspace "$PWD"
```

The runner sets the following environment variables:

| Variable | Meaning |
| --- | --- |
| `MOONHARBOR_INSTRUCTION` | Absolute path to the task's `instruction.md` |
| `MOONHARBOR_TRIAL` | Unique trial identifier |
| `MOONHARBOR_MODEL` | `--model` value, if provided |
| `MOONHARBOR_STEPS` | `--steps` hint, default 20; enforcement belongs to the agent |
| `MOONHARBOR_TASK_CONTAINER` | Host agents only: running task container with the same workspace at `/work` |

Exit 0 when finished. A zero exit is not a pass: only the task verifier grades the work. Nonzero exit and timeout are harness errors. The CLI exits nonzero for harness errors, but not for wrong answers. `--timeout` is the whole-trial budget in seconds (default 120, excluding agent builds); `-n` limits concurrent trials.

**Trust boundary:** `exec:` and `local:` run with your host permissions and inherited environment. Only use trusted programs. Docker agents run in separate containers and do not inherit host credentials by default. These modes are not interchangeable security boundaries. The local runner is not designed for untrusted public submissions.

## MoonBit development and distribution

```sh
./moonharbor init agent my-coder
# Edit agents/my-coder/main.mbt. The starter solves the greeting task.
./moonharbor run --agent agents/my-coder --dataset examples/tasks/greeting
./moonharbor build agents/my-coder
./moonharbor run --agent docker:agents/my-coder --dataset examples/tasks/greeting
```

`moonbit-native` selects the build method, not the execution location. By default, MoonHarbor compiles a native Linux executable and runs it in a Docker image containing the MoonBit toolchain, without the builder's package cache. Use `local:<directory>` only for trusted native workspace packages. `build`, `docker:`, `publish` and `push` use `environment/docker/native.Dockerfile`. The shared builder supports a single root package with `moon.pkg`, production `.mbt` files and an optional `moon.mod` for registry dependencies. The first build downloads the toolchain and registry. Set `MOONBIT_VERSION` to override `latest`. Use a custom Dockerfile for other layouts or system dependencies.

A Docker agent needs only an image with an autonomous entrypoint. For a source directory, supply a Dockerfile and an `agent.toml`:

```toml
version = 1
image = "owner/name:0.3.0"
runtime = "docker"
```

The runner starts the entrypoint with the trial directory mounted writable at `/work` and the instruction file mounted read-only at `/instruction.md`. It runs as the workspace owner's UID. The task verifier runs in a separate offline task container. Changes outside the shared workspace are not graded. Images can use `LABEL io.moonharbor.protocol="autonomous-v1"` or no label. Older step-based agents need a wrapper or rebuild: the runner no longer sends requests to stdin.

## Mini-SWE with an OpenAI-compatible endpoint

Set `OPENAI_BASE_URL` and pass the exact model ID with `--model`. Mini-SWE sends requests to `/v1/chat/completions` under your base URL, accepting a trailing `/v1`. It does not infer a provider from the model ID or select a default endpoint. Set `OPENAI_API_KEY` only if your endpoint requires authentication. When switching endpoints, unset any unrelated key first.

```sh
export OPENAI_BASE_URL='<your-base-url>'
MODEL='<your-model-id>'

# Build the relay base once. Omit --agent-env OPENAI_API_KEY for keyless endpoints.
docker build --target swe-agi -f environment/docker/native.Dockerfile -t moonharbor-swe-agi:local environment/docker
./moonharbor compare --agent nop --agent oracle --agent mini-swe \
  --dataset examples/swe --model "$MODEL" \
  --agent-network inference-only --agent-env OPENAI_BASE_URL --agent-env OPENAI_API_KEY \
  --steps 16 --timeout 240 -n 3
```

`MINI_SWE_MAX_TOKENS` sets the requested output token limit per model call (default `4096`). For example, use `export MINI_SWE_MAX_TOKENS=8192` if your endpoint supports it. For a Docker agent also pass `--agent-env MINI_SWE_MAX_TOKENS`. On `finish_reason=length`, Mini-SWE discards the partial response and requests a shorter action once within the retry budget. This does not increase the model's context window or change `--steps`.

This makes real model calls. `agents/mini-swe`, `mini-swe` and `react` all use the same Docker image and execute commands inside it. For trusted development only, `local:agents/mini-swe` runs on the host and executes shell commands via `docker exec` in the task container. Docker networking defaults to `none`; choose `inference-only` for remote model access without general internet access.

These Docker options apply to **every Docker agent in the job**. Use only variable names, never inline values. A network-enabled image can transmit workspace contents and any forwarded credentials. For a standalone run outside MoonHarbor, the agent reads `instruction.md` by default and runs commands directly in its current environment; use a disposable sandbox.

## OpenSeek (installed Docker agent)

`-a openseek` builds `agents/openseek` and runs the published `moonbitlang/openseek@0.9.2` CLI in a separate container. Build the shared MoonBit/SWE-AGI base once, then run the offline adapter check:

```sh
docker build --target swe-agi -f environment/docker/native.Dockerfile -t moonharbor-swe-agi:local environment/docker
moon run tests/openseek.mbtx
```

The adapter records an OpenSeek session outside `/work` and replays it on stdout while the agent works. Each model reply becomes a `step` event (with its reasoning and token usage), each tool call a `tool` event (name, description, input, output, error), and the run ends with a `result` event (status and total tokens). `steps` in `result.json` counts the replies. OpenSeek's one-line progress messages stay in `agent.stderr`. Trials recorded before this change have only the final answer and the stderr lines.

For real inference, set `OPENAI_BASE_URL`, `OPENAI_API_KEY` and `MODEL` in your shell. OpenSeek requires a key. The adapter accepts a host, a `/v1` base or a full `/chat/completions` URL. Use a URL reachable from the container, not host loopback. After importing the dataset below:

```sh
./moonharbor rollout -a openseek -d .moonharbor/swe-agi -m "$MODEL" \
  --agent-network inference-only --agent-env OPENAI_BASE_URL --agent-env OPENAI_API_KEY \
  --steps 200 --timeout 3600 -n 2
```

**Prevent downloading community solutions:** use `--agent-network inference-only`, not `bridge`. Each Docker agent gets a dedicated internal Docker network with no default route. A separate relay built on `moonharbor-swe-agi:local` receives the explicitly forwarded `OPENAI_BASE_URL`, `ANTHROPIC_BASE_URL` and their optional keys `OPENAI_API_KEY` and `ANTHROPIC_API_KEY` (forwarding only `ANTHROPIC_API_KEY` means `https://api.anthropic.com`). It accepts only POSTs for the selected model: Chat Completions and Responses to the OpenAI-compatible endpoint, Messages to the Anthropic one. It refuses hosted tools (web search, file search, code execution, remote MCP), so only tools the agent runs itself remain. The agent receives relay URLs and placeholder keys for the configured endpoints only. Other `--agent-env` names still go to the agent. Use a trusted model endpoint without built-in retrieval. The OpenSeek runtime omits the Mooncakes registry and package cache. Task-provided files and dependencies remain readable. This does not constrain native host agents or change running trials. Requires Docker supporting isolated bridge gateway mode and multiple `--network` flags. Test on Docker Desktop with `moon run tests/inference.mbtx`.

The adapter passes `--steps` as OpenSeek's per-turn maximum and runs headless `run` in `/work`, keeping its session under `/tmp/openseek` in the agent container. The trial timeout bounds the whole invocation. OpenSeek runs code only through `mbtx` snippets, whose sandbox may start only `moon` and `moonx`. When the task mounts programs in `/moonharbor/tools` (such as `swe-agi-submit`), the adapter sets `--approval always` and adds a system prompt note: a snippet that asks for `escalated` runs once outside that sandbox, so the agent can submit to the evaluation server. The container stays the sandbox, as for Codex and Claude Code, and `inference-only` still blocks the network. `moon run tests/openseek.mbtx` checks that an escalated snippet runs a mounted program. Only enable networking and forward credentials to trusted agents; these flags apply to every Docker agent in the job.

## Codex, Claude Code and Pi (installed Docker agents)

`-a codex`, `-a claude-code` and `-a pi` build `agents/codex`, `agents/claude-code` and `agents/pi`. Each image installs a pinned CLI (`@openai/codex@0.178.0`, `@anthropic-ai/claude-code@2.1.348`, `@mariozechner/pi-coding-agent@0.73.1`) with Node 22 on the shared MoonBit base, so the agent can build and test MoonBit code. Build the base once (see OpenSeek), then run the offline check, which builds the images and drives each real CLI against a loopback model stub:

```sh
moon run tests/coding_agents.mbtx            # or: -- codex claude-code pi
```

| Agent | API | Variables (forward with `--agent-env`) |
| --- | --- | --- |
| `codex` | OpenAI Responses | `OPENAI_BASE_URL` (default `https://api.openai.com/v1`), `OPENAI_API_KEY` |
| `claude-code` | Anthropic Messages | `ANTHROPIC_API_KEY`, optional `ANTHROPIC_BASE_URL`; with `bridge` also `ANTHROPIC_AUTH_TOKEN` |
| `pi` | Chat Completions, or Anthropic Messages | `OPENAI_BASE_URL` and `OPENAI_API_KEY`; without `OPENAI_BASE_URL`, `ANTHROPIC_API_KEY` and optional `ANTHROPIC_BASE_URL` |

All three require `--model`. Codex no longer supports Chat Completions, so its endpoint must serve `/v1/responses`. Claude Code sends every model role (main, small/fast, subagents) to `--model`. Pi takes `PI_API` (`openai-completions`, `openai-responses` or `anthropic-messages`) to choose the API explicitly, or `PI_PROVIDER` for one of its built-in providers with its usual key variable (`bridge` only).

```sh
./moonharbor rollout -a claude-code -d .moonharbor/swe-agi -m "$MODEL" \
  --agent-network inference-only --agent-env ANTHROPIC_API_KEY \
  --steps 200 --timeout 3600 -n 2
./moonharbor rollout -a codex -a pi -d .moonharbor/swe-agi -m "$MODEL" \
  --agent-network inference-only --agent-env OPENAI_BASE_URL --agent-env OPENAI_API_KEY \
  --steps 200 --timeout 3600 -n 2
```

Each CLI runs headless in `/work` without approvals or its own sandbox: the container is the sandbox. Settings and sessions stay in `/home/agent` in the agent container. The adapters stream the CLI's JSON events as MoonHarbor events while the agent works, so a timeout keeps the steps so far. Each model reply becomes a `step` (with reasoning and token usage), each command, edit or other tool call a `tool` event, and the run ends with a `result` event. Codex reports items rather than replies, so a `step` there is a message, or the reasoning before an action, and its token usage arrives only in `result`. `--steps` becomes Claude Code's `--max-turns`; Codex and Pi have no step limit, so only the trial timeout bounds them. With `inference-only`, the adapters add the same no-download policy as OpenSeek, Codex disables web search and Claude Code drops `WebSearch` and `WebFetch`. The images omit the Mooncakes registry and package cache. `moon run tests/inference.mbtx -- codex claude-code pi` checks them behind the relay.

## SWE-AGI benchmark

Import [SWE-AGI](https://github.com/moonbitlang/SWE-AGI) suites as ordinary MoonHarbor tasks. Use a current MoonBit toolchain, Docker and `tar`. The importer and verifier are standalone MoonBit scripts; Python is only needed for upstream scripts such as the optional CDCL setup and suite-specific `try.py` runners. From the MoonHarbor root:

```sh
git clone https://github.com/moonbitlang/SWE-AGI.git ../SWE-AGI
git -C ../SWE-AGI checkout a3587b37dcc1ce2ffaae6d1b26c76aa19a61acc5
docker build --target swe-agi -f environment/docker/native.Dockerfile -t moonharbor-swe-agi:local environment/docker
moon run datasets/swe_agi/import.mbtx -- ../SWE-AGI/tasks csv toml
./moonharbor rollout -a nop -d .moonharbor/swe-agi -n 2
```

**Client/server, as upstream `docker/`.** Each imported task runs an evaluation server next to the agent as a [task service](#task-services-docker-compose). The server holds the full suite (public and private tests); the agent's side has only the public files. The agent submits with upstream's client, mounted at `/moonharbor/tools/swe-agi-submit --project <suite>` (it needs `python3`, which the task image and the bundled agent images have). The server speaks upstream's protocol (`GET /health`, `POST /test`, streamed with SSE). For each submission it runs the task's own `verify.sh` and `verifier/` against the agent's current workspace in a fresh copy of the suite, then returns the summary and up to five failures. So a submission is graded exactly like the final grade, and a planted `*_priv_test.mbt` changes nothing. Private failures show only their names. Submissions do not count toward the score. The server is a MoonBit script (`datasets/swe_agi/server.mbtx`, copied to `server/` in each task) running on `moonharbor-swe-agi:local`. It sees the workspace read-only and has no internet. One submission runs at a time, and `/cancel` is not supported. The importer copies the client from `docker/submit.py` next to `tasks/` (or next to `server_data/`). Pass `--no-server` for the previous single-container tasks with no feedback. Agents that run on the host (`exec:`) cannot reach the server; `local:agents/mini-swe` can, because its commands run in the task container.

Expect two wrong answers and zero harness errors. The importer never replaces an existing directory, and an imported dataset keeps the verifier it was imported with. After updating MoonHarbor, re-import into a new directory, such as `--out .moonharbor/swe-agi-v3`, and run against that. Imports from before per-test reports have no `verifier/` folder. They grade only the packages already in the suite, so a solution that adds sub-packages fails to build and scores 0. For a real run, configure Mini-SWE as above, then run:

```sh
./moonharbor rollout -a agents/mini-swe -d .moonharbor/swe-agi \
  --agent-network inference-only --agent-env OPENAI_BASE_URL --agent-env OPENAI_API_KEY \
  -m "$MODEL" --steps 200 --timeout 3600 -n 2
./moonharbor show
./moonharbor trace <trial-id> --json > trace.json
```

Mini-SWE, OpenSeek, Codex, Claude Code and Pi each have their own containerized MoonBit toolchain. Use `--out` for a new dataset directory and `--image` to override the task image. Omit suite names to import all suites; for CDCL, first run `python3 ../SWE-AGI/docker/setup.py` and import from `../SWE-AGI/docker/server_data` instead of `tasks` to include SATLIB fixtures. Import may download dependencies. The adapter migrates legacy manifests and uses `moonbitlang/x` 0.5.7 and `moonbitlang/async` 0.22.11 where older versions require legacy manifests.

**Scoring differs from the upstream submission server.** Agents see the scaffold, specs and public tests. MoonHarbor grades once after exit, copying new non-test `.mbt` files and import-only `moon.pkg` manifests (including new subpackages) into a fresh original suite. Module dependencies, original sources, tests, fixtures and verifier scripts remain fixed. Each imported task has a small `verify.sh` launcher and a separate `verifier/verify.mbtx`. Update that script directly or copy it from `datasets/swe_agi/verify.mbtx` without rebuilding the test archive. For older imports with inline verifiers, reimport to a new `--out` directory first. All tests must pass (`try.py --json` when supplied, otherwise `moon test`); the reward is the fraction that did (see [Per-test results](#per-test-results)). With `--no-server` there is no interactive private feedback. The full suite is stored in `verifier/suite.tar.gz`, outside the agent workspace. Only import trusted suites; host agents can read host files. Do not distribute generated verifiers or assume native code is sandboxed from its own tests. Large suites may exceed the default container limits. Run `moon run tests/swe_agi.mbtx` to check public/private separation and scoring with a tiny fixture.

## Tasks, monitoring and rollouts

`--dataset` accepts a task or a directory of tasks. Include `task.toml` (`version = 1` and `image = "ubuntu:24.04"`), `instruction.md`, and `verify.sh`. Optionally add a `workspace/` template and `solution.sh` for the oracle. Task images must support `/bin/sh` and `sleep infinity`. The task container gets 512 MiB, one CPU and 128 processes by default. A task can raise them in `task.toml` with `memory_mb` (integer, 64 to 1048576), `cpus` (0.1 to 256) and `pids` (16 to 1000000), for example `memory_mb = 4096` for large test suites. Agent containers keep the defaults. `platform = "linux/amd64"` pulls and runs the task image for that platform, for images published for one architecture only; on Apple Silicon Docker then emulates it (enable Rosetta in Docker Desktop for speed). Agent images stay native. For tasks with a `verifier/` directory, the runner copies it into a temporary directory inside the task container after agent exit, and sets `MOONHARBOR_VERIFIER` to that path for `verify.sh` only. The verifier runs with `/bin/sh -eu`; exit 0 = pass, 1 = wrong answer, other statuses = error. Every task image must provide `mktemp`.

### Project inside the image (`workdir`)

Some benchmarks ship each repository, with its dependencies installed, inside the task image, for example at `/app`. Name that directory in `task.toml`:

```toml
version = 1
image = "example/project:tag"
workdir = "/app"
memory_mb = 4096
```

For each trial, MoonHarbor creates a Docker volume, fills it from the image's `/app`, and gives the files to the workspace owner's uid. It mounts the volume at `/app` and at `/work` in the task container and in Docker agents, with `/app` as the working directory. So paths the image already uses (such as `PYTHONPATH=/app`) point at the agent's edited files, and agents that work in `/work` see the same files. `MOONHARBOR_WORKDIR` tells agents the directory. The oracle's `solution.sh` and `verify.sh` also run in `/app`. Host agents (`exec:` and `local:`) start in an empty directory; use `MOONHARBOR_TASK_CONTAINER` to run commands in the task container, as `local:agents/mini-swe` does.

The volume is removed after the trial. If the directory is a git repository and the image has `git`, the trial keeps `model.patch`: the agent's changes, including new files and commits, as a binary diff against the directory as the agent found it (files git ignores are left out), taken after the agent exits and before grading. `workdir` must be an absolute directory with files in it, other than `/work`, `/tmp` or `/moonharbor`. It cannot be combined with `compose` or a `workspace/` folder.

### Task services (Docker Compose)

A task can run extra containers next to the agent, such as an evaluation server, a database or a mock API. Name a Compose file in `task.toml`:

```toml
version = 1
image = "moonharbor-swe-agi:local"
compose = "compose.yaml"
```

The file lists only the extra services. MoonHarbor still starts the task container itself, with its usual limits, and never as a Compose service. For each trial, it starts the services as their own Compose project (`docker compose up --wait`, so health checks must pass first). The task container and Docker agents join the project's network and reach services by name, for example `http://server:8080`. The network is internal: services and agents have no internet. With `--agent-network bridge` or `inference-only`, agents keep that network as well. After grading, MoonHarbor saves the logs to `<trial>/services.log` and removes the project and its volumes, even after a timeout.

Relative paths in the file resolve against the task directory. These variables are available: `${MOONHARBOR_WORKSPACE}` (host path of the trial workspace; mount it read-only to let a service see the agent's files), `${MOONHARBOR_TASK}`, `${MOONHARBOR_UID}` and `${MOONHARBOR_TRIAL}`. A task's optional `tools/` directory is mounted read-only at `/moonharbor/tools` in the task container and in Docker agents, for clients such as `swe-agi-submit`. Set limits (`mem_limit`, `cpus`, `pids_limit`, `cap_drop`) on each service yourself. Compose files are trusted like `verify.sh`, so only run tasks you trust. Requires Docker Compose v2 and a Docker version that accepts several `--network` flags. See `moon run tests/swe_agi.mbtx`.

### Per-test results

`verify.sh` may also write a test report to the path in `$MOONHARBOR_REPORT`:

```json
{"version": 1, "tests": [
  {"suite": "toml_pub_test.mbt", "name": "valid/array/empty", "status": "passed", "message": ""},
  {"suite": "toml_priv_test.mbt", "name": "valid/table/dotted", "status": "failed", "message": ""}
]}
```

`status` is `passed`, `failed` or `skipped`. The runner validates the report, truncates messages to 2,000 characters and saves it as `<trial>/tests.json`. `result.json` gains `outcome.score.tests` (`total`, `passed`, `failed`, `skipped`), and `reward` becomes the fraction of non-skipped tests that passed. `passed` still means exit 0. A report that contradicts the exit status (failures with exit 0, or none with exit 1) is a verifier error. Without a report, MoonHarbor reads the last `moon test` summary line (`Total tests: N, passed: P, failed: F.`) from the verifier output, provided it agrees with the exit status. That sets the counts and the reward, but there is no per-test list. Otherwise the reward stays 1 or 0. Datasets imported before per-test reports (such as an older `.moonharbor/swe-agi`) take this path. Re-import them to get per-test results. `summary.json` records `mean_reward`, and the HTML report shows a task × agent matrix and each trial's tests grouped by suite. The SWE-AGI verifier writes this report from `moon test --outline` and `--test-failure-json`, or from `try.py --json`. It omits failure messages for `*_priv_test` files so hidden inputs stay out of reports.

Leaderboards, test lists and trajectories for these results are served by the [MoonHarbor Hub](#results-hub-view-and-upload).

```sh
./moonharbor rollout --agent examples/agent --dataset examples/tasks --samples 2
./moonharbor view .moonharbor/jobs/<job-id>
```

Jobs include `job.json`, `summary.json`, and a static report. Each trial has `workspace/`, `instruction.md`, `agent.stdout`, `agent.stderr`, `trajectory.jsonl`, `trajectory.json`, `result.json` and, when the verifier reports tests, `tests.json`. `trajectory.json` is the run in [ATIF](https://github.com/laude-institute/harbor/blob/main/rfcs/0001-trajectory-format.md), Harbor's Agent Trajectory Interchange Format (`ATIF-v1.7`). The instruction is the first user step. Each `step` event becomes an agent step with its reasoning and token metrics. Each `tool` or `shell` event becomes one of that step's tool calls, with its output as the observation. Plain-text output becomes one agent message. Totals go in `final_metrics`. `moonharbor atif [job]` writes it for trials recorded before this existed. Follow raw logs with `tail -f` during execution. After exit, the log adapter preserves plain text and JSON lines under `agent` events. Mini-SWE reports `event.type=step` for each model reply. Zero recorded steps can mean the program did not report any. Logs are not authoritative scores. Rollout export includes one record per trial, including errors; it cannot reconstruct decisions an agent did not log. Review logs and workspaces for sensitive data before sharing.

### Shell environments (`user`, `network`, `exec`)

Some benchmarks (Terminal-Bench) are about the task container itself: its installed programs, `/etc`, running services. Three optional `task.toml` keys support them:

```toml
user = "image"        # run as the image's user (usually root) with Docker's default capabilities and the image's WORKDIR
network = "internet"  # the task container gets Docker's bridge network; agent containers keep --agent-network
exec = true           # Docker agents get /moonharbor/tools/task-exec
```

`task-exec [-i] [-t SECONDS] 'COMMAND'` runs COMMAND with bash (else sh) as the task's user in its working directory and returns stdout, stderr and the exit status. Each call is a new shell; `-i` forwards stdin; the default limit is 600 s. A per-trial Docker volume at `/moonharbor/exec` is shared by the agent and task containers: the client writes a request there and a dispatcher started inside the task container runs it. The agent never gets Docker access, and the host never reads the volume. The agent has full control of the task container (as upstream Terminal-Bench does), so `verify.sh` must not trust state the agent could prepare. `exec` cannot be combined with `compose`, `workdir` or a task `tools/` folder. Host (`local:`) agents such as Mini-SWE already run commands in the task container and ignore it. OpenSeek picks the client up like any task-provided program (escalated `mbtx` snippet).

### Terminal-Bench 2.0

```sh
git clone --depth 1 https://github.com/laude-institute/terminal-bench-2.git ../benchmarks/terminal-bench-2
moon run datasets/terminal_bench/import.mbtx -- ../benchmarks/terminal-bench-2 [TASK ...] [--limit N] [--out DIR]
./moonharbor run -a oracle -d .moonharbor/terminal-bench/fix-git --timeout 1200
```

Each task uses upstream's prebuilt `docker_image` (amd64, emulated on Apple Silicon) with `user = "image"`, `exec = true`, upstream's `memory_mb` and `cpus`, and `network = "internet"` when upstream allows it (all 89 tasks do; upstream's `test.sh` also downloads uv and pytest while grading). The instruction gets a note on `task-exec`. `verify.sh` removes `/tests` and `/logs/verifier`, copies upstream's `tests/` to `/tests`, runs `test.sh` unchanged and maps `reward.txt` (1 pass, 0 fail, missing = error). The oracle recreates upstream's `solution/` at `/solution` and runs `solve.sh`.

## Results hub: view and upload

The [MoonHarbor Hub](https://github.com/SalmonAI99/moonharborhub) is a MoonBit site generator. It builds a static site with leaderboards per benchmark (partial runs are shown unranked), agent pages, run and trial pages with each trial's tests and trajectory, and a blog. The public site is published at https://salmonai99.github.io/moonharborhub/. The same generator runs locally with `view`.

Three repositories are involved:

| Repository | Holds |
|---|---|
| `SalmonAI99/moonharborhub` | The hub source and the published site |
| `SalmonAI99/moonharborhub-submissions` | Run metadata, results, benchmarks and agent descriptions, added by pull request |
| `thomasiloveyousomuch/moonbitlangbench2.0` (Hugging Face dataset) | Each trial's `trajectory.json` |

Only five benchmarks count. `upload` maps the job's dataset folder to one of them (override with `--benchmark`):

| Dataset folder | Benchmark |
|---|---|
| `swe-agi-v4` | `swe-agi-v4` |
| `programbench*` | `programbench` |
| `swe-bench-pro*` | `swe-bench-pro` |
| `terminal-bench-4*` | `terminal-bench` |
| `moonbit-swe-test*` | `swe-bench-mbt` |

```sh
./moonharbor view                        # every job under MOONHARBOR_JOBS
./moonharbor view <job-id> -p 9000       # one job
./moonharbor upload <job-id> --dry-run   # package into <job>/upload and stop
./moonharbor upload <job-id>             # trajectories to Hugging Face, then a pull request
```

`view` needs the hub source at `MOONHARBOR_HUB_SRC` (default `../moonharborhub`). It builds the hub once with `moon build --release`, stages your jobs in `.moonharbor/view/stage`, generates the site in `.moonharbor/view/site`, serves it, and rebuilds every 5 seconds while trials finish. Jobs on other datasets and baseline-only jobs (`oracle`, `nop`) are skipped. `view <job> --static` writes the single-file `index.html` report instead, works for any job and needs no hub checkout.

`upload` publishes one run per agent. Options: `--benchmark <id>`, `--agent <name>` (one agent only), `--registry <git-url>`, `--trajectories <store>` and `--dry-run`. Before anything is pushed it refuses jobs on unknown datasets, jobs with only `oracle` or `nop` (baselines are not uploaded), benchmarks missing from the registry, run IDs that already exist and trial files (`result.json`, `tests.json`, `instruction.md`) over 1 MiB. Partial runs (not every task finished) are uploaded but stay unranked on the leaderboards.

- Trajectories go first. Each trial's `trajectory.json` (at most 8 MiB) is uploaded to the trajectory store, by default the dataset `thomasiloveyousomuch/moonbitlangbench2.0`. Override it with `--trajectories` or `MOONHARBOR_TRAJECTORIES`; a value starting with `/` or `.`, or `file:<dir>`, is a local directory. Real uploads need the `hf` CLI, signed in with `hf auth login` or with `HF_TOKEN` set.
- Then the pull request. It adds `runs/<job>-<agent>/` with `run.json` and each finished trial's `result.json`, `tests.json` and `instruction.md`, and goes to https://github.com/SalmonAI99/moonharborhub-submissions (override with `--registry` or `MOONHARBOR_REGISTRY`). `run.json` records the agent environment (samples, steps, timeout, network mode, concurrency, the names but never the values of forwarded variables, the dataset folder and the agent image digest) and where the trajectories are stored. A new agent gets a stub `README.md` to fill in during review.

Workspaces, raw agent output, `trajectory.jsonl` and unfinished trials are never uploaded. Task paths and your home folder are replaced in what is uploaded, and the values of forwarded variables and `HF_TOKEN` (8 characters or longer) found in the files become `<redacted:NAME>`. Review `<job>/upload` with `--dry-run` first: other secrets the agent printed are not detected.

The registry is checked out in `MOONHARBOR_REGISTRY_DIR` (default `.moonharbor/registry`). `upload` commits on `upload/<run>`, pushes it, then runs `gh pr create`. If you cannot push to the registry, it pushes to your `gh` fork instead. Without `gh`, or with a non-GitHub URL, it prints the branch to open a pull request from. Once the pull request is merged, the public site shows the run at its next build.

## Trusted directory Hub (agent images)

This is separate from the results hub. It stores agent images, not benchmark results.


```sh
export MOONHARBOR_HUB="$PWD/.moonharbor/hub"
./moonharbor publish examples/agent --dataset examples/tasks
./moonharbor list
./moonharbor pull hub:moonharbor-demo:0.3.0
./moonharbor run --agent hub:moonharbor-demo:0.3.0 --dataset examples/tasks
```

Publication benchmarks a pinned image and stores a platform-specific Docker archive, config and summary under a new version. Infrastructure errors stop publication. Other users with the same trusted directory can pull or run the release. `push <directory> --dataset <path>` publishes to a Docker registry instead; use a registry-qualified tag and authenticate Docker separately. The Hub is not a public service or an independently verified leaderboard.

## Development

```sh
moon check --deny-warn --fmt
moon test --target native
moon info
moon fmt
moon run tests/smoke.mbtx  # Docker + loopback model stub; no paid inference
```

See [ARCHITECTURE.md](ARCHITECTURE.md) for extension points and limits.
# moonagenthub

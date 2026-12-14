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

Open the printed `index.html`. `oracle` runs the task author's `solution.sh`, while `nop` leaves the workspace untouched. The MoonBit script in `examples/agent/agent.mbtx` solves both demo tasks without a protocol or SDK.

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
./moonharbor view <job-id>            # HTML report
```

The CLI uses [mizchi/admiral 0.1.3](https://mooncakes.io/docs/mizchi/admiral@0.1.3) for its command definitions, schema and shell completions. To use completions, put this checkout on `PATH` and load the generated script for your shell (e.g. `source <(moonharbor completion bash)` in Bash). Run commands from the project root.

`trace` with no arguments uses the latest job if it has one trial. Use `show` to select an ID for multi-trial runs. `jobs`, `show`, and `trace` accept `--json` for scripts. `trace --json` returns the original event records as an array. These commands read `MOONHARBOR_JOBS` (default `.moonharbor/jobs`) and require no inference or Docker daemon. Evaluation flags also accept `-a` (agent), `-d` (dataset), `-m` (model), `-n` (concurrency).

## Bring an existing agent

```sh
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

**Trust boundary:** `exec:` and native MoonBit source directories run with your host permissions and inherited environment. Only use trusted programs. Docker agents run in separate containers and do not inherit host credentials by default. These modes are not interchangeable security boundaries. The local runner is not designed for untrusted public submissions.

## MoonBit development and distribution

```sh
./moonharbor init agent my-coder
# Edit agents/my-coder/main.mbt. The starter solves the greeting task.
./moonharbor run --agent agents/my-coder --dataset examples/tasks/greeting
./moonharbor build agents/my-coder
./moonharbor run --agent docker:agents/my-coder --dataset examples/tasks/greeting
```

A `moonbit-native` source directory runs as a trusted native host program. `build`, `docker:`, `publish` and `push` compile a native Linux executable via `environment/docker/native.Dockerfile`. The shared builder supports a single root package with `moon.pkg`, production `.mbt` files and an optional `moon.mod` for registry dependencies. The first build downloads the toolchain and registry. Set `MOONBIT_VERSION` to override `latest`. Use a custom Dockerfile for other layouts or system dependencies.

A Docker agent needs only an image with an autonomous entrypoint. For a source directory, supply a Dockerfile and an `agent.toml`:

```toml
version = 1
image = "owner/name:0.3.0"
runtime = "docker"
```

The runner starts the entrypoint with the trial directory mounted writable at `/work` and the instruction file mounted read-only at `/instruction.md`. It runs as the workspace owner's UID. The task verifier runs in a separate offline task container. Changes outside the shared workspace are not graded. Images can use `LABEL io.moonharbor.protocol="autonomous-v1"` or no label. Older step-based agents need a wrapper or rebuild: the runner no longer sends requests to stdin.

## Mini-SWE with ShareLLM

`agents/mini-swe` is an independent MoonBit module. It owns `mizchi/llm`, prompting, the command loop and the decision to finish. Configure `SHARE_LLM_BASE` (HTTPS host or `/v1` base) and `SHARE_LLM_TOKEN` in the shell. `SHARELLM_API_KEY` is a token fallback. `SHARE_LLM_API` overrides the base if an HTTPS URL, or the token if a bare key. Other model IDs use `OPENAI_API_KEY` and optional `OPENAI_BASE_URL`.

```sh
./moonharbor compare --agent nop --agent oracle --agent agents/mini-swe \
  --dataset examples/swe --model share/deepseek-v4.1-flash-1017 \
  --steps 16 --timeout 240 -n 3
```

This makes real model calls. `react` is a compatibility alias for the local mini-SWE agent. The local agent executes shell commands via `docker exec` in the task container. The packaged agent runs its shell inside its own Linux container, which must include the tools it needs. Only explicitly enable networking and forward credentials for an image you trust, for example:

```sh
./moonharbor run --agent docker:agents/mini-swe --dataset examples/swe \
  --model share/deepseek-v4.1-flash-1017 --timeout 240 \
  --agent-network bridge --agent-env SHARE_LLM_BASE --agent-env SHARE_LLM_TOKEN
```

These Docker options apply to **every Docker agent in the job**. Use only variable names, never inline values. A network-enabled image can transmit workspace contents and any forwarded credentials. For a standalone run outside MoonHarbor, the agent reads `instruction.md` by default and runs commands directly in its current environment; use a disposable sandbox.

## SWE-AGI benchmark

Import [SWE-AGI](https://github.com/moonbitlang/SWE-AGI) suites as ordinary MoonHarbor tasks. Use a current MoonBit toolchain, Docker, `tar` and `base64`. The importer and verifier are standalone MoonBit scripts; Python is only needed for upstream scripts such as the optional CDCL setup and suite-specific `try.py` runners. From the MoonHarbor root:

```sh
git clone https://github.com/moonbitlang/SWE-AGI.git ../SWE-AGI
git -C ../SWE-AGI checkout a3587b37dcc1ce2ffaae6d1b26c76aa19a61acc5
docker build --target swe-agi -f environment/docker/native.Dockerfile -t moonharbor-swe-agi:local environment/docker
moon run datasets/swe_agi/import.mbtx -- ../SWE-AGI/tasks csv toml
./moonharbor rollout -a nop -d .moonharbor/swe-agi -n 2
```

Expect two wrong answers and zero harness errors. For a real run, configure the local Mini-SWE agent as above, then run:

```sh
./moonharbor rollout -a agents/mini-swe -d .moonharbor/swe-agi \
  -m "$MODEL" --steps 200 --timeout 3600 -n 2
./moonharbor show
./moonharbor trace <trial-id> --json > trace.json
```

The local agent runs commands in the task image. A separate Docker agent needs its own MoonBit toolchain. Use `--out` for a new dataset directory and `--image` to override the task image. Omit suite names to import all suites; for CDCL, first run `python3 ../SWE-AGI/docker/setup.py` and import from `../SWE-AGI/docker/server_data` instead of `tasks` to include SATLIB fixtures. Import may download dependencies. The adapter migrates legacy manifests and uses `moonbitlang/x` 0.5.7 and `moonbitlang/async` 0.22.11 where older versions require legacy manifests.

**Scoring differs from the upstream submission server.** Agents see the scaffold, specs and public tests. MoonHarbor grades once after exit, copying only new non-test `.mbt` files in existing packages into a fresh original suite. All tests must pass (`try.py --json` when supplied, otherwise `moon test`). There is no interactive private feedback. Private files are embedded in `verify.sh`, not in the agent workspace. Only import trusted suites; host agents can read host files. Do not distribute generated verifiers or assume native code is sandboxed from its own tests. Large suites may exceed the default container limits. Run `moon run tests/swe_agi.mbtx` to check public/private separation and scoring with a tiny fixture.

## Tasks, monitoring and rollouts

`--dataset` accepts a task or a directory of tasks. Include `task.toml` (`version = 1` and `image = "ubuntu:24.04"`), `instruction.md`, and `verify.sh`. Optionally add a `workspace/` template and `solution.sh` for the oracle. Task images must support `/bin/sh` and `sleep infinity`. The verifier runs with `/bin/sh -eu`; exit 0 = pass, 1 = wrong answer, other statuses = error.

```sh
./moonharbor rollout --agent examples/agent --dataset examples/tasks --samples 2
./moonharbor view .moonharbor/jobs/<job-id>
```

Jobs include `job.json`, `summary.json`, and a static report. Each trial has `workspace/`, `instruction.md`, `agent.stdout`, `agent.stderr`, `trajectory.jsonl` and `result.json`. Follow raw logs with `tail -f` during execution. After exit, the log adapter preserves plain text and JSON lines under `agent` events. Mini-SWE reports `event.type=step` for each model reply. Zero recorded steps can mean the program did not report any. Logs are not authoritative scores. Rollout export includes one record per trial, including errors; it cannot reconstruct decisions an agent did not log. Review logs and workspaces for sensitive data before sharing.

## Trusted directory Hub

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

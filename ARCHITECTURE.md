# MoonHarbor source map

A **job** combines tasks, agents and samples. A **trial** runs one agent on one task once. Two agents × three tasks × four samples produce 24 trials. `-n` limits how many run at the same time.

## Follow a benchmark

```text
./moonharbor run -a oracle -d examples/tasks/greeting
  cmd/main/main.mbt             Parse and dispatch the command
  cmd/main/job.mbt              Resolve agents, discover tasks, create job.json
    datasets/generic/           Read task.toml, instruction.md and image IDs
    engine/scheduler/           Assign trials to a bounded worker pool
      engine/runner/trial.mbt   Prepare workspace, timeout, task services and task container
        environment/docker/compose.mbt  Optional task services: one Compose project per trial
        environment/docker/workdir.mbt  Optional workdir: a per-trial volume filled from the task image
        environment/docker/exec.mbt     Optional exec channel: task-exec client, shared volume, dispatcher in the task container
        engine/runner/invoke.mbt    Launch the agent once
        engine/submission/          Stage verifier/, run verify.sh, collect $MOONHARBOR_REPORT
        engine/runner/logs.mbt      Import completed stdout and stderr
      engine/runner/trial.mbt   Commit result.json and report status
  cmd/main/report.mbt           Render HTML, export rollouts, or start the results hub
  cmd/main/upload.mbt           Push trajectories to Hugging Face and open a pull request on the results registry
```

## Where code belongs

| Directory | Responsibility |
|---|---|
| `cmd/main/` | CLI flags, job orchestration, builds, the trusted directory Hub and results upload |
| `core/task/` | Resolved task definition |
| `core/trial/` | Trial outcome, saved result and terminal status |
| `core/score/` | Verifier pass flag, reward, detail and the per-test report (`tests.json`) |
| `core/event/` | Typed start/end events and wrapping untrusted agent records |
| `core/trajectory/` | Reading the versioned JSONL event stream |
| `engine/scheduler/` | Concurrency and work allocation |
| `engine/runner/` | Agent and run configuration, invocation, timeout, cleanup and log capture |
| `engine/submission/` | Final grading only, not an interactive submission server |
| `engine/resource/` | Container CPU, memory, process, network and workspace options (task limits come from `task.toml`) |
| `environment/docker/` | Docker execution, builds, cleanup, task services (Compose) and the optional inference-only relay |
| `environment/local/` | Trusted host process execution |
| `datasets/generic/` | Dataset discovery and v1 manifest validation |
| `datasets/terminal_bench/` | Standalone Terminal-Bench 2.0 importer and verifier launcher |
| `datasets/swe_agi/` | Standalone MoonBit importer, verifier and evaluation server for SWE-AGI |
| `exporters/jsonl/` | One result and its events per rollout line |
| `exporters/atif/` | ATIF `trajectory.json` from an agent's reported events |
| `viewer/terminal/` | `jobs`, `show` and `trace` on stored runs |
| `viewer/web/` | Static single-file HTML reports (`view --static`). The interactive results hub is the separate `moonharborhub` project (`MOONHARBOR_HUB_SRC`) |
| `agents/`, `examples/`, `sdk/` | Standalone agents (including adapters for OpenSeek, Codex, Claude Code and Pi), runnable examples and optional SDK code |

Keep `core/` independent of Docker, filesystem access, inference and presentation. The runner and viewers consume the same trial types. The JSONL exporter and terminal viewer share the same trajectory reader. `exporters/atif/` turns an agent's reported events into an ATIF `trajectory.json`, which the runner writes for every trial and `moonharbor atif` writes for older ones. `exporters/sft/` documents a planned format, not an available command.

## Execution boundaries

The runner invokes a program once with stdin disconnected. The agent owns inference, tools, memory and stopping. A zero exit allows grading, not automatic success. Only the verifier supplies the score. The runner distinguishes wrong answers from harness failures. The runner itself gives no intermediate test feedback; a task service may (the SWE-AGI server returns counts and names private failures without details).

Source directories and installed agents default to Docker. A failed build never falls back to host execution. Only explicit `local:` (native workspace source) and `exec:` (executable) requests run with host permissions. With `local:agents/mini-swe`, the agent runs shell commands in the task container. Docker agents run commands in a separate agent image, sharing the workspace with the task container. The verifier runs in the task container, not a fresh third container. After successful agent exit, the runner copies optional task `verifier/` assets outside `/work` and passes their location to `verify.sh` via `MOONHARBOR_VERIFIER`. Hub references resolve only to Docker images. The local harness is not a sandbox for untrusted submissions.

## Task services

A task's `compose` file adds sidecar containers, such as SWE-AGI's evaluation server. `environment/docker/compose.mbt` starts them as one Compose project per trial on an internal network. A generated override names that network and keeps it internal. The runner then starts the task container on it, and Docker agents also join it. The task container is never a Compose service, so it keeps the limits from `engine/resource/`. Cleanup runs in reverse order: agent, task container, then the services and their network. The SWE-AGI server grades each submission with the task's own `verify.sh`, so feedback and the final score come from the same code.

## Inference-only Docker network

`environment/docker/inference.mbt` creates two per-trial networks. The agent joins only the internal isolated network. The relay joins both networks, receives no workspace, and runs `relay.mbtx` to stream model requests to the configured endpoints: Chat Completions and Responses to one OpenAI-compatible endpoint, Messages to one Anthropic endpoint, each only for the selected model and without hosted tools. The runner removes the agent and relay before removing the networks. There is no fallback to unrestricted bridge access. `none` remains the default; `bridge` permits general internet access.

## Logs and tests

Each trial keeps its workspace (or `model.patch` for a `workdir` task), instruction, raw streams, `trajectory.jsonl` and `result.json` under the job's `trials/` directory. Follow `agent.stdout` or `agent.stderr` during execution. The runner imports them after exit or timeout, preserving order within each stream, not global interleaving. Agent timestamps and step counts are agent-reported. Unknown and malformed output stays nested under an `agent` event.

Run `moon test` for package tests, `moon run tests/smoke.mbtx` for the Docker workflow with a local model stub, and `moon run tests/swe_agi.mbtx` after building the SWE-AGI image as described in [README.md](README.md#swe-agi-benchmark).

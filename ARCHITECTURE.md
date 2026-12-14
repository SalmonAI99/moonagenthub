# MoonHarbor source map

A **job** combines tasks, agents and samples. A **trial** runs one agent on one task once. Two agents × three tasks × four samples produce 24 trials. `-n` limits how many run at the same time.

## Follow a benchmark

```text
./moonharbor run -a oracle -d examples/tasks/greeting
  cmd/main/main.mbt             Parse and dispatch the command
  cmd/main/job.mbt              Resolve agents, discover tasks, create job.json
    datasets/generic/           Read task.toml, instruction.md and image IDs
    engine/scheduler/           Assign trials to a bounded worker pool
      engine/runner/trial.mbt   Prepare workspace, timeout and task container
        engine/runner/invoke.mbt    Launch the agent once
        engine/submission/          Run verify.sh after a normal exit
        engine/runner/logs.mbt      Import completed stdout and stderr
      engine/runner/trial.mbt   Commit result.json and report status
  cmd/main/report.mbt           Render HTML and optionally export rollouts
```

## Where code belongs

| Directory | Responsibility |
|---|---|
| `cmd/main/` | CLI flags, job orchestration, builds and the trusted directory Hub |
| `core/task/` | Resolved task definition |
| `core/trial/` | Trial outcome, saved result and terminal status |
| `core/score/` | Verifier pass flag, reward and detail |
| `core/event/` | Typed start/end events and wrapping untrusted agent records |
| `core/trajectory/` | Reading the versioned JSONL event stream |
| `engine/scheduler/` | Concurrency and work allocation |
| `engine/runner/` | Agent and run configuration, invocation, timeout, cleanup and log capture |
| `engine/submission/` | Final grading only, not an interactive submission server |
| `engine/resource/` | Container CPU, memory, process, network and workspace options |
| `environment/docker/` | Docker command execution, image resolution, cleanup and build stages |
| `environment/local/` | Trusted host process execution |
| `datasets/generic/` | Dataset discovery and v1 manifest validation |
| `datasets/swe_agi/` | Standalone MoonBit importer and verifier for SWE-AGI |
| `exporters/jsonl/` | One result and its events per rollout line |
| `viewer/terminal/` | `jobs`, `show` and `trace` on stored runs |
| `viewer/web/` | Static HTML reports |
| `agents/`, `examples/`, `sdk/` | Standalone agents, runnable examples and optional SDK code |

Keep `core/` independent of Docker, filesystem access, inference and presentation. The runner and viewers consume the same trial types. The JSONL exporter and terminal viewer share the same trajectory reader. `exporters/atif/` and `exporters/sft/` document planned formats, not available commands.

## Execution boundaries

The runner invokes a program once with stdin disconnected. The agent owns inference, tools, memory and stopping. A zero exit allows grading, not automatic success. Only the verifier supplies the score. The runner distinguishes wrong answers from harness failures. It does not expose intermediate private test feedback.

Host agents inherit host permissions. Local Mini-SWE runs shell commands in the task container. Docker agents run commands in a separate agent image, sharing the workspace with the task container. The verifier runs in the task container, not a fresh third container. Hub references resolve only to Docker images. The local harness is not a sandbox for untrusted submissions.

## Logs and tests

Each trial keeps its workspace, instruction, raw streams, `trajectory.jsonl` and `result.json` under the job's `trials/` directory. Follow `agent.stdout` or `agent.stderr` during execution. The runner imports them after exit or timeout, preserving order within each stream, not global interleaving. Agent timestamps and step counts are agent-reported. Unknown and malformed output stays nested under an `agent` event.

Run `moon test` for package tests, `moon run tests/smoke.mbtx` for the Docker workflow with a local model stub, and `moon run tests/swe_agi.mbtx` after building the SWE-AGI image as described in [README.md](README.md#swe-agi-benchmark).

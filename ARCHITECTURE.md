# MoonHarbor: one invocation per trial

```text
CLI / trusted Hub
  └─ scheduler (engine/trial.mbt)
       └─ fresh trial directory + offline task container
            ├─ invoke once: local executable OR Docker entrypoint
            │    └─ agent owns model, tools, policy and stopping
            ├─ verify the workspace independently
            └─ import optional logs → report / rollout
```

## Ownership

The `moonharbor/platform` module is an evaluation harness. Its CLI does not depend on an LLM client or an agent SDK. `engine.schedule` maps bounded workers to samples × tasks × agents. Each trial has its own timeout, task container, workspace and logs. `engine.trial` calls the supplied program once and runs the verifier only on normal exit. A program cannot award itself a score by printing a message.

`cmd/main/config.mbt` resolves agents before scheduling. `cmd/main/native.mbt` handles local builds and staged Linux builds. `cmd/main/invoke.mbt` defines the input contract: working directory, instruction path and optional configuration via environment. Both native processes and Docker entrypoints run with stdin disconnected. Neither is expected to speak a protocol. An `exec:` wrapper can adapt any existing CLI. Hub references can resolve only to Docker images, never host executables.

`moonharbor/mini-swe` in `agents/mini-swe` is a separate module with its own dependencies and `main`. It knows how to use a task container when launched on the host. An arbitrary containerized agent runs tools in its own image, not in the verifier image. The only shared state required for grading is the workspace. This is a filesystem-task contract, not a way to grade changes to system services or an agent's private filesystem.

## Observation without control

The runner redirects stdout and stderr to trial files while the process is running. Consumers may follow these files without feeding anything back to the agent. `cmd/main/run.mbt` imports completed logs after exit or timeout. `adapt` handles an individual line: plain text and malformed JSON are kept as text, valid JSON as data. `import_logs` recognizes optional mini-SWE events and reports model-step counts. Agent data stays nested under a runner-owned `agent` event. No reported status overrides the verifier. Raw streams preserve order within each file, not a global interleaving. The `time_ms` on mini-SWE records comes from the agent itself.

To add an agent-specific format, implement a log adapter rather than changing the trial lifecycle. Keep optional metrics absent or clearly marked when unavailable. For RL, rollout generation repeats the same invocations and exports records; training requires suitable agent-provided observations, actions and rewards. A black box may supply nothing beyond its final files.

## Deployment limits

The trusted directory Hub stores release metadata and an executable image archive, not host paths to execute. Official evaluation would require disposable workers, controlled model access and budgets, immutable dataset/profile revisions, separated verification and independent score provenance. Local agents inherit host access. Docker limits and disabled networking by default do not make this a public submission sandbox. Workspaces and raw logs are retained locally and output sizes are not limited. A force-killed process may leave containers labeled `moonharbor.trial`.

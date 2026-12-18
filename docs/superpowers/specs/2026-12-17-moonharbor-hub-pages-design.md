# MoonHarbor Hub on GitHub Pages — design

Date: 2026-12-17. Status: awaiting user approval.

## Intent

A public website, hosted on GitHub Pages, that shows MoonHarbor results across
several benchmarks (SWE-AGI, SWE-bench Pro, MoonBit SWE-bench, Terminal-Bench,
ProgramBench, …) and the agents that ran them. It replaces the old
moonbitlangBench hub as the public face of MoonHarbor.

**Why:** the end goal is that OpenSeek's evaluation CI
(moonbitlang/openseek-swe-agi) runs MoonHarbor and sends each result as a pull
request, which then appears on this site. That CI integration is **not part of
this project**; this project builds the site, the submission repo and the
upload path it will use, seeded with the existing local jobs as experiments.

## Repositories

| Repo | Holds |
| --- | --- |
| `SalmonAI99/moonharborhub` (empty today) | Site builder code (MoonBit), page templates/CSS/JS, blog posts, the Pages deploy workflow. |
| `SalmonAI99/moonharborhub-submissions` (`git@github.com:SalmonAI99/moonharborhub-submissions.git`, empty today) | **Source of truth** for results: benchmarks, agents, runs. Changed only through merged pull requests. |
| Hugging Face dataset (name to be chosen by the user; placeholder `moonharborhub-trajectories`) | **Trajectories** (logs) of every uploaded trial, too large for git and Pages. Referenced from the submissions repo by dataset name + commit. |
| `moonharbor` (this repo) | `moonharbor upload` (opens PRs against submissions) and `moonharbor view` (local preview with the same builder). |

## Goals

1. Static site on GitHub Pages, built from a checkout of the submissions repo.
   Trajectories are not part of the site; the trial page loads them from the
   Hugging Face dataset in the browser.
2. Sections:
   - **Home**: benchmarks, agents, latest runs, link to blog.
   - **Benchmark page**: description, leaderboard of runs (agent, model, pass
     rate, trials, date), link to each run.
   - **Agents index and agent page**: the agent's intro (its design choices,
     written in markdown), and the benchmarks it has run with its runs/scores on
     each.
   - **Run page** (one agent on one benchmark from one job): run info (agent,
     model, benchmark, date, MoonHarbor config: samples, steps, timeout,
     network, concurrency, forwarded variable names, agent image digest),
     summary (pass rate, total time, tokens if known), table of trials.
   - **Trial page**: info (task, outcome, reward, steps, elapsed, error),
     instruction, test results (from `tests.json`), and the trajectory.
   - **Blog**: list of posts plus two starting posts — (a) a submission guide
     (how to run a benchmark with MoonHarbor and `moonharbor upload` it, what
     gets published, review process) and (b) an intro to the MoonHarbor
     project, framed around testing wasm agents.
3. `moonharbor upload <job>` uploads the trajectories to the Hugging Face
   dataset, then packages the small files in the submissions layout and opens a
   PR against `moonharborhub-submissions`.
4. `moonharbor view` builds the same site from local jobs and serves it on
   localhost.
5. Existing local jobs (`.moonharbor/jobs`, 26 today) can be packaged as the
   first experiments.

## Non-goals

- Integration with the OpenSeek CI (next project).
- **Artifacts** (workspace, `model.patch`, agent stdout/stderr) are not uploaded
  or displayed for now. Upload stays as today: no workspaces, no raw output.
- Analysis pages from the old hub (compare, group-by, efficiency, difficulty,
  heatmaps). Can come back later.
- Accounts, comments, server-side search, any runtime backend.
- Porting old code: the hub is written from scratch. The old
  moonbitlangBench hub and `moonBench-submissions` are left untouched.

## Anti-goals

- Never push to the real submissions repo, the real Hugging Face dataset or
  the real Pages site during development/testing; use a local bare repo
  (`MOONHARBOR_REGISTRY`, `MOONHARBOR_REGISTRY_DIR`) and a local directory
  standing in for the dataset. Seeding real jobs into the real repo happens
  only after the user says so.
- Never publish secrets or host paths: forwarded variables are recorded by
  name only; task paths and the home folder are rewritten, as upload does today.
- Do not make the site depend on a server; everything must work as files on
  Pages (relative links, no server rewrites).

## Approaches considered

1. **Pre-render the existing moonbitlangBench MoonBit hub to files.** Reuses
   ~6.8k lines. Rejected: the user wants a rewrite from scratch.
2. **Browser-only app** reading raw JSON from the submissions repo. Very
   flexible, but needs JS for everything, slow on large indexes, and nothing to
   share with `moonharbor view`.
3. **New MoonBit static site builder + a small JS trajectory viewer** (chosen,
   my call after the user handed over the how). HTML pages for everything
   listable (works without JS, linkable); the trial page loads
   `trajectory.json` with a small script so big trajectories don't bloat the
   HTML. The same builder serves `moonharbor view` locally.

## Submissions repo layout (my call)

```
benchmarks/<benchmark>/benchmark.toml     # name, description, homepage, task count
agents/<agent>/README.md                   # intro: front matter (name, homepage, repo) + design choices
runs/<run-id>/run.json                     # benchmark, agent, model, date, moonharbor version/commit, config, summary
runs/<run-id>/trials/<trial-id>/result.json
runs/<run-id>/trials/<trial-id>/tests.json
runs/<run-id>/trials/<trial-id>/instruction.md
```

- Run ID: `<job-id>-<agent-family>`; a run ID already present is refused.
- A CI check in the submissions repo validates PRs (layout, JSON parses, size
  limits, no unknown files, trajectory references well-formed) by running the
  builder in check mode.

### Logs on Hugging Face (decided by the user: hybrid)

- The dataset holds `runs/<run-id>/trials/<trial-id>/trajectory.json` (ATIF).
  The raw `trajectory.jsonl` is not uploaded (my call, halves the size).
- `run.json` records `trajectories: { "dataset": "<owner>/<name>", "revision":
  "<commit sha>" }`, the dataset commit created by the upload, so a merged run
  always points at fixed logs. The trial URL is
  `https://huggingface.co/datasets/<owner>/<name>/resolve/<sha>/runs/<run>/trials/<trial>/trajectory.json`.
- Upload order: push trajectories to Hugging Face first (needs an HF token, e.g.
  `HF_TOKEN`), then open the GitHub PR with the resulting revision. A rejected
  PR leaves orphan logs in the dataset; acceptable.
- Upload rejects a single trajectory above a size cap (default 8 MiB, as today)
  and records it as missing rather than failing the run.
- The site works without Hugging Face; only the trajectory panel shows a
  "could not load" message if it is unreachable.

### Benchmarks (decided by the user)

Exactly five benchmarks exist. Upload maps the dataset folder to one of them
(overridable with `--benchmark <id>`, which must be one of the five) and
**refuses anything else** (e.g. `swe-agi`, `swe-agi-v3`,
`terminal-bench/fix-git`, `examples/tasks`).

| id | Name | Local dataset folders |
| --- | --- | --- |
| `swe-agi-v4` | SWE-AGI v4 | `swe-agi-v4`, `swe-agi-v4/<task>` |
| `programbench` | ProgramBench | `programbench*` |
| `swe-bench-pro` | SWE-bench Pro | `swe-bench-pro*` (subsets) |
| `terminal-bench` | Terminal-Bench 4.1.1 | `terminal-bench-4*` |
| `swe-bench-mbt` | SWE-bench MBT | `moonbit-swe-test*` |

The five `benchmark.toml` files (with the full task count and task list) are
committed to the submissions repo up front; upload never creates benchmarks.

**Partial runs** (my call, user did not object): a run whose task set is not
the benchmark's full task list is shown on the leaderboard labelled
"partial (n/N tasks)" and is not ranked; ranked runs cover every task.
`run.json` records the task IDs that were run.

### Agents (my call, user did not object)

- One agent page per **agent family** (OpenSeek, Codex, Claude Code, Pi,
  Mini-SWE, custom names). Upload normalises the agent name/image to the
  family (`openseek`, `moonharbor-openseek:amd64` → `openseek`); `--agent-id`
  overrides.
- Each run records the agent version tag and image digest; the agent page
  lists its runs per benchmark with version.
- Builtin `oracle` and `nop` are sanity baselines, not agents: upload skips
  them and they are not seeded.
- A run for an agent family with no `agents/<family>/README.md` adds a stub
  README in the same PR for the maintainer to fill in.
## Build and deploy (my call)

- `hub build --data <submissions-checkout> --out <dir>` writes the site;
  `hub check --data <dir>` validates only.
- `moonharborhub` workflow: on push to its main, on `repository_dispatch` sent
  by the submissions repo after a merge to main, on a daily schedule, and
  manually. It checks out both repos, builds, deploys to Pages.
- The dispatch needs a token secret in the submissions repo with permission to
  dispatch on `moonharborhub`; the daily build is the fallback if it is missing.
- Trajectories are not copied into the site; the trial page fetches them from
  the Hugging Face dataset at the recorded revision.

## Local view (my call)

`moonharbor view [job…]` packages the selected jobs (default: all) into a temp
submissions tree using the same code as `upload --dry-run`, runs the builder,
and serves the output on 127.0.0.1:8080. Locally, trajectories are served
from the job folders rather than Hugging Face (the builder accepts a local
trajectory base in place of the dataset URL). It rebuilds when a job changes, so
running jobs show up. Its builder comes from `MOONHARBOR_HUB_SRC` (default
`../moonharborhub`). `view --static` (single-file report) stays as it is.

## Existing `moonharbor hub` command (my call)

`cmd/main/hub.mbt` (trusted directory hub for agent image releases) is
unrelated and stays unchanged. The site builder is a separate program in the
`moonharborhub` repo, invoked as `moonharborhub build|check`.

## Finish line (my call, user did not object)

Everything is built and verified against local stand-ins: a local bare repo
for submissions, every local job on the five benchmarks (oracle/nop excluded)
packaged into it, and the site built and served locally. Nothing is pushed to
`SalmonAI99/moonharborhub` or `moonharborhub-submissions` and Pages is not
enabled until the user reviews locally and says go.

## Left to the builder

Page visuals and CSS, trajectory viewer rendering of ATIF steps (messages,
tool calls, observations), exact leaderboard columns and sorting, how stubs
look, blog post wording, `hub` CLI flag names.

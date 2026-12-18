# MoonHarbor Hub on GitHub Pages Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A static MoonBit-built results site (benchmarks, agents, runs, trials, blog) for GitHub Pages, fed by a GitHub submissions repo plus a Hugging Face trajectory dataset, with `moonharbor upload`/`view` rewritten to use it — all verified locally, nothing pushed.

**Architecture:** New repo `~/Projects/moonharborhub` holds a MoonBit native program `moonharborhub` (`build`, `check`, `serve`) that loads a submissions checkout into a `Site` model and renders plain HTML files with relative links; a small `trajectory.js` fetches ATIF JSON (from Hugging Face, or a local copy) on trial pages. `moonharbor upload` packages jobs into the submissions layout, pushes trajectories to a trajectory store (Hugging Face dataset or a local directory), stamps the revision into `run.json`, and opens a PR. `moonharbor view` stages local jobs the same way and runs the builder.

**Tech Stack:** MoonBit native (moon 0.1.20261207), `moonbitlang/async@0.22.11` (fs, process, http, socket), `moonbit-community/toml@0.5.2`, vanilla JS (tested with `node --test`, Node 26), GitHub Actions, `hf` CLI (huggingface_hub) + `curl`.

**Spec:** `docs/superpowers/specs/2026-12-17-moonharbor-hub-pages-design.md` (in the moonharbor repo). Read it before starting.

## Global Constraints

- Two repos: site code in `~/Projects/moonharborhub` (empty `main`, remote `git@github.com:SalmonAI99/moonharborhub.git`); MoonHarbor changes in `~/Projects/moonharbor` on branch `feat/wasm-container`.
- **Never push** to `SalmonAI99/moonharborhub`, `SalmonAI99/moonharborhub-submissions` or any Hugging Face dataset; never enable Pages. Tests use temp bare repos and temp directories. `gh` is logged in as SalmonAI99 — do not run `gh pr create` against real repos.
- Exactly five benchmark ids: `swe-agi-v4`, `programbench`, `swe-bench-pro`, `terminal-bench`, `swe-bench-mbt`. Upload refuses any other.
- Builtin agents `oracle` and `nop` are never uploaded.
- Artifacts (workspace, `model.patch`, `agent.stdout`, `agent.stderr`) and `trajectory.jsonl` are never packaged.
- Trajectories larger than 8 MiB (`8 * 1024 * 1024` bytes) are skipped with a note.
- Forwarded variables: names only. Task paths are reduced to the task folder name and `$HOME` to `~` in every packaged file (as today).
- Default registry: `git@github.com:SalmonAI99/moonharborhub-submissions.git` (env `MOONHARBOR_REGISTRY`, flag `--registry`). Default trajectory dataset: `SalmonAI99/moonharborhub-trajectories` (env `MOONHARBOR_TRAJECTORIES`; a value starting with `/`, `.` or `file:` is a local directory store).
- Site output uses only relative links (served under `https://salmonai99.github.io/moonharborhub/`). No server rewrites, no absolute `/` links.
- All submission-supplied text (markdown, test names, errors, instructions, trajectory content) is HTML-escaped; the markdown renderer never passes raw HTML through; `trajectory.js` uses `textContent`, never `innerHTML` with data.
- Commits end with `Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>`.

## Data contracts

Submissions repo (`<data>`):

```
benchmarks/<id>/benchmark.toml   # name, description, homepage, task_count (Int)
agents/<family>/README.md        # "---\nname: X\nhomepage: U\nrepo: U\n---\n<markdown intro>"
runs/<run-id>/run.json
runs/<run-id>/trials/<trial-id>/result.json    # existing Trial JSON (elapsed_ms is a *string*)
runs/<run-id>/trials/<trial-id>/tests.json     # optional, existing {"version":1,"tests":[{suite,name,status,message}]}
runs/<run-id>/trials/<trial-id>/instruction.md # optional
```

`run.json` (version 2):

```json
{"version": 2, "id": "1797342012302-eab2-openseek", "benchmark": "swe-agi-v4",
 "agent": "openseek", "agent_name": "moonharbor-openseek:0.9.2", "agent_version": "0.9.2",
 "agent_image": "sha256:…", "model": "deepseek-flash", "created_ms": 1797342012302,
 "job": "<job dir name>", "tasks": ["csv", "toml"],
 "config": {"samples":1,"steps":20,"timeout":120,"network":false,"inference_only":true,
            "concurrency":2,"forward":["DEEPSEEK_API_KEY"],"dataset":"swe-agi-v4"},
 "trajectories": {"dataset": "SalmonAI99/moonharborhub-trajectories", "revision": "<40-hex or local>",
                  "trials": ["mh-…"]}}
```

`trajectories` is `null` until upload stamps it. Trajectory store layout: `runs/<run-id>/trials/<trial-id>/trajectory.json`.

Run id: `slugify(<job dir name> + "-" + family)`; if two agents in one job share a family, append `-` + `slugify(version)` to both.

## Review Focus

1. A run whose agent pushed no trajectories at all (all over 8 MiB, or a host agent with none) → upload still opens the PR, `trajectories.trials` is `[]`, trial pages say "No trajectory recorded". Test in Task 9.
2. Two agents of the same family in one job (`moonharbor-openseek:0.9.2` + `moonharbor-openseek:amd64`) → distinct run ids, no overwrite. Test in Task 8.
3. Submission text containing `<script>` / `"` / `&` in agent README, test name, error, instruction → rendered escaped everywhere. Test in Tasks 2 and 3.
4. Trajectory fetch fails (HF down, 404, invalid JSON) → trial page shows "Could not load trajectory" and the rest of the page is intact. Test in Task 4.
5. Re-uploading a job whose run id already exists in the registry → refused *before* any trajectory is pushed. Test in Task 9.

---

## Part A — `~/Projects/moonharborhub`

### Task 1: Scaffold, model and loader

**Files:**
- Create: `moon.mod`, `.gitignore` (`_build/`, `.mooncakes/`, `_site/`), `README.md` (one paragraph + build commands)
- Create: `src/model/moon.pkg`, `src/model/model.mbt`, `src/model/decode.mbt`, `src/model/model_test.mbt`
- Create: `src/load/moon.pkg`, `src/load/load.mbt`, `src/load/load_test.mbt`
- Create: `testdata/submissions/…` fixture (2 benchmarks, 1 agent README, 2 runs: one full with 2 trials one with tests.json, one partial with 1 trial; one agent with no README), `testdata/trajectories/runs/<run>/trials/<t>/trajectory.json` (small ATIF), `testdata/blog/2026-12-17-hello.md`

**Interfaces:**
- Produces (package `moonharborhub/model`):
  - `pub(all) struct Benchmark { id : String; name : String; description : String; homepage : String; task_count : Int }`
  - `pub(all) struct Agent { id : String; name : String; homepage : String; repo : String; intro_md : String; stub : Bool }` (`stub` = no README found)
  - `pub(all) struct TestCase { suite : String; name : String; status : String; message : String }`
  - `pub(all) struct Trial { id : String; task : String; reason : String; steps : Int; passed : Bool; reward : Double; elapsed_ms : Int64; error : String; tests : Array[TestCase]; instruction : String }`
  - `pub(all) struct RunConfig { samples : Int; steps : Int; timeout : Int; network : Bool; inference_only : Bool; concurrency : Int; forward : Array[String]; dataset : String }`
  - `pub(all) struct TrajectoryRef { dataset : String; revision : String; trials : Array[String] }`
  - `pub(all) struct Run { id : String; benchmark : String; agent : String; agent_name : String; agent_version : String; agent_image : String; model : String; created_ms : Int64; job : String; tasks : Array[String]; config : RunConfig; trajectories : TrajectoryRef?; trials : Array[Trial] }`
  - `pub(all) struct Post { slug : String; title : String; date : String; summary : String; body_md : String }`
  - `pub(all) struct Site { benchmarks : Array[Benchmark]; agents : Array[Agent]; runs : Array[Run]; posts : Array[Post] }`
  - `pub fn split_front_matter(text : String) -> (Map[String, String], String)` — `---` block of `key: value` lines; no block → empty map.
  - `pub fn Benchmark::parse(id : String, toml : String) -> Benchmark raise`
  - `pub fn Agent::parse(id : String, readme : String) -> Agent` (name defaults to id)
  - `pub fn Trial::parse(result_json : String, tests_json : String?, instruction : String?) -> Trial raise`
  - `pub fn Run::parse(run_json : String, trials : Array[Trial]) -> Run raise` (rejects `version != 2`)
  - `pub fn Post::parse(file_name : String, text : String) -> Post` (slug = file name without `.md`; front matter `title`, `date`, `summary`)
  - `pub fn Run::pass_rate(self) -> Double` (passed / trials, 0 when no trials)
  - `pub fn Run::is_partial(self, b : Benchmark) -> Bool` (distinct `tasks` count < `b.task_count`)
- Produces (package `moonharborhub/load`): `pub async fn load_site(data : String, blog : String) -> @model.Site` — agents referenced by runs but lacking a README get a stub `Agent`; lists sorted (benchmarks by id, runs newest first, posts newest date first); missing `blog` dir → no posts.

- [ ] **Step 1:** `moon.mod`: `name = "moonharborhub"`, `version = "0.1.0"`, `source = "src"`, `preferred_target = "native"`, imports `moonbitlang/async@0.22.11`, `moonbit-community/toml@0.5.2`. Run `moon update`. `git init` already done — just work on `main`.
- [ ] **Step 2: Write failing tests** in `src/model/model_test.mbt`:
  - `test "front matter"`: `split_front_matter("---\nname: OpenSeek\nrepo: https://x\n---\nHi")` → map has `name`=`OpenSeek`, body `"Hi"`; no block → `({}, text)`.
  - `test "trial parse"`: parses a copy of a real `result.json` (string `elapsed_ms":"16466"` → `16466L`, `passed` true, `reward` 1.0, `steps` 0) and a `tests.json` with 2 cases.
  - `test "run parse and partial"`: run with `tasks=["a","b","b"]` against `task_count=3` → `is_partial` true; `task_count=2` → false; `pass_rate` of 1/2 passed trials → 0.5; `version: 1` raises.
  - `test "benchmark parse"`: `name = "SWE-AGI v4"\ntask_count = 22` → fields set, missing `homepage` → `""`.
- [ ] **Step 3:** Run `moon test src/model` — FAIL (undefined).
- [ ] **Step 4:** Implement `model.mbt` (types, `pass_rate`, `is_partial`) and `decode.mbt` (parsers via `@json` pattern matching and `@toml`).
- [ ] **Step 5:** Run `moon test src/model` — PASS.
- [ ] **Step 6: Failing test** `src/load/load_test.mbt` `async test "load fixture"`: `load_site("testdata/submissions", "testdata/blog")` → 2 benchmarks, 2 runs (newest first), agent without README has `stub == true`, 1 post. Run `moon test src/load` — FAIL.
- [ ] **Step 7:** Implement `load_site` with `@fs.readdir(…, sort=true)`, `@fs.exists`, `@fs.read_file(…).text()`.
- [ ] **Step 8:** `moon test` — PASS. Commit `feat: site model and loader`.

### Task 2: Markdown renderer

**Files:** Create `src/markdown/moon.pkg`, `src/markdown/markdown.mbt`, `src/markdown/markdown_test.mbt`

**Interfaces:**
- Produces: `pub fn escape_html(s : String) -> String` (escapes `& < > " '`); `pub fn render(md : String) -> String`.
- Supported: ATX headings `#`–`####`, paragraphs, `-`/`*` and `1.` lists (one level), fenced code (```` ``` ```` with optional language → `<pre><code class="language-x">`), blank-line separation, inline `` `code` ``, `**bold**`, `*em*`, `[text](url)` (url kept only if it starts with `http://`, `https://`, `#`, `./`, `../` or is relative without `:`; otherwise text only), `> ` blockquote. Anything else is escaped text. Raw HTML is never passed through.

- [ ] **Step 1: Failing tests:** `test "blocks"` (heading → `<h2>Title</h2>`, list → `<ul><li>a</li><li>b</li></ul>`, fence → `<pre><code class="language-sh">moon test\n</code></pre>`); `test "inline"` (`**b** *e* \`c\` [x](https://a.b)` → `<strong>b</strong> <em>e</em> <code>c</code> <a href="https://a.b">x</a>`); `test "no html"` (`<script>alert(1)</script>` → contains `&lt;script&gt;`, never `<script`); `test "unsafe link"` (`[x](javascript:alert(1))` → no `href`).
- [ ] **Step 2:** `moon test src/markdown` — FAIL.
- [ ] **Step 3:** Implement line-based block parser + inline scanner.
- [ ] **Step 4:** `moon test src/markdown` — PASS. Commit `feat: safe markdown renderer`.

### Task 3: Pages

**Files:** Create `src/pages/moon.pkg`, `src/pages/layout.mbt`, `src/pages/benchmarks.mbt`, `src/pages/agents.mbt`, `src/pages/runs.mbt`, `src/pages/blog.mbt`, `src/pages/site.mbt`, `src/pages/pages_test.mbt`

**Interfaces:**
- Consumes: `@model.*` (Task 1), `@markdown.render`, `@markdown.escape_html` (Task 2).
- Produces: `pub enum TrajectorySource { HuggingFace; Local }`; `pub fn render_site(site : @model.Site, source : TrajectorySource) -> Array[(String, String)]` — `(relative output path, html)`.

Output paths (each page is `<dir>/index.html`):
| Path | Content |
| --- | --- |
| `index.html` | Hero (one line: what MoonHarbor Hub is), benchmark cards (name, ranked run count, best pass rate), agent list, 10 latest runs, latest 3 blog posts |
| `benchmarks/<id>/index.html` | description, homepage link, task count; **Leaderboard** (non-partial runs sorted by pass rate desc, then newest; columns: rank, agent → agent page, version, model, pass rate `xx.x%`, passed/trials, date `YYYY-MM-DD` UTC, run link); **Partial runs** table (same columns, rank replaced by `partial (n/N tasks)`) |
| `agents/index.html` | all agents: name, benchmark ids they ran |
| `agents/<id>/index.html` | intro rendered from markdown (stub → "No description yet."), homepage/repo links, per benchmark a table of its runs (version, model, pass rate, partial label, date) |
| `runs/<run>/index.html` | info table (benchmark, agent, agent_name, version, image digest, model, date, job, config fields, forwarded variable names), summary (pass rate, passed/trials, total elapsed), trials table (task, outcome reason, passed ✓/✗, reward, steps, elapsed s, link) |
| `runs/<run>/<trial>/index.html` | info (task, reason, passed, reward, steps, elapsed, error), instruction (rendered markdown), tests table (suite, name, status, message) when any, `<section id="trajectory" data-src="URL">` or "No trajectory recorded" |
| `blog/index.html`, `blog/<slug>/index.html` | posts list (date, title, summary); post page |

- Layout: `<!DOCTYPE html>`, `<title>… · MoonHarbor Hub</title>`, nav (Home, Benchmarks → `index.html#benchmarks`, Agents, Blog), `<link rel="stylesheet" href="{root}assets/site.css">`, trial pages add `<script src="{root}assets/trajectory.js" defer>`. `root` = `"../" * depth` of the page.
- Trajectory URL: HuggingFace → `https://huggingface.co/datasets/{dataset}/resolve/{revision}/runs/{run}/trials/{trial}/trajectory.json`; Local → `{root}trajectories/runs/{run}/trials/{trial}/trajectory.json`. Only for trials listed in `trajectories.trials`.

- [ ] **Step 1: Failing tests** in `pages_test.mbt` on an in-memory `Site` (build it in a helper; don't load files):
  - `test "paths"`: output paths include every row of the table above for the fixture.
  - `test "relative links"`: no page contains `href="/` or `src="/`; the trial page contains `href="../../../assets/site.css"`.
  - `test "leaderboard order and partial"`: ranked rows appear in pass-rate order; the partial run appears only after the "Partial runs" heading with text `partial (1/22 tasks)`.
  - `test "escaping"`: agent intro `<script>x</script>`, test name `a<b`, trial error `"&"` → pages contain `&lt;script&gt;`, `a&lt;b`, `&quot;&amp;&quot;` and no `<script>x`.
  - `test "trajectory url"`: HuggingFace source → `data-src="https://huggingface.co/datasets/o/n/resolve/abc/runs/r/trials/t/trajectory.json"`; Local → `data-src="../../../trajectories/runs/r/trials/t/trajectory.json"`; trial not in `trials` → `No trajectory recorded`.
- [ ] **Step 2:** `moon test src/pages` — FAIL.
- [ ] **Step 3:** Implement with `StringBuilder`; every interpolated data field goes through `escape_html`.
- [ ] **Step 4:** `moon test src/pages` — PASS. Commit `feat: static pages`.

### Task 4: Stylesheet and trajectory viewer

**Files:** Create `static/site.css`, `static/trajectory.js`, `static/trajectory.test.mjs`

**Interfaces:**
- `trajectory.js`: on `DOMContentLoaded`, for `#trajectory[data-src]` fetch the URL, parse JSON, replace the section's content with `renderTrajectory(atif, document)`; on any failure set text `Could not load trajectory (<reason>).` and keep a plain link to the URL. Export for tests via `if (typeof module !== "undefined") module.exports = { renderTrajectory }` (or `globalThis`), so Node can import it.
- `renderTrajectory(atif, doc) -> Element`: ATIF `steps[]`, each `{step_id, source, message, tool_calls?: [{function_name, arguments}], observation?: {results: [{content}]}, metrics?}` → one collapsible `<details>` per step with summary `#<step_id> <source>` + first 80 chars; message in `<pre>`, tool calls as `name(args JSON)`, observations in `<pre>`. Text only through `textContent`. Long text (> 20 000 chars) truncated with a "… (truncated, N chars)" note.
- `site.css`: readable defaults, tables, nav, cards; light/dark via `prefers-color-scheme`. Visuals are the builder's call.

- [ ] **Step 1: Failing test** `static/trajectory.test.mjs` (`node --test static/`), using a minimal fake document (objects with `createElement`, `appendChild`, `textContent`) or `node:test` + a tiny DOM shim written in the test: renders 2 steps → 2 `details`; a message `"<img src=x onerror=1>"` appears as text, never as an element; a 30 000-char observation is truncated.
- [ ] **Step 2:** Run `node --test static/` — FAIL.
- [ ] **Step 3:** Implement `trajectory.js` (no dependencies) and `site.css`.
- [ ] **Step 4:** `node --test static/` — PASS. Commit `feat: trajectory viewer and styles`.

### Task 5: CLI — build, check, serve

**Files:** Create `src/check/moon.pkg`, `src/check/check.mbt`, `src/check/check_test.mbt`, `src/cmd/moonharborhub/moon.pkg` (executable), `src/cmd/moonharborhub/main.mbt`

**Interfaces:**
- Consumes: `@load.load_site`, `@pages.render_site`.
- Produces: `pub async fn check_data(data : String) -> Array[String]` (error messages, empty = valid).
- CLI (`moonbitlang/core/argparse` or hand-rolled):
  - `moonharborhub build --data <dir> --out <dir> [--blog <dir>=blog] [--static <dir>=static] [--trajectories <dir>]` — renders into `<out>.tmp`, copies `<static>/*` to `assets/`, with `--trajectories` copies that tree to `<out>.tmp/trajectories/` and renders with `Local`, otherwise `HuggingFace`; then replaces `<out>` with `<out>.tmp` (remove + rename). Prints `Built N pages into <out>`. Callers outside the repo pass absolute `--blog`/`--static`/`--data`/`--out` paths.
  - `moonharborhub check --data <dir>` — prints each error, exits 1 if any, else prints `OK: B benchmarks, A agents, R runs`.
  - `moonharborhub serve --dir <dir> [--port 8080]` — `@http.Server` on `127.0.0.1:<port>`, serves files under `dir`, `/x/` → `/x/index.html`, rejects paths containing `..`, content types for html/css/js/json/svg/png, 404 otherwise. Prints `Serving <dir> at http://127.0.0.1:<port>/`.

`check_data` rules: only allowed top-level dirs `benchmarks`, `agents`, `runs` (plus `.github`, `README.md`); benchmark ids ⊆ the five; each `run.json` parses as version 2, `id` equals its folder, `benchmark` exists, `agents/<agent>/README.md` exists; trial folders contain only `result.json`, `tests.json`, `instruction.md`, each ≤ 1 MiB, and parse; `trajectories` non-null with `dataset` matching `owner/name`, `trials` ⊆ trial folders, and `revision` 40 lowercase hex — or `""` when `trials` is empty.

- [ ] **Step 1: Failing tests** `check_test.mbt`: fixture passes except the missing-README agent → exactly one error mentioning `agents/<id>/README.md`; a temp copy with an extra `trials/t/agent.stdout` → error naming the file; `run.json` with `"id"` ≠ folder → error; unknown benchmark id `swe-agi` → error.
- [ ] **Step 2:** `moon test src/check` — FAIL. **Step 3:** implement. **Step 4:** PASS.
- [ ] **Step 5:** Smoke: `moon run --release src/cmd/moonharborhub -- build --data testdata/submissions --out _site --blog testdata/blog --trajectories testdata/trajectories` → `Built … pages`; `moon run --release src/cmd/moonharborhub -- serve --dir _site --port 8765 &`, then `curl -fsS localhost:8765/ | grep -q "MoonHarbor Hub"`, `curl -fsS localhost:8765/agents/ >/dev/null`, `curl -s -o /dev/null -w '%{http_code}' localhost:8765/../etc/passwd` → `404` or `400`; stop the server by its PID.
- [ ] **Step 6:** Commit `feat: build, check and serve commands`.

### Task 6: Blog posts

**Files:** Create `blog/2026-12-17-introducing-moonharbor.md`, `blog/2026-12-17-submitting-results.md`

Both use front matter `title`, `date: 2026-12-17`, `summary`. Write in plain, factual prose; no claims beyond the sources.

- [ ] **Step 1:** *Introducing MoonHarbor — testing wasm agents.* Sources: `~/Projects/moonharbor/README.md`, `ARCHITECTURE.md`, `docs/superpowers/specs/2026-12-17-wasm-sandbox-experiment.md`, `docs/superpowers/plans/2026-12-17-wasm-sandbox-experiment.md`. Cover: an agent is invoked once and graded on the files it leaves; agents run in containers or as wasm under `moonrun` with a policy; why wasm (portable, sandboxed, the same binary across platforms); the five benchmarks on this hub; what the hub shows.
- [ ] **Step 2:** *How to submit results.* Cover: prerequisites (MoonHarbor checkout, Docker, `gh` logged in, `hf` CLI with `HF_TOKEN` write access to the dataset); `./moonharbor run …` on one of the five benchmarks; `./moonharbor upload <job> --dry-run` and reviewing `<job>/upload`; `./moonharbor upload <job>`; what is published (run config, results, tests, instructions; trajectories on Hugging Face; never workspaces, raw output, secrets) and what is refused (other datasets, oracle/nop); partial runs are shown unranked; new agents get a stub README to fill in the PR; results appear after a maintainer merges.
- [ ] **Step 3:** Build with `--blog blog` and open both post pages via `serve`; check headings, lists and code blocks render. Commit `docs: first blog posts`.

### Task 7: Submissions template and workflows

**Files:**
- Create `submissions-template/README.md` (what the repo is, layout, link to the submit blog post)
- Create `submissions-template/benchmarks/{swe-agi-v4,programbench,swe-bench-pro,terminal-bench,swe-bench-mbt}/benchmark.toml`
- Create `submissions-template/agents/openseek/README.md`, `submissions-template/agents/codex/README.md`
- Create `submissions-template/.github/workflows/check.yml`, `submissions-template/.github/workflows/notify-hub.yml`
- Create `.github/workflows/pages.yml` (hub repo)

Benchmark values (`name`, `task_count`, `homepage`); write a 1–2 sentence `description` for each:
| id | name | task_count | homepage |
| --- | --- | --- | --- |
| `swe-agi-v4` | SWE-AGI v4 | 22 | https://github.com/moonbitlang/SWE-AGI |
| `programbench` | ProgramBench | 200 | (take from `~/Projects/moonbitlangBench/catalogs/programbench.json` description/links) |
| `swe-bench-pro` | SWE-bench Pro | 731 | https://github.com/scaleapi/SWE-bench_Pro-os |
| `terminal-bench` | Terminal-Bench 4.1.1 | 66 | https://www.tbench.ai |
| `swe-bench-mbt` | SWE-bench MBT | 30 | "" |

Agent READMEs: short intro to design choices, written from sources — OpenSeek: `~/Projects/moonharbor/agents/openseek/{agent.toml,Dockerfile,agent.mbtx}`, `~/Projects/openseek/README.md`, `~/Projects/openseek/AGENTS.md`; Codex: `~/Projects/moonharbor/agents/codex/*`. Front matter `name`, `homepage`, `repo` (`https://github.com/moonbitlang/openseek`, `https://github.com/openai/codex`).

Workflows:
- `check.yml` (submissions): on `pull_request`; checkout submissions to `data/`, checkout `SalmonAI99/moonharborhub` to `hub/`; install moon (`curl -fsSL https://cli.moonbitlang.com/install/unix.sh | bash`, add `~/.moon/bin` to `PATH`); `moon -C hub update`; `cd hub && moon run --release src/cmd/moonharborhub -- check --data ../data`.
- `notify-hub.yml` (submissions): on `push` to `main`; if secret `HUB_DISPATCH_TOKEN` is empty, print a notice and exit 0; else `curl -fsS -X POST -H "Authorization: Bearer $TOKEN" -H "Accept: application/vnd.github+json" https://api.github.com/repos/SalmonAI99/moonharborhub/dispatches -d '{"event_type":"submissions-updated"}'`.
- `pages.yml` (hub): on `push` to `main`, `repository_dispatch` types `[submissions-updated]`, `schedule` `cron: "17 3 * * *"`, `workflow_dispatch`; permissions `pages: write`, `id-token: write`, `contents: read`; concurrency group `pages`; checkout hub and `SalmonAI99/moonharborhub-submissions` to `data/`; install moon; `moon update`; `moon run --release src/cmd/moonharborhub -- build --data data --out _site --blog blog`; `actions/upload-pages-artifact@v3` with `_site`; deploy job `actions/deploy-pages@v4`.

- [ ] **Step 1:** Write the files above.
- [ ] **Step 2:** `moon run --release src/cmd/moonharborhub -- check --data submissions-template` → `OK: 5 benchmarks, 2 agents, 0 runs`.
- [ ] **Step 3:** Validate YAML: `npx --yes @action-validator/cli` is not required; instead run `ruby -ryaml -e 'ARGV.each{|f| YAML.load_file(f)}' .github/workflows/*.yml submissions-template/.github/workflows/*.yml` (exit 0). If `actionlint` can be installed with `brew install actionlint`, run it too.
- [ ] **Step 4:** Commit `feat: submissions template and Pages workflows`.

---

## Part B — `~/Projects/moonharbor`

### Task 8: Packaging for the new layout

**Files:** Modify `cmd/main/upload.mbt` (replace `benchmark_of`, `dataset_variant`, `package_job`), Modify `cmd/main/upload_wbtest.mbt`

**Interfaces:**
- Produces:
  - `let benchmark_ids : Array[String] = ["swe-agi-v4", "programbench", "swe-bench-pro", "terminal-bench", "swe-bench-mbt"]`
  - `fn benchmark_id(dataset : String) -> String?` — checks each path component: `== "swe-agi-v4"` → `swe-agi-v4`; prefix `programbench` → `programbench`; prefix `swe-bench-pro` → `swe-bench-pro`; prefix `terminal-bench-4` → `terminal-bench`; prefix `moonbit-swe-test` → `swe-bench-mbt`; else `None`.
  - `fn dataset_variant(dataset : String) -> String` — the matching component (kept for `config.dataset`), else `base_name`.
  - `fn agent_family(name : String) -> (String, String)` — strip prefix `moonharbor-`; split at the first `:` into family/version (version `""` if none); aliases `claude`→`claude-code`, `react`→`mini-swe`; family slugified.
  - `fn is_baseline(name : String) -> Bool` — `oracle` or `nop`.
  - `struct PackagedRun { benchmark : String; run_id : String; agent : String; agent_name : String; trajectory_trials : Array[String] }`
  - `async fn package_job(job : String, staging : String, benchmark? : String, only_agent? : String) -> Array[PackagedRun]` — writes `staging/data/runs/<run>/run.json` (version 2, `trajectories: null`), `staging/data/runs/<run>/trials/<t>/{result.json,tests.json,instruction.md}`, `staging/trajectories/runs/<run>/trials/<t>/trajectory.json`. Fails with `dataset <variant> is not a MoonHarbor benchmark (one of: …)` when unmapped and no `benchmark`; `--benchmark` must be one of `benchmark_ids`. Skips baselines silently except: if every agent is a baseline, fail `only baseline agents (oracle/nop); nothing to upload`. Several jobs may package into one `staging` (used by `view`).

- [ ] **Step 1: Failing tests** (replace the old ones in `upload_wbtest.mbt`):
  - `test "benchmark ids"`: `.moonharbor/swe-agi-v4/csv`→`Some("swe-agi-v4")`, `.moonharbor/swe-agi-v3`→`None`, `.moonharbor/swe-agi`→`None`, `.moonharbor/programbench-2`→`programbench`, `.moonharbor/swe-bench-pro-qute`→`swe-bench-pro`, `.moonharbor/terminal-bench-4`→`terminal-bench`, `.moonharbor/terminal-bench/fix-git`→`None`, `../swe-bench-mbt/out/moonbit-swe-test/moonbitlang__async-704`→`swe-bench-mbt`, `out/moonbit-swe-train`→`None`.
  - `test "agent family"`: `moonharbor-openseek:0.9.2`→`("openseek","0.9.2")`, `moonharbor-openseek:amd64`→`("openseek","amd64")`, `moonharbor-codex:0.178.0`→`("codex","0.178.0")`, `openseek`→`("openseek","")`, `claude`→`("claude-code","")`.
  - `async test "package_job layout"`: adapt the existing fixture (dataset `…/swe-agi-v4`, agents `moonharbor-openseek:0.9.2` with image `sha256:feed` and `oracle`) → returns one run `1797000000000-abc-openseek`; `data/runs/<run>/run.json` has `version` 2, `agent` `openseek`, `agent_version` `0.9.2`, `agent_image` `sha256:feed`, `tasks` `["toml"]`, `trajectories` null, `forward` names only; no oracle run; trial folder has no `trajectory.json`/`.jsonl`; `trajectories/runs/<run>/trials/t1/trajectory.json` exists; no packaged file contains the temp root path.
  - `async test "same family twice"`: agents `moonharbor-openseek:0.9.2` and `moonharbor-openseek:amd64` → run ids end `-openseek-0-9-2` and `-openseek-amd64`.
  - `async test "unknown dataset refused"`: dataset `…/swe-agi-v3` → fails with `is not a MoonHarbor benchmark`.
- [ ] **Step 2:** `moon test cmd/main` — FAIL.
- [ ] **Step 3:** Implement. Keep `slugify`, `base_name`, `github_repo`, `git`, `git_ok`, scrubbing and the 8 MiB rule.
- [ ] **Step 4:** `moon test cmd/main` — PASS. Commit `feat(upload): package runs for moonharborhub-submissions`.

### Task 9: Trajectory store and upload flow

**Files:** Create `cmd/main/trajectories.mbt`, `cmd/main/trajectories_wbtest.mbt`; Modify `cmd/main/upload.mbt` (`upload`, `default_registry`), `cmd/main/commands.mbt` (upload flag text), `cmd/main/upload_wbtest.mbt`

**Interfaces:**
- Consumes: `package_job`, `PackagedRun` (Task 8).
- Produces:
  - `enum TrajectoryStore { Dir(String); HuggingFace(String) }`
  - `fn trajectory_store(value : String?) -> TrajectoryStore` — `None` → `HuggingFace("SalmonAI99/moonharborhub-trajectories")`; prefix `file:` (stripped), `/` or `.` → `Dir`; else `HuggingFace`.
  - `async fn push_trajectories(store : TrajectoryStore, dir : String, message : String) -> TrajectoryRefOut` with `struct TrajectoryRefOut { dataset : String; revision : String }`.
    - `Dir(path)`: `mkdir -p`, `cp -R dir/. path/`; returns `{dataset: "local", revision: "local"}`.
    - `HuggingFace(id)`: run `hf upload <id> <dir> . --repo-type dataset --commit-message <message>` (exit ≠ 0 → fail with its stderr and a hint to set `HF_TOKEN`/`hf auth login`); then `curl -fsS [-H "Authorization: Bearer $HF_TOKEN"] https://huggingface.co/api/datasets/<id>/revision/main`, parse `"sha"`; returns `{dataset: id, revision: sha}`.
  - `async fn stamp_trajectories(data : String, runs : Array[PackagedRun], ref : TrajectoryRefOut) -> Unit` — rewrites each `run.json` with `trajectories: {dataset, revision, trials: run.trajectory_trials}`.
  - `upload(job, benchmark?, agent?, registry?, registry_dir?, trajectories?, dry_run~)` flow: package to `<job>/upload` → print each `Packaged <agent> → runs/<run> (<benchmark>)` → stop on `--dry-run` → clone/fetch checkout (`MOONHARBOR_REGISTRY_DIR`, default `.moonharbor/registry`; existing origin check as today) → branch `upload/<run>` or `upload/<job>` from `origin/<base>` → **refuse** if `benchmarks/<b>/benchmark.toml` is missing or `runs/<run>` exists (before pushing anything) → if any trajectory files exist, `push_trajectories(trajectory_store(env MOONHARBOR_TRAJECTORIES), <job>/upload/trajectories, "Add trajectories for <runs>")`, else ref `{dataset: <store id or "local">, revision: ""}` with empty trials → stamp → write stub `agents/<family>/README.md` (`---\nname: <family>\nhomepage:\nrepo:\n---\nTODO: describe this agent's design choices.\n`) when missing → copy `data/runs` into checkout → `git add runs agents` → commit `Add <benchmark> results: <families>` → push / fork / `gh pr create` as today, PR body lists runs and the trajectory dataset+revision and says `moonharborhub check` runs in CI.
  - `default_registry = "git@github.com:SalmonAI99/moonharborhub-submissions.git"`.

- [ ] **Step 1: Failing tests** `trajectories_wbtest.mbt`: `trajectory_store(None)` is `HuggingFace("SalmonAI99/moonharborhub-trajectories")`; `trajectory_store(Some("/tmp/x"))`, `Some("./x")`, `Some("file:/tmp/x")` are `Dir`; `async test "dir store"` copies a tree and returns revision `local`.
- [ ] **Step 2: Failing integration test** in `upload_wbtest.mbt` `async test "upload to local registry"`: create a temp bare repo seeded with `benchmarks/swe-agi-v4/benchmark.toml` on `main`; call `upload` with new optional parameters `registry_dir?` (overrides `MOONHARBOR_REGISTRY_DIR`) and `trajectories?` (overrides `MOONHARBOR_TRAJECTORIES`) pointing at temp dirs; `upload(job, registry=<bare>)` → bare repo has branch `upload/<run>` containing `runs/<run>/run.json` with `trajectories.revision == "local"` and `agents/openseek/README.md` stub; trajectory dir has `runs/<run>/trials/t1/trajectory.json`. Second `upload` of the same job → fails with `already in the registry` and the trajectory dir is unchanged (Review Focus 5). A job whose only trajectory is > 8 MiB → succeeds with `trials: []` (Review Focus 1). A registry without `benchmarks/swe-agi-v4` → fails `benchmark swe-agi-v4 is not in the registry`.
- [ ] **Step 3:** `moon test cmd/main` — FAIL. **Step 4:** implement. **Step 5:** PASS.
- [ ] **Step 6:** Commit `feat(upload): trajectories to Hugging Face, PRs to moonharborhub-submissions`.

### Task 10: `moonharbor view` on the new hub

**Files:** Modify `cmd/main/report.mbt` (`serve_hub`), `cmd/main/commands.mbt` (view description), add `cmd/main/view_wbtest.mbt`

**Interfaces:**
- Consumes: `package_job` (Task 8); hub CLI `build`/`serve` (Task 5).
- Produces:
  - `async fn stage_view(jobs : Array[String], dir : String, hub_src : String) -> Int` — empties `dir`, copies `<hub_src>/submissions-template/benchmarks` and `/agents` into `dir/data`, packages each job into `dir` (unmappable or baseline-only jobs print `skip <job>: <reason>`), returns number of runs.
  - `fn jobs_signature(jobs : Array[String]) -> String` — concatenation of each job's trial-folder names that have `result.json` (so a newly finished trial changes it).
  - `serve_hub(job : String?, port : Int32)`: `src = MOONHARBOR_HUB_SRC` default `../moonharborhub`, require `<src>/src/cmd/moonharborhub/main.mbt` (else the existing "not found … `--static`" error with the new path); jobs = the one job or every dir under `@terminal.jobs_root()`; `dir = .moonharbor/view`; stage; build via `moon -C <src> run --release src/cmd/moonharborhub -- build --data <abs dir>/data --out <abs dir>/site --blog <abs src>/blog --static <abs src>/static --trajectories <abs dir>/trajectories`; then in a task group: one task runs `moon -C <src> run --release src/cmd/moonharborhub -- serve --dir <abs dir>/site --port <port>`; another loops every 5 s (`@async.sleep(5000)`), recomputes `jobs_signature`, and on change re-stages and rebuilds (the builder's tmp+rename keeps the served dir consistent).

- [ ] **Step 1: Failing test** `view_wbtest.mbt` `async test "stage_view"`: two fixture jobs (one `swe-agi-v4` openseek, one `swe-agi-v3`) and a fake hub_src with `submissions-template/benchmarks/swe-agi-v4/benchmark.toml` → returns 1, `dir/data/runs/<run>/run.json` exists, `dir/data/benchmarks/swe-agi-v4/benchmark.toml` exists. `test "signature changes"`: adding `trials/t3/result.json` changes `jobs_signature`.
- [ ] **Step 2:** FAIL. **Step 3:** implement. **Step 4:** PASS.
- [ ] **Step 5:** Commit `feat(view): build and serve the new hub over local jobs`.

### Task 11: Docs

**Files:** Modify `README.md` (section "Results hub: view and upload"), `ARCHITECTURE.md` if it mentions the hub/registry

- [ ] **Step 1:** Rewrite the section: hub repo `SalmonAI99/moonharborhub` (site at `https://salmonai99.github.io/moonharborhub/`), submissions `SalmonAI99/moonharborhub-submissions`, trajectories on Hugging Face (`MOONHARBOR_TRAJECTORIES`, `HF_TOKEN`), the five benchmarks and the dataset-folder mapping, baselines not uploaded, partial runs unranked, new layout, `view` needs `../moonharborhub` (`MOONHARBOR_HUB_SRC`), `view --static` unchanged. Remove references to `moonBench-submissions` and `../moonbitlangBench` for the hub.
- [ ] **Step 2:** `grep -n "moonBench-submissions\|moonbitlangBench" README.md ARCHITECTURE.md` → no hub-related hits. Commit `docs: new hub, submissions and trajectory store`.

---

## Part C — Seed and end-to-end check (local only)

### Task 12: Seed local stand-ins and verify the site

**Files:** Create `~/Projects/moonharborhub/scripts/seed-local.sh` (documented, re-runnable; uses only temp/scratch paths)

- [ ] **Step 1:** Script: `ROOT=${1:?scratch dir}`; create `$ROOT/submissions.git` (bare) from `submissions-template` (`git init`, commit on `main`, push to the bare repo); `export MOONHARBOR_REGISTRY_DIR=$ROOT/registry MOONHARBOR_TRAJECTORIES=$ROOT/trajectories`; for each job in `~/Projects/moonharbor/.moonharbor/jobs`, run `./moonharbor upload <job> --registry $ROOT/submissions.git` from the moonharbor repo, logging refusals (expected for `swe-agi`, `swe-agi-v3`, `terminal-bench/fix-git`, baseline-only jobs); then in a scratch clone merge every `upload/*` branch into `main` and push to the bare repo; clone `main` to `$ROOT/data`.
- [ ] **Step 2:** Run it with `ROOT=<session scratchpad>/seed`. Expected: uploads succeed for every job on the five benchmarks with a non-baseline agent (from the current jobs list: swe-agi-v4 ×4 incl. two csv partials and one codex+openseek, programbench-2, swe-bench-pro-10, moonbit-swe-test ×4, terminal-bench-4 openseek+codex); others are refused with a clear message.
- [ ] **Step 3:** Seeded runs have `revision: "local"`, which `check` rejects by design; run `moonharborhub check --data $ROOT/data` and confirm the only errors are the `revision` format ones (proves the rest validates). Then `build --data $ROOT/data --out $ROOT/site --blog blog --trajectories $ROOT/trajectories` and `serve --dir $ROOT/site --port 8765`.
- [ ] **Step 4:** Verify with curl: home lists 5 benchmarks; `benchmarks/swe-agi-v4/` has a ranked openseek run and the csv runs under "Partial runs"; `benchmarks/swe-bench-pro/` shows `partial (10/731 tasks)`; `agents/openseek/` shows the intro and runs on ≥ 4 benchmarks; a trial page's `data-src` file exists under `$ROOT/site/trajectories/…`; `grep -rl "/Users/" $ROOT/site $ROOT/data` → no hits. Open one trial page in a browser (or headless) and confirm the trajectory renders.
- [ ] **Step 5:** In moonharbor: `./moonharbor view` serves the same content from local jobs at `127.0.0.1:8080` (curl the home page). Stop servers by PID.
- [ ] **Step 6:** Commit `chore: local seed script` in moonharborhub. Report to the user: URLs to look at locally, the refused jobs, and the remaining go-live steps (create the Hugging Face dataset, `HF_TOKEN`, `HUB_DISPATCH_TOKEN` secret, push both repos, enable Pages, seed for real) — **without doing any of them**.

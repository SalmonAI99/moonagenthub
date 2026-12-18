///|
/// Default results registry; `--registry` or MOONHARBOR_REGISTRY overrides it.
let default_registry = "git@github.com:SalmonAI99/moonharborhub-submissions.git"

///|
/// Trajectories larger than this are not stored.
let max_upload_bytes : Int32 = 8 * 1024 * 1024

///|
/// The registry's `check` rejects trial files (result.json, tests.json,
/// instruction.md) larger than this.
let max_trial_file_bytes : Int32 = 1024 * 1024

///|
/// Size of `s` encoded as UTF-8.
fn utf8_length(s : String) -> Int32 {
  let mut n = 0
  for c in s {
    let code = c.to_int()
    n += if code < 0x80 {
      1
    } else if code < 0x800 {
      2
    } else if code < 0x10000 {
      3
    } else {
      4
    }
  }
  n
}

///|
/// Secret values shorter than this are not redacted (too likely to match
/// ordinary text).
let min_secret_length : Int32 = 8

///|
/// Replace every occurrence of each secret value with `<redacted:NAME>`.
fn redact(text : String, secrets : Array[(String, String)]) -> String {
  let mut out = text
  for entry in secrets {
    let (name, value) = entry
    if value.length() >= min_secret_length {
      out = out.replace_all(old=value, new="<redacted:\{name}>")
    }
  }
  out
}

///|
fn slugify(text : String) -> String {
  let out = StringBuilder()
  let mut dash = false
  for c in text.to_lower() {
    if (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') {
      if dash && out.to_string().length() > 0 {
        out.write_char('-')
      }
      dash = false
      out.write_char(c)
    } else {
      dash = true
    }
  }
  let s = out.to_string()
  if s.is_empty() {
    "run"
  } else {
    s
  }
}

///|
fn base_name(path : String) -> String {
  match path.split("/").filter(p => !p.is_empty()).collect().last() {
    Some(p) => p.to_owned()
    None => path
  }
}

///|
/// The five MoonHarbor benchmarks the registry accepts.
let benchmark_ids : Array[String] = [
  "swe-agi-v4", "programbench", "swe-bench-pro", "terminal-bench", "swe-bench-mbt",
]

///|
/// Benchmark id and the path component that named it.
fn benchmark_match(dataset : String) -> (String, String)? {
  for part in dataset.split("/") {
    let low = part.to_lower()
    if low == "swe-agi-v4" {
      return Some(("swe-agi-v4", part.to_owned()))
    }
    if low.has_prefix("programbench") {
      return Some(("programbench", part.to_owned()))
    }
    if low.has_prefix("swe-bench-pro") {
      return Some(("swe-bench-pro", part.to_owned()))
    }
    if low.has_prefix("terminal-bench-4") {
      return Some(("terminal-bench", part.to_owned()))
    }
    if low.has_prefix("moonbit-swe-test") {
      return Some(("swe-bench-mbt", part.to_owned()))
    }
  }
  None
}

///|
fn benchmark_id(dataset : String) -> String? {
  benchmark_match(dataset).map(m => m.0)
}

///|
/// The dataset folder naming the benchmark variant, e.g. `swe-agi-v4` for
/// `.moonharbor/swe-agi-v4/csv`. Only this name is uploaded, never the path.
fn dataset_variant(dataset : String) -> String {
  match benchmark_match(dataset) {
    Some((_, part)) => part
    None => base_name(dataset)
  }
}

///|
/// `moonharbor-openseek:0.9.2` -> `("openseek", "0.9.2")`.
fn agent_family(name : String) -> (String, String) {
  let rest = name.strip_prefix("moonharbor-").unwrap_or(name)
  let (family, version) = match rest.find(":") {
    Some(i) => (rest[:i].to_owned(), rest[i + 1:].to_owned())
    None => (rest.to_owned(), "")
  }
  let family = match family {
    "claude" => "claude-code"
    "react" => "mini-swe"
    f => f
  }
  (slugify(family), version)
}

///|
fn is_baseline(name : String) -> Bool {
  name == "oracle" || name == "nop"
}

///|
#derive(Eq, Debug)
struct PackagedRun {
  benchmark : String
  run_id : String
  agent : String
  agent_name : String
  trajectory_trials : Array[String]
}

///|
/// `https://github.com/owner/repo(.git)` or `git@github.com:owner/repo(.git)`.
fn github_repo(url : String) -> String? {
  let rest = match url.strip_prefix("https://github.com/") {
    Some(r) => r
    None =>
      match url.strip_prefix("git@github.com:") {
        Some(r) => r
        None => return None
      }
  }
  let rest = rest.strip_suffix("/").unwrap_or(rest)
  let rest = rest.strip_suffix(".git").unwrap_or(rest)
  match rest.split("/").collect() {
    [owner, repo] if !owner.is_empty() && !repo.is_empty() =>
      Some("\{owner}/\{repo}")
    _ => None
  }
}

///|
async fn git(dir : String, args : Array[String]) -> (Int32, String) {
  let (code, out, err) = @process.collect_output("git", ["-C", dir, ..args])
  (code, out.text() + err.text())
}

///|
async fn git_ok(dir : String, args : Array[String]) -> String {
  let (code, out) = git(dir, args)
  guard code == 0 else { fail("git \{args.join(" ")} failed: \{out.trim()}") }
  out.trim().to_owned()
}

///|
/// Write `data/runs/<run>/` (run.json, results) and
/// `trajectories/runs/<run>/` for each agent of a job into `staging`.
/// Local paths are reduced to task names: the registry is public.
async fn package_job(
  job : String,
  staging : String,
  benchmark? : String,
  only_agent? : String,
  secrets? : Array[(String, String)],
) -> Array[PackagedRun] {
  let meta = @json.parse(read(job + "/job.json"))
  guard meta is { "version": 1, "config": config, .. } else {
    fail("unsupported job version")
  }
  let get = (key : String) => {
    match config {
      Object(fields) => fields.get(key).unwrap_or(Json::null())
      _ => Json::null()
    }
  }
  let text = (key : String) => {
    match get(key) {
      String(s) => s
      _ => ""
    }
  }
  let bench = match benchmark {
    Some(b) => {
      let b = slugify(b)
      guard benchmark_ids.contains(b) else {
        fail("unknown benchmark \{b} (one of: \{benchmark_ids.join(", ")})")
      }
      b
    }
    None =>
      match benchmark_id(text("dataset")) {
        Some(b) => b
        None =>
          fail(
            "dataset \{dataset_variant(text("dataset"))} is not a MoonHarbor benchmark (one of: \{benchmark_ids.join(", ")})",
          )
      }
  }
  let images : Map[String, String] = Map([])
  if meta is { "agents": Array(agents), .. } {
    for a in agents {
      if a is { "name": String(n), "image": String(i), .. } {
        images[n] = i
      }
    }
  }
  let job_name = base_name(job)
  let created = match job_name.find("-") {
    Some(i) => @string.parse_int64(job_name[:i]) catch { _ => 0L }
    None => 0L
  }
  // Values of forwarded variables (and the Hugging Face token) in this
  // environment are redacted from every packaged file. Tests pass `secrets`.
  let secrets = match secrets {
    Some(s) => s
    None => {
      let names = ["HF_TOKEN"]
      if get("forward") is Array(fwd) {
        for f in fwd {
          if f is String(n) && !names.contains(n) {
            names.push(n)
          }
        }
      }
      let out = []
      for n in names {
        if @env.get_env_var(n) is Some(v) {
          out.push((n, v))
        }
      }
      out
    }
  }
  let home = match @env.get_env_var("HOME") {
    Some(h) if h.length() > 1 => Some(h)
    _ => None
  }
  let scrub_home = (s : String) => {
    match home {
      Some(h) => s.replace_all(old=h, new="~")
      None => s
    }
  }
  // Pass 1: finished trials, grouped by agent.
  let trials : Array[(String, @trial.Trial)] = []
  let agents : Array[String] = []
  let mut skipped_baseline = false
  for id in @fs.readdir(job + "/trials", sort=true) {
    let src = job + "/trials/" + id
    guard @fs.can_read(src + "/result.json") else { continue }
    let trial : @trial.Trial = @json.from_json(
      @json.parse(read(src + "/result.json")),
    )
    if only_agent is Some(a) && a != trial.agent {
      continue
    }
    if is_baseline(trial.agent) {
      skipped_baseline = true
      continue
    }
    if !agents.contains(trial.agent) {
      agents.push(trial.agent)
    }
    trials.push((id, trial))
  }
  guard !agents.is_empty() else {
    if skipped_baseline {
      fail("only baseline agents (oracle/nop); nothing to upload")
    }
    fail("no finished trials to upload")
  }
  // Two agents of one family in a job get their version in the run id.
  let family_count : Map[String, Int32] = Map([])
  for a in agents {
    let (f, _) = agent_family(a)
    family_count[f] = family_count.get(f).unwrap_or(0) + 1
  }
  let packaged : Map[String, PackagedRun] = Map([])
  let counts : Map[String, Int32] = Map([])
  let tasks : Map[String, Array[String]] = Map([])
  for a in agents {
    let (f, v) = agent_family(a)
    let run_id = if family_count.get(f).unwrap_or(0) > 1 {
      slugify(job_name + "-" + f + "-" + slugify(v))
    } else {
      slugify(job_name + "-" + f)
    }
    for other, p in packaged {
      guard p.run_id != run_id else {
        fail("agents \{other} and \{a} would get the same run id \{run_id}")
      }
    }
    packaged[a] = {
      benchmark: bench,
      run_id,
      agent: f,
      agent_name: a,
      trajectory_trials: [],
    }
    tasks[a] = []
    @fs.mkdir("\{staging}/data/runs/\{run_id}/trials", recursive=true)
  }
  // Pass 2: write trials.
  for entry in trials {
    let (id, trial) = entry
    let run = packaged[trial.agent]
    let src = job + "/trials/" + id
    counts[trial.agent] = counts.get(trial.agent).unwrap_or(0) + 1
    let dst = "\{staging}/data/runs/\{run.run_id}/trials/\{id}"
    @fs.mkdir(dst)
    let task = base_name(trial.task)
    if !tasks[trial.agent].contains(task) {
      tasks[trial.agent].push(task)
    }
    // Task paths and the home folder are local details; the registry is public.
    let scrub = (s : String) => {
      scrub_home(redact(s, secrets).replace_all(old=trial.task, new=task))
    }
    // Refuse files the registry check would reject, before anything is pushed.
    let write_trial_file = async fn(name : String, body : String) {
      guard utf8_length(body) <= max_trial_file_bytes else {
        fail(
          "\{id}/\{name} is over 1 MiB; the registry rejects it. Shorten it and retry.",
        )
      }
      @fs.write_file(dst + "/" + name, body)
    }
    write_trial_file(
      "result.json",
      scrub(ToJson::to_json({ ..trial, task, }).stringify()),
    )
    for name in ["tests.json", "instruction.md"] {
      let path = src + "/" + name
      guard @fs.can_read(path) else { continue }
      write_trial_file(name, scrub(read(path)))
    }
    let tpath = src + "/trajectory.json"
    if @fs.can_read(tpath) {
      let body = read(tpath)
      if body.length() > max_upload_bytes {
        println("note: \{id}/trajectory.json is over 8 MiB; not uploaded")
      } else {
        let tdst = "\{staging}/trajectories/runs/\{run.run_id}/trials/\{id}"
        @fs.mkdir(tdst, recursive=true)
        @fs.write_file(tdst + "/trajectory.json", scrub(body))
        run.trajectory_trials.push(id)
      }
    }
  }
  let out = []
  for a in agents {
    let run = packaged[a]
    let (_, version) = agent_family(a)
    let doc : Json = {
      "version": 2,
      "id": run.run_id,
      "benchmark": bench,
      "agent": run.agent,
      "agent_name": a,
      "agent_version": version,
      "agent_image": images.get(a).unwrap_or(""),
      "model": text("model"),
      "created_ms": created.to_double(),
      "job": job_name,
      "tasks": Json::array(tasks[a].map(t => Json::string(t))),
      "config": {
        "samples": get("samples"),
        "steps": get("steps"),
        "timeout": get("timeout"),
        "network": get("network"),
        "inference_only": get("inference_only"),
        "concurrency": get("concurrency"),
        // Variable names only: values are never in job.json.
        "forward": get("forward"),
        "dataset": dataset_variant(text("dataset")),
      },
      "trajectories": Json::null(),
    }
    @fs.write_file(
      "\{staging}/data/runs/\{run.run_id}/run.json",
      scrub_home(redact(doc.stringify(indent=2) + "\n", secrets)),
    )
    out.push(run)
  }
  out
}

///|
fn agent_stub(family : String) -> String {
  "---\nname: \{family}\nhomepage:\nrepo:\n---\nTODO: describe this agent's design choices.\n"
}

///|
/// Package a job, store its trajectories, and open a pull request against the
/// results registry.
async fn upload(
  job : String,
  benchmark? : String,
  agent? : String,
  registry? : String,
  registry_dir? : String,
  trajectories? : String,
  dry_run~ : Bool = false,
) -> Unit {
  let job = @fs.realpath(job)
  let staging = job + "/upload"
  if @fs.exists(staging) {
    @fs.rmdir(staging, recursive=true)
  }
  let runs = package_job(job, staging, benchmark?, only_agent?=agent)
  for r in runs {
    println("Packaged \{r.agent_name} → runs/\{r.run_id} (\{r.benchmark})")
  }
  if dry_run {
    println("Dry run: review \{staging}, then rerun without --dry-run.")
    return
  }
  let url = match registry {
    Some(u) => u
    None => @env.get_env_var("MOONHARBOR_REGISTRY").unwrap_or(default_registry)
  }
  let checkout = match registry_dir {
    Some(d) => d
    None =>
      @env.get_env_var("MOONHARBOR_REGISTRY_DIR").unwrap_or(
        ".moonharbor/registry",
      )
  }
  if !@fs.exists(checkout + "/.git") {
    let code = @process.run("git", ["clone", "--quiet", url, checkout])
    guard code == 0 else { fail("git clone \{url} failed") }
  } else {
    let origin = git_ok(checkout, ["remote", "get-url", "origin"])
    guard origin == url else {
      fail(
        "\{checkout} tracks \{origin}, not \{url}; set MOONHARBOR_REGISTRY_DIR to another folder",
      )
    }
    git_ok(checkout, ["fetch", "--quiet", "origin"]) |> ignore
  }
  let base = match
    git(checkout, ["symbolic-ref", "--short", "refs/remotes/origin/HEAD"]) {
    (0, head) =>
      head.trim().strip_prefix("origin/").unwrap_or("main").to_owned()
    _ => "main"
  }
  let first = runs[0]
  let branch = if runs.length() == 1 {
    "upload/\{first.run_id}"
  } else {
    "upload/" + slugify(base_name(job))
  }
  // Drop leftovers of a failed earlier upload.
  git_ok(checkout, ["checkout", "--quiet", "-f", "-B", branch, "origin/" + base])
  |> ignore
  git_ok(checkout, ["clean", "-fdq"]) |> ignore
  // Refuse before anything is pushed anywhere.
  for r in runs {
    guard @fs.exists("\{checkout}/benchmarks/\{r.benchmark}/benchmark.toml") else {
      fail("benchmark \{r.benchmark} is not in the registry")
    }
    guard !@fs.exists("\{checkout}/runs/\{r.run_id}") else {
      fail("runs/\{r.run_id} is already in the registry")
    }
  }
  let store = trajectory_store(
    match trajectories {
      Some(t) => Some(t)
      None => @env.get_env_var("MOONHARBOR_TRAJECTORIES")
    },
  )
  let run_list = runs.map(r => "runs/\{r.run_id}").join(", ")
  let tref = if runs.any(r => !r.trajectory_trials.is_empty()) {
    let r = push_trajectories(
      store,
      staging + "/trajectories",
      "Add trajectories for \{run_list}",
    )
    println("Trajectories: \{r.dataset} @ \{r.revision}")
    r
  } else {
    let dataset = match store {
      HuggingFace(id) => id
      Dir(_) => "local"
    }
    { dataset, revision: "", }
  }
  stamp_trajectories(staging + "/data", runs, tref)
  // Stub agent pages for new families.
  for r in runs {
    let readme = "\{staging}/data/agents/\{r.agent}/README.md"
    if !@fs.exists("\{checkout}/agents/\{r.agent}/README.md") &&
      !@fs.exists(readme) {
      @fs.mkdir("\{staging}/data/agents/\{r.agent}", recursive=true)
      @fs.write_file(readme, agent_stub(r.agent))
    }
  }
  guard @process.run("cp", ["-R", staging + "/data/.", checkout + "/"]) == 0 else {
    fail("copy into registry checkout failed")
  }
  git_ok(checkout, ["add", "runs", "agents"]) |> ignore
  let families = []
  for r in runs {
    if !families.contains(r.agent) {
      families.push(r.agent)
    }
  }
  let title = "Add \{first.benchmark} results: \{families.join(", ")}"
  // Commit even when no git identity is configured; fill in only what is missing.
  let identity = []
  if git(checkout, ["config", "user.name"]).0 != 0 {
    identity.push_iter(["-c", "user.name=moonharbor"].iter())
  }
  if git(checkout, ["config", "user.email"]).0 != 0 {
    identity.push_iter(["-c", "user.email=moonharbor@localhost"].iter())
  }
  if !identity.is_empty() {
    println("note: no git identity configured; committing as moonharbor")
  }
  git_ok(checkout, [..identity, "commit", "--quiet", "-m", title]) |> ignore
  // Maintainers push a branch; others push to a fork.
  let mut head = branch
  let pushed = git(checkout, [
      "push", "--quiet", "--force-with-lease", "-u", "origin", branch,
    ]).0 ==
    0
  let repo = github_repo(url)
  if !pushed {
    guard repo is Some(r) else { fail("git push to \{url} failed") }
    guard @process.run("gh", ["repo", "fork", r, "--clone=false"]) == 0 else {
      fail("push failed and `gh repo fork` failed; check `gh auth status`")
    }
    let (_, login) = @process.collect_stdout("gh", [
      "api", "user", "--jq", ".login",
    ])
    let login = login.text().trim().to_owned()
    let name = r.split("/").collect()[1].to_owned()
    let fork = "https://github.com/\{login}/\{name}.git"
    git_ok(checkout, ["push", "--quiet", "--force", fork, branch]) |> ignore
    head = "\{login}:\{branch}"
  }
  match repo {
    None =>
      println("Pushed \{branch} to \{url}. Open a pull request into \{base}.")
    Some(r) => {
      let revision = if tref.revision.is_empty() {
        "none (no trajectories)"
      } else {
        tref.revision
      }
      let body =
        $|Results uploaded with `moonharbor upload`.
        $|
        $|Runs: \{run_list}
        $|
        $|Trajectories: `\{tref.dataset}` at revision `\{revision}`
        $|
        $|`moonharborhub check` runs in CI.
      let (code, out, err) = @process.collect_output("gh", [
        "pr", "create", "--repo", r, "--base", base, "--head", head, "--title", title,
        "--body", body,
      ])
      if code == 0 {
        println("Pull request: " + out.text().trim().to_owned())
      } else {
        println(
          "Pushed \{head}. Open a pull request: https://github.com/\{r}/compare/\{base}...\{head}",
        )
        println(err.text().trim())
      }
    }
  }
}

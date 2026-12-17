///|
/// Default results registry; `--registry` or MOONHARBOR_REGISTRY overrides it.
let default_registry = "https://github.com/SalmonAI99/moonBench-submissions.git"

///|
/// Registry checks reject larger files (see the hub's `check`).
let max_upload_bytes : Int32 = 8 * 1024 * 1024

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
/// Must match the hub's `benchmark_of_dataset`.
fn benchmark_of(dataset : String) -> String {
  let low = dataset.to_lower()
  if low.contains("swe-agi") ||
    low.contains("sweagi") ||
    low.contains("swe_agi") {
    "swe-agi"
  } else if low.contains("programbench") {
    "programbench"
  } else if low.contains("moonbit-swe") {
    "moonbit-swe"
  } else {
    slugify(base_name(dataset))
  }
}

///|
/// The dataset folder naming the benchmark variant, e.g. `swe-agi-v4` for
/// `.moonharbor/swe-agi-v4/csv`. Only this name is uploaded, never the path.
fn dataset_variant(dataset : String) -> String {
  for part in dataset.split("/") {
    let low = part.to_lower()
    if low.contains("swe-agi") ||
      low.contains("sweagi") ||
      low.contains("swe_agi") ||
      low.contains("programbench") ||
      low.contains("moonbit-swe") {
      return part.to_owned()
    }
  }
  base_name(dataset)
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
/// Write `benchmarks/<b>/runs/<run>/` for each agent of a job into `staging`.
/// Local paths are reduced to task names: the registry is public.
async fn package_job(
  job : String,
  staging : String,
  benchmark? : String,
  only_agent? : String,
) -> Array[(String, String, String)] {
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
    Some(b) => slugify(b)
    None => benchmark_of(text("dataset"))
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
  let home = match @env.get_env_var("HOME") {
    Some(h) if h.length() > 1 => Some(h)
    _ => None
  }
  let runs : Map[String, String] = Map([])
  let counts : Map[String, Int32] = Map([])
  let written = []
  for id in @fs.readdir(job + "/trials", sort=true) {
    let src = job + "/trials/" + id
    guard @fs.can_read(src + "/result.json") else { continue }
    let trial : @trial.Trial = @json.from_json(
      @json.parse(read(src + "/result.json")),
    )
    if only_agent is Some(a) && a != trial.agent {
      continue
    }
    let run_id = slugify(job_name + "-" + trial.agent)
    let run_dir = "\{staging}/benchmarks/\{bench}/runs/\{run_id}"
    if !runs.contains(trial.agent) {
      runs[trial.agent] = run_id
      @fs.mkdir(run_dir + "/trials", recursive=true)
      written.push((bench, run_id, trial.agent))
    }
    counts[trial.agent] = counts.get(trial.agent).unwrap_or(0) + 1
    let dst = run_dir + "/trials/" + id
    @fs.mkdir(dst)
    let task = base_name(trial.task)
    // Task paths and the home folder are local details; the registry is public.
    let scrub = (s : String) => {
      let s = s.replace_all(old=trial.task, new=task)
      match home {
        Some(h) => s.replace_all(old=h, new="~")
        None => s
      }
    }
    @fs.write_file(
      dst + "/result.json",
      scrub(ToJson::to_json({ ..trial, task, }).stringify()),
    )
    for
      name in [
        "tests.json", "trajectory.json", "trajectory.jsonl", "instruction.md",
      ] {
      let path = src + "/" + name
      guard @fs.can_read(path) else { continue }
      let body = read(path)
      if name.has_prefix("trajectory") && body.length() > max_upload_bytes {
        println("note: \{id}/\{name} is over 8 MiB; not uploaded")
        continue
      }
      @fs.write_file(dst + "/" + name, scrub(body))
    }
  }
  guard !written.is_empty() else { fail("no finished trials to upload") }
  for entry in written {
    let (_, run_id, agent) = entry
    let run_dir = "\{staging}/benchmarks/\{bench}/runs/\{run_id}"
    let run : Json = {
      "version": 1,
      "id": run_id,
      "benchmark": bench,
      "agent": agent,
      "model": text("model"),
      "created_ms": created.to_double(),
      "job": job_name,
      "trials": counts.get(agent).unwrap_or(0),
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
        "image": images.get(agent).unwrap_or(""),
      },
    }
    @fs.write_file(run_dir + "/run.json", run.stringify(indent=2) + "\n")
  }
  written
}

///|
/// Package a job and open a pull request against the results registry.
async fn upload(
  job : String,
  benchmark? : String,
  agent? : String,
  registry? : String,
  dry_run~ : Bool = false,
) -> Unit {
  let job = @fs.realpath(job)
  let staging = job + "/upload"
  if @fs.exists(staging) {
    @fs.rmdir(staging, recursive=true)
  }
  let runs = package_job(job, staging, benchmark?, only_agent?=agent)
  for r in runs {
    println("Packaged \{r.2} → benchmarks/\{r.0}/runs/\{r.1}")
  }
  if dry_run {
    println("Dry run: review \{staging}, then rerun without --dry-run.")
    return
  }
  let url = match registry {
    Some(u) => u
    None => @env.get_env_var("MOONHARBOR_REGISTRY").unwrap_or(default_registry)
  }
  let checkout = @env.get_env_var("MOONHARBOR_REGISTRY_DIR").unwrap_or(
    ".moonharbor/registry",
  )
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
    "upload/\{first.1}"
  } else {
    "upload/" + slugify(base_name(job))
  }
  git_ok(checkout, ["checkout", "--quiet", "-B", branch, "origin/" + base])
  |> ignore
  for r in runs {
    let target = "\{checkout}/benchmarks/\{r.0}/runs/\{r.1}"
    guard !@fs.exists(target) else {
      fail("benchmarks/\{r.0}/runs/\{r.1} is already in the registry")
    }
  }
  if !@fs.exists(checkout + "/benchmarks") {
    @fs.mkdir(checkout + "/benchmarks")
  }
  guard @process.run("cp", [
      "-R",
      staging + "/benchmarks/.",
      checkout + "/benchmarks/",
    ]) ==
    0 else {
    fail("copy into registry checkout failed")
  }
  git_ok(checkout, ["add", "benchmarks"]) |> ignore
  let names = runs.map(r => r.2).join(", ")
  let title = "Add \{first.0} results: \{names}"
  git_ok(checkout, ["commit", "--quiet", "-m", title]) |> ignore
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
      let body =
        $|Results uploaded with `moonharbor upload`.
        $|
        $|Runs: \{runs.map(r => "benchmarks/\{r.0}/runs/\{r.1}").join(", ")}
        $|
        $|Check locally with `hub check` before merging.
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

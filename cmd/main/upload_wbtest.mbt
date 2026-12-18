///|
test "registry URLs and names" {
  assert_eq(
    github_repo("https://github.com/SalmonAI99/moonBench-submissions.git"),
    Some("SalmonAI99/moonBench-submissions"),
  )
  assert_eq(github_repo("git@github.com:o/r.git"), Some("o/r"))
  assert_eq(github_repo("/tmp/upstream.git"), None)
  assert_eq(slugify("1797-ab/Mini SWE"), "1797-ab-mini-swe")
}

///|
test "benchmark ids" {
  assert_eq(benchmark_id(".moonharbor/swe-agi-v4/csv"), Some("swe-agi-v4"))
  assert_eq(benchmark_id(".moonharbor/swe-agi-v3"), None)
  assert_eq(benchmark_id(".moonharbor/swe-agi"), None)
  assert_eq(benchmark_id(".moonharbor/programbench-2"), Some("programbench"))
  assert_eq(
    benchmark_id(".moonharbor/swe-bench-pro-qute"),
    Some("swe-bench-pro"),
  )
  assert_eq(
    benchmark_id(".moonharbor/terminal-bench-4"),
    Some("terminal-bench"),
  )
  assert_eq(benchmark_id(".moonharbor/terminal-bench/fix-git"), None)
  assert_eq(
    benchmark_id("../swe-bench-mbt/out/moonbit-swe-test/moonbitlang__async-704"),
    Some("swe-bench-mbt"),
  )
  assert_eq(benchmark_id("out/moonbit-swe-train"), None)
  assert_eq(dataset_variant(".moonharbor/swe-agi-v4/csv"), "swe-agi-v4")
  assert_eq(dataset_variant("/home/u/examples/tasks"), "tasks")
}

///|
test "agent family" {
  assert_eq(agent_family("moonharbor-openseek:0.9.2"), ("openseek", "0.9.2"))
  assert_eq(agent_family("moonharbor-openseek:amd64"), ("openseek", "amd64"))
  assert_eq(agent_family("moonharbor-codex:0.178.0"), ("codex", "0.178.0"))
  assert_eq(agent_family("openseek"), ("openseek", ""))
  assert_eq(agent_family("claude"), ("claude-code", ""))
  assert_eq(agent_family("react"), ("mini-swe", ""))
  assert_true(is_baseline("oracle") && is_baseline("nop"))
}

///|
async fn fixture(
  root : String,
  dataset : String,
  agents : Array[String],
  model~ : String = "m1",
) -> String {
  let job = root + "/1797000000000-abc"
  let task = root + "/data/swe-agi-v4/toml"
  @fs.mkdir(job + "/trials", recursive=true)
  let list = agents
    .map(a => "{\"name\":\"\{a}\",\"image\":\"sha256:feed\"}")
    .join(",")
  @fs.write_file(
    job + "/job.json",
    "{\"version\":1,\"config\":{\"dataset\":\"\{dataset}\",\"model\":\"\{model}\",\"samples\":1,\"steps\":20,\"timeout\":60,\"network\":false,\"inference_only\":true,\"forward\":[\"OPENAI_API_KEY\"]},\"agents\":[\{list}]}",
  )
  for i, a in agents {
    let t = job + "/trials/t\{i + 1}"
    @fs.mkdir(t)
    @fs.write_file(
      t + "/result.json",
      "{\"version\":1,\"id\":\"t\{i + 1}\",\"agent\":\"\{a}\",\"task\":\"\{task}\",\"image\":\"\",\"elapsed_ms\":\"5\",\"outcome\":{\"reason\":\"error\",\"steps\":0,\"score\":{\"passed\":false,\"reward\":0,\"detail\":\"\"}},\"error\":\"missing \{task}/solution.sh\"}",
    )
    @fs.write_file(t + "/trajectory.json", "{\"task\":\"\{task}\"}")
    @fs.write_file(t + "/trajectory.jsonl", "{\"task\":\"\{task}\"}\n")
    @fs.write_file(t + "/agent.stdout", "not uploaded")
  }
  job
}

///|
async test "package_job layout" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let job = fixture(root, root + "/data/swe-agi-v4", [
    "moonharbor-openseek:0.9.2", "oracle",
  ])
  // Unfinished trial: skipped.
  @fs.mkdir(job + "/trials/t9")
  @fs.write_file(job + "/trials/t9/trajectory.jsonl", "")
  let staging = root + "/staging"
  let runs = package_job(job, staging)
  let id = "1797000000000-abc-openseek"
  assert_eq(runs, [
    {
      benchmark: "swe-agi-v4",
      run_id: id,
      agent: "openseek",
      agent_name: "moonharbor-openseek:0.9.2",
      trajectory_trials: ["t1"],
    },
  ])
  let run = staging + "/data/runs/" + id
  let meta = @json.parse(read(run + "/run.json"))
  assert_true(
    meta
    is {
      "version": 2,
      "id": "1797000000000-abc-openseek",
      "benchmark": "swe-agi-v4",
      "agent": "openseek",
      "agent_name": "moonharbor-openseek:0.9.2",
      "agent_version": "0.9.2",
      "agent_image": "sha256:feed",
      "model": "m1",
      "created_ms": 1797000000000.0,
      "tasks": ["toml"],
      "trajectories": Null,
      "config": {
        "steps": 20,
        "inference_only": true,
        "forward": ["OPENAI_API_KEY"],
        "dataset": "swe-agi-v4",
        ..
      },
      ..
    },
  )
  assert_false(@fs.exists(staging + "/data/runs/1797000000000-abc-oracle"))
  assert_false(@fs.exists(run + "/trials/t2"))
  assert_false(@fs.exists(run + "/trials/t9"))
  assert_false(@fs.exists(run + "/trials/t1/trajectory.json"))
  assert_false(@fs.exists(run + "/trials/t1/trajectory.jsonl"))
  assert_false(@fs.exists(run + "/trials/t1/agent.stdout"))
  let result = read(run + "/trials/t1/result.json")
  assert_true(result.contains("\"task\":\"toml\""))
  assert_true(result.contains("missing toml/solution.sh"))
  let traj = staging + "/trajectories/runs/\{id}/trials/t1/trajectory.json"
  assert_true(@fs.exists(traj))
  for p in [read(run + "/run.json"), result, read(traj)] {
    assert_false(p.contains(root))
  }
}

///|
async test "same family twice" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let job = fixture(root, "x/swe-agi-v4", [
    "moonharbor-openseek:0.9.2", "moonharbor-openseek:amd64",
  ])
  let runs = package_job(job, root + "/staging")
  assert_eq(runs.map(r => r.run_id), [
    "1797000000000-abc-openseek-0-9-2", "1797000000000-abc-openseek-amd64",
  ])
}

///|
async test "unknown dataset refused" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let job = fixture(root, "x/swe-agi-v3", ["moonharbor-openseek:0.9.2"])
  let r = Ok(package_job(job, root + "/staging")) catch {
    e => Err(e.to_string())
  }
  assert_true(r is Err(e) && e.contains("is not a MoonHarbor benchmark"))
  let ok = package_job(job, root + "/staging", benchmark="programbench")
  assert_eq(ok[0].benchmark, "programbench")
}

///|
async test "baselines only refused" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let job = fixture(root, "x/swe-agi-v4", ["oracle"])
  let r = Ok(package_job(job, root + "/staging")) catch {
    e => Err(e.to_string())
  }
  assert_true(r is Err(e) && e.contains("only baseline agents"))
}

///|
async test "home is scrubbed everywhere" {
  guard @env.get_env_var("HOME") is Some(home) && home.length() > 1 else {
    return
  }
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let job = fixture(
    root,
    "x/swe-agi-v4",
    ["moonharbor-openseek:0.9.2"],
    model=home + "/models/m",
  )
  @fs.write_file(job + "/trials/t1/trajectory.json", "{\"p\":\"\{home}/x\"}")
  let runs = package_job(job, root + "/staging")
  let id = runs[0].run_id
  let meta = read("\{root}/staging/data/runs/\{id}/run.json")
  assert_false(meta.contains(home))
  assert_true(meta.contains("~/models/m"))
  let traj = read(
    "\{root}/staging/trajectories/runs/\{id}/trials/t1/trajectory.json",
  )
  assert_false(traj.contains(home))
  assert_true(traj.contains("~/x"))
}

///|
async test "colliding run ids refused" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let job = fixture(root, "x/swe-agi-v4", ["claude", "moonharbor-claude-code"])
  let r = Ok(package_job(job, root + "/staging")) catch {
    e => Err(e.to_string())
  }
  assert_true(r is Err(e) && e.contains("same run id"))
}

///|
async fn sh(dir : String, args : Array[String]) -> String {
  let (code, out, err) = @process.collect_output(
    "git",
    ["-C", dir, "-c", "user.name=t", "-c", "user.email=t@t", ..args],
  )
  guard code == 0 else { fail("git failed: \{err.text()}") }
  out.text()
}

///|
async fn seed_registry(root : String, with_benchmark : Bool) -> String {
  let bare = root + "/registry.git"
  let seed = root + "/seed"
  guard @process.run("git", ["init", "--quiet", "-b", "main", seed]) == 0 else {
    fail("git init failed")
  }
  if with_benchmark {
    @fs.mkdir(seed + "/benchmarks/swe-agi-v4", recursive=true)
    @fs.write_file(
      seed + "/benchmarks/swe-agi-v4/benchmark.toml",
      "name = \"SWE-AGI v4\"\n",
    )
  } else {
    @fs.write_file(seed + "/README.md", "x")
  }
  sh(seed, ["add", "."]) |> ignore
  sh(seed, ["commit", "--quiet", "-m", "seed"]) |> ignore
  guard @process.run("git", ["clone", "--quiet", "--bare", seed, bare]) == 0 else {
    fail("bare clone failed")
  }
  bare
}

///|
fn[T] err_text(r : Result[T, String]) -> String {
  match r {
    Err(e) => e
    Ok(_) => ""
  }
}

///|
async test "upload to local registry" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let bare = seed_registry(root, true)
  let job = fixture(root, "x/swe-agi-v4", ["moonharbor-openseek:0.9.2"])
  let store = root + "/store"
  let id = "1797000000000-abc-openseek"
  upload(
    job,
    registry=bare,
    registry_dir=root + "/checkout",
    trajectories=store,
  )
  let shown = sh(bare, ["show", "upload/\{id}:runs/\{id}/run.json"])
  assert_true(
    @json.parse(shown)
    is {
      "trajectories": {
        "dataset": "local",
        "revision": "local",
        "trials": ["t1"],
        ..
      },
      ..
    },
  )
  let readme = sh(bare, ["show", "upload/\{id}:agents/openseek/README.md"])
  assert_true(readme.has_prefix("---\nname: openseek\n"))
  assert_true(@fs.exists("\{store}/runs/\{id}/trials/t1/trajectory.json"))
  // Second upload: merge the first branch, then it must be refused.
  let scratch = root + "/scratch"
  guard @process.run("git", ["clone", "--quiet", bare, scratch]) == 0 else {
    fail("clone failed")
  }
  sh(scratch, ["merge", "--quiet", "origin/upload/\{id}"]) |> ignore
  sh(scratch, ["push", "--quiet", "origin", "HEAD:main"]) |> ignore
  @fs.rmdir(store, recursive=true)
  let r = Ok(
    upload(
      job,
      registry=bare,
      registry_dir=root + "/checkout",
      trajectories=store,
    ),
  ) catch {
    e => Err(e.to_string())
  }
  assert_true(err_text(r).contains("already in the registry"))
  assert_false(@fs.exists(store))
}

///|
async test "oversize trajectory uploads without trials" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let bare = seed_registry(root, true)
  let job = fixture(root, "x/swe-agi-v4", ["moonharbor-openseek:0.9.2"])
  @fs.write_file(
    job + "/trials/t1/trajectory.json",
    String::make(8 * 1024 * 1024 + 1, 'a'),
  )
  let store = root + "/store"
  upload(
    job,
    registry=bare,
    registry_dir=root + "/checkout",
    trajectories=store,
  )
  let id = "1797000000000-abc-openseek"
  let shown = sh(bare, ["show", "upload/\{id}:runs/\{id}/run.json"])
  assert_true(
    @json.parse(shown)
    is { "trajectories": { "trials": [], "revision": "", .. }, .. },
  )
  assert_false(@fs.exists(store))
}

///|
async test "benchmark missing from registry" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let bare = seed_registry(root, false)
  let job = fixture(root, "x/swe-agi-v4", ["moonharbor-openseek:0.9.2"])
  let store = root + "/store"
  let r = Ok(
    upload(
      job,
      registry=bare,
      registry_dir=root + "/checkout",
      trajectories=store,
    ),
  ) catch {
    e => Err(e.to_string())
  }
  assert_true(
    err_text(r).contains("benchmark swe-agi-v4 is not in the registry"),
  )
  assert_false(@fs.exists(store))
}

///|
async test "leftovers in the checkout are cleaned" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let bare = seed_registry(root, true)
  let job = fixture(root, "x/swe-agi-v4", ["moonharbor-openseek:0.9.2"])
  let id = "1797000000000-abc-openseek"
  guard @process.run("git", ["clone", "--quiet", bare, root + "/checkout"]) == 0 else {
    fail("clone failed")
  }
  @fs.mkdir("\{root}/checkout/runs/\{id}", recursive=true)
  @fs.write_file("\{root}/checkout/runs/\{id}/run.json", "stale")
  upload(
    job,
    registry=bare,
    registry_dir=root + "/checkout",
    trajectories=root + "/store",
  )
  let shown = sh(bare, ["show", "upload/\{id}:runs/\{id}/run.json"])
  assert_true(shown.contains("\"version\""))
}

///|
async test "forwarded secret values are redacted" {
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let key = "sk-test-0123456789abcdef"
  let hf = "hf_fakeTokenValue42"
  let job = fixture(root, "x/swe-agi-v4", ["moonharbor-openseek:0.9.2"], model=key)
  let t = job + "/trials/t1"
  @fs.write_file(t + "/trajectory.json", "{\"env\":\"\{key} \{hf} short\"}")
  @fs.write_file(t + "/instruction.md", "use \{key}\n")
  @fs.write_file(
    t + "/tests.json",
    "{\"version\":1,\"tests\":[{\"suite\":\"s\",\"name\":\"n\",\"status\":\"failed\",\"message\":\"\{hf}\"}]}",
  )
  let r = read(t + "/result.json").replace_all(old="\"error\":\"", new="\"error\":\"\{key} ")
  @fs.write_file(t + "/result.json", r)
  let runs = package_job(job, root + "/staging", secrets=[
    ("OPENAI_API_KEY", key),
    ("HF_TOKEN", hf),
    ("SHORT", "short"),
  ])
  let id = runs[0].run_id
  let run = "\{root}/staging/data/runs/\{id}"
  let files = [
    read(run + "/run.json"),
    read(run + "/trials/t1/result.json"),
    read(run + "/trials/t1/tests.json"),
    read(run + "/trials/t1/instruction.md"),
    read("\{root}/staging/trajectories/runs/\{id}/trials/t1/trajectory.json"),
  ]
  for f in files {
    assert_false(f.contains(key))
    assert_false(f.contains(hf))
  }
  assert_true(files[0].contains("<redacted:OPENAI_API_KEY>"))
  assert_true(files[1].contains("<redacted:OPENAI_API_KEY>"))
  assert_true(files[2].contains("<redacted:HF_TOKEN>"))
  assert_true(files[3].contains("use <redacted:OPENAI_API_KEY>"))
  // Values under 8 characters are left alone.
  assert_true(files[4].contains("<redacted:HF_TOKEN> short"))
}

///|
async test "trial files over 1 MiB refused" {
  for name in ["instruction.md", "tests.json", "result.json"] {
    let root = @fs.tmpdir(prefix="mh-upload-")
    defer @fs.rmdir(root, recursive=true)
    let job = fixture(root, "x/swe-agi-v4", ["moonharbor-openseek:0.9.2"])
    let t = job + "/trials/t1"
    let big = String::make(1024 * 1024 + 1, 'a')
    match name {
      "instruction.md" => @fs.write_file(t + "/instruction.md", big)
      "tests.json" =>
        @fs.write_file(
          t + "/tests.json",
          "{\"version\":1,\"tests\":[{\"suite\":\"s\",\"name\":\"n\",\"status\":\"failed\",\"message\":\"\{big}\"}]}",
        )
      _ => {
        let r = read(t + "/result.json").replace_all(
          old="\"error\":\"",
          new="\"error\":\"\{big}",
        )
        @fs.write_file(t + "/result.json", r)
      }
    }
    let r = Ok(package_job(job, root + "/staging", secrets=[])) catch {
      e => Err(e.to_string())
    }
    let e = err_text(r)
    assert_true(e.contains("t1/\{name} is over 1 MiB"), msg=e)
  }
  // Exactly 1 MiB is accepted.
  let root = @fs.tmpdir(prefix="mh-upload-")
  defer @fs.rmdir(root, recursive=true)
  let job = fixture(root, "x/swe-agi-v4", ["moonharbor-openseek:0.9.2"])
  @fs.write_file(
    job + "/trials/t1/instruction.md",
    String::make(1024 * 1024, 'a'),
  )
  package_job(job, root + "/staging", secrets=[]) |> ignore
  assert_eq(utf8_length("aé€😀"), 1 + 2 + 3 + 4)
}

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
) -> String {
  let job = root + "/1797000000000-abc"
  let task = root + "/data/swe-agi-v4/toml"
  @fs.mkdir(job + "/trials", recursive=true)
  let list = agents
    .map(a => "{\"name\":\"\{a}\",\"image\":\"sha256:feed\"}")
    .join(",")
  @fs.write_file(
    job + "/job.json",
    "{\"version\":1,\"config\":{\"dataset\":\"\{dataset}\",\"model\":\"m1\",\"samples\":1,\"steps\":20,\"timeout\":60,\"network\":false,\"inference_only\":true,\"forward\":[\"OPENAI_API_KEY\"]},\"agents\":[\{list}]}",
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

///|
async fn view(root : String, export_rollouts : Bool) -> Unit {
  let config = read(root + "/job.json")
  guard @json.parse(config) is { "version": 1, .. } else {
    fail("unsupported job version")
  }
  let rows : Array[@web.Row] = []
  let output = root + "/rollouts.jsonl"
  if export_rollouts {
    @fs.write_file(output, "")
  }
  for id in @fs.readdir(root + "/trials", sort=true) {
    let path = root + "/trials/" + id
    if !@fs.can_read(path + "/result.json") {
      continue
    }
    let result : @trial.Trial = @json.from_json(
      @json.parse(read(path + "/result.json")),
    )
    guard result.version == 1 else { fail("unsupported trial version") }
    let log = read(path + "/trajectory.jsonl")
    // Reports were validated when saved; an unreadable one only loses detail.
    let cases = if @fs.can_read(path + "/tests.json") {
      @score.Report::parse(read(path + "/tests.json")).tests catch {
        _ => []
      }
    } else {
      []
    }
    rows.push(@web.Row::{ trial: result, log, cases, })
    if export_rollouts {
      @fs.write_file(
        output,
        @jsonl.rollout(result, log),
        append=true,
        create_mode=OpenOrCreate,
      )
    }
  }
  @fs.write_file(root + "/index.html", @web.render(config, rows))
  println("Report: " + @fs.realpath(root + "/index.html"))
  if export_rollouts {
    println("Rollouts: " + output)
  }
}

///|
/// Concatenation of every job's finished trial folders (those with result.json).
async fn jobs_signature(jobs : Array[String]) -> String {
  let buf = StringBuilder()
  for job in jobs {
    buf.write_string(job + ":")
    let trials = @fs.readdir(job + "/trials", sort=true) catch { _ => [] }
    for t in trials {
      if @fs.exists(job + "/trials/" + t + "/result.json") {
        buf.write_string(t + ",")
      }
    }
    buf.write_string(";")
  }
  buf.to_string()
}

///|
/// Rebuild `dir` in the submissions layout: hub template data plus every
/// packageable job. Returns the number of runs.
async fn stage_view(
  jobs : Array[String],
  dir : String,
  hub_src : String,
) -> Int {
  @fs.rmdir(dir, recursive=true, allow_missing=true)
  @fs.mkdir(dir + "/data", recursive=true)
  for sub in ["benchmarks", "agents"] {
    let from = hub_src + "/submissions-template/" + sub
    if @fs.exists(from) {
      guard @process.run("cp", ["-R", from, dir + "/data/"]) == 0 else {
        fail("copy of \{from} failed")
      }
    }
  }
  let mut n = 0
  for job in jobs {
    let runs = package_job(job, dir) catch {
      e => {
        println("skip \{job}: \{e}")
        []
      }
    }
    n += runs.length()
  }
  n
}

///|
async fn build_hub(src : String, dir : String) -> Unit {
  let code = @process.run("moon", [
    "-C", src, "run", "--release", "src/cmd/moonharborhub", "--", "build",
    "--data", dir + "/data", "--out", dir + "/site", "--blog", src + "/blog",
    "--static", src + "/static", "--trajectories", dir + "/trajectories",
  ])
  guard code == 0 else { fail("hub build exited with status \{code}") }
}

///|
async fn list_jobs(root : String) -> Array[String] {
  let out = []
  let names = @fs.readdir(root, sort=true) catch { _ => [] }
  for name in names {
    out.push(root + "/" + name)
  }
  out
}

///|
/// Build the MoonHarbor Hub (a separate MoonBit project) over local jobs and
/// serve it, rebuilding when jobs change. MOONHARBOR_HUB_SRC points at its
/// checkout; the default is a sibling folder.
async fn serve_hub(job : String?, port : Int32) -> Unit {
  let src = @env.get_env_var("MOONHARBOR_HUB_SRC").unwrap_or(
    "../moonharborhub",
  )
  guard @fs.can_read(src + "/src/cmd/moonharborhub/main.mbt") else {
    fail(
      "MoonHarbor Hub not found at \{src}. Clone it there or set MOONHARBOR_HUB_SRC. For a single-file report, use `moonharbor view --static`.",
    )
  }
  let src = @fs.realpath(src)
  let root = @terminal.jobs_root()
  @fs.mkdir(root, recursive=true) catch {
    _ => ()
  }
  let jobs_now = async fn() -> Array[String] {
    match job {
      Some(j) => [@fs.realpath(@terminal.job_path(j))]
      None => list_jobs(@fs.realpath(root))
    }
  }
  @fs.mkdir(".moonharbor/view", recursive=true)
  let dir = @fs.realpath(".moonharbor") + "/view"
  let mut jobs = jobs_now()
  let n = stage_view(jobs, dir, src)
  println("staged \{n} run(s)")
  build_hub(src, dir)
  @async.with_task_group(fn(g) {
    g.spawn_bg(async fn() {
      let code = @process.run("moon", [
        "-C", src, "run", "--release", "src/cmd/moonharborhub", "--", "serve",
        "--dir", dir + "/site", "--port", port.to_string(),
      ])
      guard code == 0 else { fail("hub server exited with status \{code}") }
    })
    g.spawn_bg(async fn() {
      let mut sig = jobs_signature(jobs)
      while true {
        @async.sleep(5000)
        jobs = jobs_now() catch { _ => jobs }
        let now = jobs_signature(jobs)
        if now != sig {
          sig = now
          println("jobs changed; rebuilding")
          stage_view(jobs, dir, src) |> ignore
          build_hub(src, dir) catch {
            e => println("rebuild failed: \{e}")
          }
        }
      }
    })
  })
}

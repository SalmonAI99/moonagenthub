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
/// Run the MoonHarbor Hub (a separate MoonBit project) over local jobs.
/// MOONHARBOR_HUB_SRC points at its checkout; the default is a sibling folder.
async fn serve_hub(job : String?, port : Int32) -> Unit {
  let src = @env.get_env_var("MOONHARBOR_HUB_SRC").unwrap_or(
    "../moonbitlangBench",
  )
  guard @fs.can_read(src + "/src/cmd/hub/main.mbt") else {
    fail(
      "MoonHarbor Hub not found at \{src}. Clone it there or set MOONHARBOR_HUB_SRC. For a single-file report, use `moonharbor view --static`.",
    )
  }
  let target = match job {
    Some(j) => @terminal.job_path(j)
    None => {
      let root = @terminal.jobs_root()
      @fs.mkdir(root, recursive=true) catch {
        _ => ()
      }
      root
    }
  }
  let src = @fs.realpath(src)
  let code = @process.run("moon", [
    "-C",
    src,
    "run",
    "--release",
    "src/cmd/hub",
    "--",
    "serve",
    "--jobs",
    @fs.realpath(target),
    "--catalogs",
    src + "/catalogs",
    "--port",
    port.to_string(),
  ])
  guard code == 0 else { fail("hub exited with status \{code}") }
}

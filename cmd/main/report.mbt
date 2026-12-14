///|
async fn view(root : String, export_rollouts : Bool) -> Unit {
  let config = read(root + "/job.json")
  guard @json.parse(config) is { "version": 1, .. } else {
    fail("unsupported job version")
  }
  let rows = []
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
    rows.push((result, log))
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

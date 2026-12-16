///|
/// Stage optional grading assets only after the agent has exited. Keep them
/// outside /work so they are not part of the submitted or saved workspace.
///
/// The verifier may write a per-test report to `$MOONHARBOR_REPORT` (see
/// `@score.Report`). It is validated, saved as `<trial>/tests.json`, and turns
/// the reward into the fraction of graded tests that passed. Without a report,
/// the counts come from a `moon test` summary line, if the output has one.
pub async fn verify(
  name : String,
  task : String,
  trial : String,
) -> @score.Score {
  let args = ["exec", "-i"]
  let dir = @docker.checked([
    "exec", name, "mktemp", "-d", "/tmp/moonharbor.XXXXXXXX",
  ])
  let assets = task + "/verifier"
  if @fs.exists(assets) {
    @docker.checked(["cp", @fs.realpath(assets) + "/.", name + ":" + dir])
    |> ignore
    args.append(["-e", "MOONHARBOR_VERIFIER=" + dir])
  }
  let report = dir + "/.moonharbor-tests.json"
  args.append(["-e", "MOONHARBOR_REPORT=" + report])
  args.append([name, "/bin/sh", "-eu"])
  let (code, out, err) = @docker.docker(args, input=task + "/verify.sh")
  // Only exit 1 means a wrong answer. Other verifier failures are errors.
  guard code == 0 || code == 1 else { fail("verifier error: " + err + out) }
  let tests = match collect(name, report, trial) {
    Some(t) => Some(t)
    // Without a report, use the `moon test` summary when it matches the exit
    // status. Counts only: there is no per-test tests.json.
    None =>
      match @score.Tests::from_summary(out + err) {
        Some(t) if (code == 0) == (t.failed == 0) && t.total > 0 => Some(t)
        _ => None
      }
  }
  if tests is Some(t) {
    guard (code == 0) == (t.failed == 0) else {
      fail(
        "verifier error: exit \{code} disagrees with report (\{t.failed} failed)",
      )
    }
  }
  let reward = match tests {
    Some(t) => t.fraction()
    None => if code == 0 { 1.0 } else { 0.0 }
  }
  { passed: code == 0, reward, detail: out + err, tests, }
}

///|
let max_report_bytes : Int32 = 16 * 1024 * 1024

///|
/// Copy, validate and normalize the optional report. No report is not an error.
async fn collect(
  name : String,
  report : String,
  trial : String,
) -> @score.Tests? {
  let raw = trial + "/tests.raw"
  if @docker.docker(["cp", name + ":" + report, raw]).0 != 0 {
    return None
  }
  defer (@fs.remove(raw) catch { _ => () })
  guard @fs.kind(raw, follow_symlink=false) is Regular else {
    fail("verifier error: test report is not a regular file")
  }
  let bytes = @fs.read_file(raw).binary()
  guard bytes.length() <= max_report_bytes else {
    fail("verifier error: test report is too large")
  }
  let parsed = @score.Report::parse(@utf8.decode_lossy(bytes)) catch {
    e => fail("verifier error: invalid test report: \{e}")
  }
  @fs.write_file(trial + "/tests.json", ToJson::to_json(parsed).stringify())
  Some(parsed.counts())
}

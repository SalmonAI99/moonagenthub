///|
test "results saved before test reports still load" {
  let old : @score.Score = @json.from_json(
    @json.parse("{\"passed\":true,\"reward\":1,\"detail\":\"\"}"),
  )
  assert_true(old.tests is None)
}

///|
test "report counts and partial reward" {
  let report = @score.Report::parse(
    (
      #|{"version":1,"tests":[
      #| {"suite":"a_test.mbt","name":"x","status":"passed","message":""},
      #| {"suite":"a_test.mbt","name":"y","status":"failed","message":"boom"},
      #| {"suite":"b_test.mbt","name":"z","status":"skipped","message":""}]}
    ),
  )
  let counts = report.counts()
  assert_eq(counts, { total: 3, passed: 1, failed: 1, skipped: 1, })
  assert_eq(counts.fraction(), 0.5)
  let json = ToJson::to_json(report.tests[1]).stringify()
  assert_eq(
    json, "{\"suite\":\"a_test.mbt\",\"name\":\"y\",\"status\":\"failed\",\"message\":\"boom\"}",
  )
}

///|
test "report rejects unknown status and bounds messages" {
  let bad = Some(
    @score.Report::parse(
      "{\"version\":1,\"tests\":[{\"suite\":\"\",\"name\":\"x\",\"status\":\"ok\",\"message\":\"\"}]}",
    ),
  ) catch {
    _ => None
  }
  assert_true(bad is None)
  let long = "m".repeat(5000)
  let report = @score.Report::parse(
    "{\"version\":1,\"tests\":[{\"suite\":\"\",\"name\":\"x\",\"status\":\"failed\",\"message\":\"\{long}\"}]}",
  )
  assert_true(report.tests[0].message.length() < 2100)
}

///|
test "moon test summaries give counts" {
  let out = "Total tests: 3, passed: 3, failed: 0.\nbuild ok\nTotal tests: 98, passed: 94, failed: 4.\n"
  assert_eq(
    @score.Tests::from_summary(out),
    Some({ total: 98, passed: 94, failed: 4, skipped: 0, }),
  )
  assert_eq(@score.Tests::from_summary("Error: [4037]\n"), None)
  assert_eq(
    @score.Tests::from_summary("Total tests: 2, passed: 3, failed: 0."),
    None,
  )
}

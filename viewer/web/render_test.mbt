///|
test "HTML treats configuration as text" {
  let page = @web.render("<script>&bad</script>", [])
  assert_false(page.contains("<script>&bad"))
  assert_true(page.contains("&lt;script&gt;&amp;bad"))
}

///|
fn sample(
  agent : String,
  task : String,
  passed : Int32,
  failed : Int32,
) -> @web.Row {
  let tests : @score.Tests = {
    total: passed + failed,
    passed,
    failed,
    skipped: 0,
  }
  let trial : @trial.Trial = {
    version: 1,
    id: "mh-\{agent}-\{task}",
    agent,
    task: "/data/" + task,
    image: "",
    elapsed_ms: 10,
    outcome: {
      reason: "finish",
      steps: 3,
      score: {
        passed: failed == 0,
        reward: tests.fraction(),
        detail: "",
        tests: Some(tests),
      },
    },
    error: "",
  }
  let cases : Array[@score.Case] = [
    { suite: "x_pub_test.mbt", name: "ok<1>", status: Passed, message: "", },
    { suite: "x_pub_test.mbt", name: "bad", status: Failed, message: "a != b", },
  ]
  { trial, log: "", cases, }
}

///|
test "partial test results appear in the leaderboard, matrix and trial" {
  let page = @web.render("{}", [
    sample("a", "toml", 1, 1),
    sample("b", "toml", 2, 0),
  ])
  assert_true(page.contains("1/2"))
  assert_true(page.contains("50.0%"))
  assert_true(page.contains("ok&lt;1&gt;"))
  assert_true(page.contains("href=\"#mh-a-toml\""))
  // The better agent is ranked first.
  let a = page.find("<tr><td>a</td>").unwrap()
  let b = page.find("<tr><td>b</td>").unwrap()
  assert_true(b < a)
}

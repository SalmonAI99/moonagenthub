///|
test "execute only one fenced command" {
  assert_true(command("```sh\necho hi\n```") == Some("echo hi\n"))
  assert_true(command("DONE\n") is None)
  assert_true(command("not a command") is None)
  assert_true(command("```sh\na\n```\n```sh\nb\n```") is None)
}

///|
async test "retry empty completions without consuming a step" {
  let delays = []
  let responses = ["", "  ", "DONE"]
  let answer = retry_empty(() => responses[delays.length()], ms => {
    delays.push(ms)
  })
  assert_eq(answer, "DONE")
  assert_eq(delays, [1000, 2000])
}

///|
async test "stop after four empty completions" {
  let mut attempts = 0
  let result = retry_empty(
    () => {
      attempts += 1
      ""
    },
    _ => (),
  ) catch {
    _ => "failed"
  }
  assert_eq(result, "failed")
  assert_eq(attempts, 4)
}

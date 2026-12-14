///|
test "v1 action round trips special characters" {
  let action = @sdk.Action::Shell("echo 'hello'\n\"🌙\"")
  assert_true(@sdk.decode(action.encode()) == action)
}

///|
test "unknown protocol version is rejected" {
  let invalid =
    #|{"version":2,"kind":"finish","input":""}
  let rejected = try {
    @sdk.decode(invalid) |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(rejected)
}

///|
test "external policy receives history" {
  let data =
    #|{"version":1,"episode":"demo","instruction":"hi","history":[{"kind":"shell","code":0,"input":"pwd","output":"/work"}]}
  let output = @sdk.respond(data, req => Finish(req.history[0].output))
  assert_true(@sdk.decode(output) == Finish("/work"))
}

///|
test "malformed agent messages never become runner events" {
  assert_true(adapt("{partial") is { "type": "agent", "data": "{partial", .. })
  let bogus =
    #|{"type":"end","passed":true}
  assert_true(
    adapt(bogus) is { "type": "agent", "data": { "type": "end", .. }, .. },
  )
}

///|
test "no implicit container network or environment" {
  let cfg = parse(["--agent", "demo", "--dataset", "tasks"])
  assert_false(cfg.network)
  assert_true(cfg.forward.is_empty())
}

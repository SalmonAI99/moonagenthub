///|
test "malformed agent messages never become runner events" {
  assert_true(adapt("{partial") is { "type": "agent", "data": "{partial", .. })
  let bogus =
    #|{"type":"end","passed":true}
  assert_true(
    adapt(bogus) is { "type": "agent", "data": { "type": "end", .. }, .. },
  )
}

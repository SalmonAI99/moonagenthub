///|
test "Admiral preserves repeated options and supports aliases" {
  guard parser().parse_outcome(argv=[
      "compare", "-a", "nop", "--agent=oracle", "-d", "tasks", "--agent-env", "X",
      "--agent-env", "Y",
    ])
    is Parsed(m) &&
    m.subcommand is Some(("compare", sub)) else {
    fail("compare not parsed")
  }
  assert_true(context(sub).get_strings("agent") == ["nop", "oracle"])
  assert_true(context(sub).get_strings("agent-env") == ["X", "Y"])
}

///|
test "subcommand help and positional counts" {
  assert_true(
    parser().parse_outcome(argv=["init", "agent", "--help"]) is Help(_),
  )
  assert_true(parser().parse_outcome(argv=["show", "one", "two"]) is Failed(_))
  assert_true(
    parser().parse_outcome(argv=["publish", "-d", "tasks"]) is Failed(_),
  )
  assert_true(
    app.render_schema_json() is { "commands": { "trace": _, "run": _, .. }, .. },
  )
}

///|
test "nested model events use agent timestamps relative to trial start" {
  let record : Json = {
    "stream": "stdout",
    "event": {
      "type": "agent",
      "data": {
        "time_ms": "1132",
        "event": { "type": "step", "index": 1, "response": "DONE" },
      },
    },
  }
  assert_eq(timeline_line(record, Some(1000)), "+132 ms  MODEL  #1  DONE")
}

///|
test "untrusted output remains a log, not a result" {
  let record : Json = {
    "stream": "stderr",
    "event": { "type": "agent", "data": "\u001b[31mOops" },
  }
  assert_eq(timeline_line(record, None), "-  stderr  [31mOops")
}

///|
test "short run flags" {
  let cfg = parse([
    "-a", "oracle", "-d", "examples/swe", "-m", "stub", "-n", "1",
  ])
  assert_eq(cfg.model, "stub")
  assert_eq(cfg.dataset, "examples/swe")
  assert_eq(cfg.agents[0], "oracle")
}

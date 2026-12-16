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
test "tool calls show their name, purpose and output" {
  let record : Json = {
    "stream": "stdout",
    "event": {
      "type": "agent",
      "data": {
        "time_ms": 1500,
        "event": {
          "type": "tool",
          "name": "mbtx",
          "description": "Run tests",
          "input": "moon test",
          "output": "ok\n",
          "error": true,
        },
      },
    },
  }
  assert_eq(
    timeline_line(record, Some(1000)),
    "+500 ms  TOOL   mbtx  error  Run tests\nok",
  )
}

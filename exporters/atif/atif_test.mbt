///|
fn trial(reason~ : String = "finish") -> @atif.Trial {
  {
    id: "mh-1",
    agent: "moonharbor-openseek:0.9.2",
    model: "deepseek-flash",
    instruction: "Write a CSV parser.",
    reason,
    error: "",
  }
}

///|
fn lines(text : String) -> Array[Json] {
  text
  .split("\n")
  .filter(l => !l.is_empty())
  .map(l => @json.parse(l.to_owned()) catch { _ => Json::string(l.to_owned()) })
  .collect()
}

///|
test "iso timestamps" {
  assert_eq(@atif.iso_time(0L), "1970-01-01T00:00:00.000Z")
  assert_eq(@atif.iso_time(1797331708327L), "2026-12-15T10:48:28.327Z")
  assert_eq(@atif.iso_time(951_782_400_000L), "2000-02-29T00:00:00.000Z")
}

///|
test "openseek steps carry their tool calls and results" {
  let out = @atif.trajectory(
    trial(),
    lines(
      (
        #|{"time_ms":1000,"event":{"type":"step","index":1,"response":"","reasoning":"Look first.","usage":{"prompt_tokens":10,"completion_tokens":2,"prompt_cache_hit_tokens":4}}}
        #|{"time_ms":1100,"event":{"type":"tool","id":"c1","name":"mbtx","description":"List files","input":"ls","arguments":{"source":"ls","description":"List files"},"output":"a.mbt","error":false}}
        #|{"time_ms":1200,"event":{"type":"tool","id":"c2","name":"mbtx","description":"","input":"{\"k\":1}","output":"boom","error":true}}
        #|{"time_ms":2000,"event":{"type":"step","index":2,"response":"","reasoning":"","usage":null}}
        #|{"time_ms":2100,"event":{"type":"tool","id":"c3","name":"finish","description":"","input":"{}","arguments":{"answer":"Done."},"output":"","error":false}}
        #|{"time_ms":2200,"event":{"type":"terminal","status":"finished","message":"Done."}}
        #|{"time_ms":2300,"event":{"type":"result","status":"completed","reason":null,"steps":2,"usage":{"prompt_tokens":30,"completion_tokens":5,"total_tokens":35}}}
      ),
    ),
  )
  json_inspect(out, content={
    "schema_version": "ATIF-v1.7",
    "session_id": "mh-1",
    "agent": {
      "name": "moonharbor-openseek",
      "version": "0.9.2",
      "model_name": "deepseek-flash",
    },
    "steps": [
      { "step_id": 1, "source": "user", "message": "Write a CSV parser." },
      {
        "step_id": 2,
        "timestamp": "1970-01-01T00:00:01.000Z",
        "source": "agent",
        "message": "",
        "reasoning_content": "Look first.",
        "tool_calls": [
          {
            "tool_call_id": "c1",
            "function_name": "mbtx",
            "arguments": { "source": "ls", "description": "List files" },
            "extra": { "description": "List files" },
          },
          {
            "tool_call_id": "c2",
            "function_name": "mbtx",
            "arguments": { "k": 1 },
          },
        ],
        "observation": {
          "results": [
            { "source_call_id": "c1", "content": "a.mbt" },
            {
              "source_call_id": "c2",
              "content": "boom",
              "extra": { "is_error": true },
            },
          ],
        },
        "metrics": {
          "prompt_tokens": 10,
          "completion_tokens": 2,
          "cached_tokens": 4,
        },
        "llm_call_count": 1,
      },
      {
        "step_id": 3,
        "timestamp": "1970-01-01T00:00:02.000Z",
        "source": "agent",
        "message": "",
        "tool_calls": [
          {
            "tool_call_id": "c3",
            "function_name": "finish",
            "arguments": { "answer": "Done." },
          },
        ],
        "observation": {
          "results": [{ "source_call_id": "c3", "content": "" }],
        },
        "llm_call_count": 1,
      },
    ],
    "final_metrics": {
      "total_prompt_tokens": 30,
      "total_completion_tokens": 5,
      "total_cached_tokens": 0,
      "total_steps": 3,
    },
    "extra": {
      "moonharbor": { "reason": "finish", "agent_status": "completed" },
    },
  })
}

///|
test "mini-swe shell commands and the step limit" {
  let out = @atif.trajectory(
    trial(reason="step_limit"),
    lines(
      (
        #|{"time_ms":"5","event":{"type":"shell","command":"ls -la","code":0,"output":"x"}}
        #|{"time_ms":6,"event":{"type":"step","index":1,"response":"```sh\nmoon test\n```"}}
        #|{"time_ms":7,"event":{"type":"shell","command":"moon test","code":1,"output":"fail"}}
        #|{"time_ms":8,"event":{"type":"step_limit"}}
      ),
    ),
  )
  guard out is { "steps": Array(steps), "final_metrics": totals, .. } else {
    fail("no steps")
  }
  assert_eq(steps.length(), 4)
  json_inspect(steps[1], content={
    "step_id": 2,
    "timestamp": "1970-01-01T00:00:00.005Z",
    "source": "system",
    "message": "$ ls -la",
    "observation": {
      "results": [{ "content": "x", "extra": { "exit_code": 0 } }],
    },
  })
  guard steps[2] is { "tool_calls": calls, "observation": observed, .. } else {
    fail("step 3 has no calls")
  }
  json_inspect(calls, content=[
    {
      "tool_call_id": "call-1",
      "function_name": "shell",
      "arguments": { "command": "moon test" },
    },
  ])
  json_inspect(observed, content={
    "results": [
      {
        "content": "fail",
        "extra": { "exit_code": 1 },
        "source_call_id": "call-1",
      },
    ],
  })
  assert_true(steps[3] is { "message": "[step limit reached]", .. })
  json_inspect(totals, content={ "total_steps": 4 })
}

///|
test "plain output becomes one agent message" {
  let out = @atif.trajectory(
    { ..trial(reason="error"), agent: "custom", error: "timed out", },
    lines(
      "Implemented it.\n- a.mbt\n{\"event\":{\"type\":\"user\",\"content\":\"more\"}}\nok",
    ),
  )
  guard out is { "steps": steps, "agent": agent, "extra": extra, .. } else {
    fail("incomplete trajectory")
  }
  json_inspect(steps, content=[
    { "step_id": 1, "source": "user", "message": "Write a CSV parser." },
    { "step_id": 2, "source": "agent", "message": "Implemented it.\n- a.mbt" },
    { "step_id": 3, "source": "user", "message": "more" },
    { "step_id": 4, "source": "agent", "message": "ok" },
  ])
  json_inspect(agent, content={
    "name": "custom",
    "version": "unknown",
    "model_name": "deepseek-flash",
  })
  json_inspect(extra, content={
    "moonharbor": { "reason": "error", "error": "timed out" },
  })
}

///|
test "model IDs never select an endpoint or get rewritten" {
  for id in ["deepseek-flash", "share/custom", "vendor/model"] {
    let client = compatible("https://example.invalid/api/v1/", id, "")
    assert_eq(client.config.model, id)
    assert_eq(client.config.base_url, "https://example.invalid/api")
  }
}

///|
test "base URL and model must both be explicit" {
  for pair in [("", "model"), ("https://example.invalid", " ")] {
    let (url, model) = pair
    let rejected = try {
      compatible(url, model, "key") |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
async test "binary shell output cannot terminate the agent" {
  let result = tool("printf 'before\\377after'; printf 'err\\300end' >&2")
  assert_true(result.contains("before�aftererr�end"))
}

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
  let responses : Array[Reply] = [Retry("empty"), Retry("empty"), Text("DONE")]
  let answer = request_with_retry(
    _ => responses[delays.length()],
    ms => delays.push(ms),
    max_tokens=4096,
  )
  assert_eq(answer, "DONE")
  assert_eq(delays, [1000, 2000])
}

///|
async test "stop after four empty completions" {
  let mut attempts = 0
  let result = request_with_retry(
    _ => {
      attempts += 1
      Retry("empty")
    },
    _ => (),
    max_tokens=4096,
  ) catch {
    _ => "failed"
  }
  assert_eq(result, "failed")
  assert_eq(attempts, 4)
}

///|
test "completion diagnostics distinguish failure types without echoing bodies" {
  assert_true(
    decode_reply(429, "sensitive")
    is Retry("HTTP 429: rate limit or quota exceeded"),
  )
  assert_true(
    decode_reply(400, "context_length_exceeded")
    is Reject("HTTP 400: context limit exceeded"),
  )
  assert_true(
    decode_reply(200, "not JSON")
    is Retry("HTTP 200: response was not valid JSON"),
  )
  let empty =
    #|{"choices":[{"message":{"content":" "}}]}
  assert_true(
    decode_reply(200, empty) is Retry("HTTP 200: empty completion text"),
  )
}

///|
async test "do not retry rejected requests" {
  let mut calls = 0
  let result = request_with_retry(
    _ => {
      calls += 1
      decode_reply(401, "secret")
    },
    _ => (),
    max_tokens=4096,
  ) catch {
    _ => "failed"
  }
  assert_eq(result, "failed")
  assert_eq(calls, 1)
}

///|
test "output budget is explicit and positive" {
  assert_eq(token_limit(None), 4096)
  let limit = token_limit(Some("8192"))
  let client = compatible(
    "https://example.invalid",
    "model",
    "",
    max_tokens=limit,
  )
  assert_eq(client.config.max_tokens, 8192)
  for invalid in ["0", "-1", "bad"] {
    let rejected = try {
      token_limit(Some(invalid)) |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
async test "discard partial actions and retry with shorter prompt" {
  let partial =
    #|{"choices":[{"finish_reason":"length","message":{"content":"```sh\necho partial\n```"}}]}
  let answer = request_with_retry(
    concise => if concise { Text("DONE") } else { decode_reply(200, partial) },
    _ => (),
    max_tokens=8192,
  )
  assert_eq(answer, "DONE")
}

///|
async test "empty length response retries only once" {
  let empty =
    #|{"choices":[{"finish_reason":"length","message":{"content":null}}]}
  let mut calls = 0
  let result = request_with_retry(
    _ => {
      calls += 1
      decode_reply(200, empty)
    },
    _ => (),
    max_tokens=4096,
  ) catch {
    _ => "failed"
  }
  assert_eq(result, "failed")
  assert_eq(calls, 2)
}

///|
test "history keeps complete recent observations and original instructions" {
  let text = prompt("task", ["old", "new"], budget=3)
  assert_true(
    text.has_prefix("task") && text.has_suffix("new") && !text.contains("old"),
  )
}

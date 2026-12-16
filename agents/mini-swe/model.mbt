///|
/// Model IDs are opaque: only the explicitly configured URL selects the endpoint.
fn provider(model : String) -> @openai.OpenAIProvider raise {
  compatible(
    @env.get_env_var("OPENAI_BASE_URL").unwrap_or(""),
    model,
    @env.get_env_var("OPENAI_API_KEY").unwrap_or(""),
    max_tokens=token_limit(@env.get_env_var("MINI_SWE_MAX_TOKENS")),
  )
}

///|
fn token_limit(value : String?) -> Int32 raise {
  guard value is Some(raw) else { return 4096 }
  let limit : Int32 = @json.from_json(@json.parse(raw)) catch { _ => 0 }
  guard limit > 0 else {
    fail("MINI_SWE_MAX_TOKENS must be a positive integer")
  }
  limit
}

///|
fn compatible(
  url : String,
  model : String,
  key : String,
  max_tokens~ : Int32 = 4096,
) -> @openai.OpenAIProvider raise {
  guard !model.trim().is_empty() else {
    fail("set MOONHARBOR_MODEL or --model")
  }
  guard (url.has_prefix("https://") || url.has_prefix("http://")) &&
    url.split("://").collect() is [_, address] &&
    !address.trim().is_empty() &&
    !address.has_prefix("/") else {
    fail("set OPENAI_BASE_URL to an HTTP or HTTPS endpoint")
  }
  let base = url.strip_suffix("/").unwrap_or(url[:])
  let host = base.strip_suffix("/v1").unwrap_or(base)
  @openai.OpenAIProvider::new_compat(
    host.to_owned(),
    model,
    api_key=key,
    max_tokens~,
  )
}

///|
async fn ask(client : @openai.OpenAIProvider, text : String) -> String {
  // collect_text collapses HTTP and decode failures into an empty string.
  let cfg = client.config
  let headers : Map[String, String] = { "Content-Type": "application/json" }
  if !cfg.api_key.is_empty() {
    headers["Authorization"] = "Bearer " + cfg.api_key
  }
  request_with_retry(
    concise => {
      let prompt = if concise {
        text +
        "\nYour last reply hit the generation limit. Nothing from it was executed. Return only one short fenced sh command. Split large edits across steps. If finished, reply DONE."
      } else {
        text
      }
      let body : Json = {
        "model": cfg.model,
        "max_tokens": cfg.max_tokens,
        "stream": false,
        "messages": [@llm.Message::user(prompt).to_openai_json()],
      }
      let (status, raw) = @ffi.fetch_async(
        cfg.base_url + "/v1/chat/completions",
        "POST",
        ToJson::to_json(headers).stringify(),
        body.stringify(),
        cfg.timeout_sec,
      ) catch {
        _ => return Retry("transport error before receiving an HTTP response")
      }
      decode_reply(status, raw)
    },
    ms => @async.sleep(ms),
    max_tokens=cfg.max_tokens,
  )
}

///|
/// Only fixed diagnostics may reach the trace. Provider errors can echo secrets.
enum Reply {
  Text(String)
  Truncated
  Retry(String)
  Reject(String)
}

///|
fn decode_reply(status : Int32, raw : String) -> Reply {
  if status < 200 || status >= 300 {
    let reason = match status {
      401 | 403 => "check API credentials and model permissions"
      404 => "check the base URL and model ID"
      413 => "request too large"
      429 => "rate limit or quota exceeded"
      400 | 422 =>
        if raw.contains("context_length_exceeded") ||
          raw.contains("maximum context length") {
          "context limit exceeded"
        } else {
          "request rejected; check model ID, request parameters and context length"
        }
      _ => "provider request failed"
    }
    let message = "HTTP \{status}: \{reason}"
    return if status == 408 || status == 429 || status >= 500 {
      Retry(message)
    } else {
      Reject(message)
    }
  }
  let data = @json.parse(raw) catch {
    _ => return Retry("HTTP \{status}: response was not valid JSON")
  }
  match data {
    // Check finish reason before content: even a closed shell block can be partial.
    { "choices": [{ "finish_reason": "length", .. }, ..], .. } => Truncated
    { "choices": [{ "finish_reason": "content_filter", .. }, ..], .. } =>
      Reject("completion blocked (finish_reason=content_filter)")
    { "choices": [{ "message": { "content": String(text), .. }, .. }, ..], .. } if !text
      .trim()
      .is_empty() => Text(text)
    {
      "choices": [{ "message": { "content": String(_) | Null, .. }, .. }, ..],
      ..
    } => Retry("HTTP \{status}: empty completion text")
    _ => Retry("HTTP \{status}: missing choices[0].message.content")
  }
}

///|
async fn request_with_retry(
  request : async (Bool) -> Reply,
  wait : async (Int32) -> Unit,
  max_tokens~ : Int32,
) -> String {
  let delays = [1000, 2000, 4000]
  let mut concise = false
  for attempt = 0 {
    let reason = match request(concise) {
      Truncated => {
        if concise || attempt == delays.length() {
          fail(
            "Generation stopped (finish_reason=length, requested max_tokens=\{max_tokens}). Check the provider's context and output limits; set MINI_SWE_MAX_TOKENS to adjust the output budget.",
          )
        }
        concise = true
        "finish_reason=length; requesting a shorter action"
      }
      Text(text) => return text
      Reject(message) => fail(message)
      Retry(message) => message
    }
    if attempt == delays.length() {
      fail("Model request failed after \{attempt + 1} attempts: \{reason}")
    }
    log_event({
      "type": "model_retry",
      "reason": reason,
      "attempt": attempt + 1,
      "delay_ms": delays[attempt],
      "max_tokens": max_tokens,
    })
    wait(delays[attempt])
    continue attempt + 1
  }
}

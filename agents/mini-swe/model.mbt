///|
/// Agent-owned OpenAI-compatible client. The runner knows no provider formats.
fn provider(model : String) -> @openai.OpenAIProvider raise {
  guard !model.is_empty() else { fail("set MOONHARBOR_MODEL or --model") }
  if model.strip_prefix("share/") is Some(id) {
    guard !id.is_empty() else { fail("specify share/<model-id>") }
    let api = @env.get_env_var("SHARE_LLM_API").unwrap_or("")
    let base = @env.get_env_var("SHARE_LLM_BASE").unwrap_or("")
    let token = @env.get_env_var("SHARE_LLM_TOKEN").unwrap_or(
      @env.get_env_var("SHARELLM_API_KEY").unwrap_or(""),
    )
    let (url, secret) = if api.has_prefix("https://") {
      (api, token)
    } else if api.contains("://") {
      fail("SHARE_LLM_API endpoint must use HTTPS")
    } else {
      (base, if api.is_empty() { token } else { api })
    }
    guard url.has_prefix("https://") && !secret.is_empty() else {
      fail("share/ requires an HTTPS SHARE_LLM_BASE and SHARE_LLM_TOKEN")
    }
    return compatible(url, id.to_owned(), secret)
  }
  let key = @env.get_env_var("OPENAI_API_KEY").unwrap_or("")
  if @env.get_env_var("OPENAI_BASE_URL") is Some(url) {
    return compatible(url, model, key)
  }
  guard key != "" else { fail("set OPENAI_API_KEY or OPENAI_BASE_URL") }
  @openai.OpenAIProvider::new(key, model~)
}

///|
fn compatible(
  url : String,
  model : String,
  key : String,
) -> @openai.OpenAIProvider {
  let base = url.strip_suffix("/").unwrap_or(url[:])
  let host = base.strip_suffix("/v1").unwrap_or(base)
  @openai.OpenAIProvider::new_compat(host.to_owned(), model, api_key=key)
}

///|
async fn ask(client : @openai.OpenAIProvider, text : String) -> String {
  let messages = [@llm.Message::user(text)]
  retry_empty(() => client.collect_text(messages), ms => @async.sleep(ms))
}

///|
/// collect_text also returns empty on transport, HTTP and decoding failures.
async fn retry_empty(
  request : async () -> String,
  wait : async (Int32) -> Unit,
) -> String {
  let delays = [1000, 2000, 4000]
  for attempt in 0..<=delays.length() {
    let response = request()
    if !response.trim().is_empty() {
      return response
    }
    if attempt < delays.length() {
      log_event({
        "type": "model_retry",
        "reason": "no_text",
        "attempt": attempt + 1,
        "delay_ms": delays[attempt],
      })
      wait(delays[attempt])
    }
  }
  fail(
    "No usable model text after 4 attempts. Check provider availability, rate limits and context length; the client also returns empty on HTTP or decoding errors.",
  )
}

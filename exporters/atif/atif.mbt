///|
/// The ATIF version `trajectory` writes. 1.7 added `llm_call_count` and
/// `extra` on tool calls and observation results, which this encoder uses.
pub let schema_version = "ATIF-v1.7"

///|
/// What the runner knows about a trial besides the agent's own output.
pub(all) struct Trial {
  /// Trial id, written as the ATIF `session_id`.
  id : String
  /// Agent image name, such as `moonharbor-openseek:0.9.2`.
  agent : String
  /// Requested model, empty when unknown.
  model : String
  /// The task instruction, written as the first (user) step.
  instruction : String
  /// `finish`, `step_limit`, `timeout`, `error`, ...
  reason : String
  /// Harness error, empty when there was none.
  error : String
}

///|
priv struct Step {
  source : String
  time_ms : Int64?
  mut message : String
  reasoning : String
  calls : Array[Json]
  results : Array[Json]
  metrics : Json?
  /// `Some(1)` for a model reply, `Some(0)` for tool calls the agent reported
  /// without a reply, `None` for plain text the agent printed.
  llm_calls : Int32?
  extra : Json?
}

///|
fn Step::new(
  source : String,
  time_ms : Int64?,
  message : String,
  reasoning~ : String = "",
  metrics~ : Json? = None,
  llm_calls~ : Int32? = None,
  extra~ : Json? = None,
) -> Step {
  {
    source,
    time_ms,
    message,
    reasoning,
    calls: [],
    results: [],
    metrics,
    llm_calls,
    extra,
  }
}

///|
fn Step::to_json(self : Step, id : Int32) -> Json {
  let out : Map[String, Json] = { "step_id": id |> ToJson::to_json }
  if self.time_ms is Some(ms) && ms > 0L {
    out["timestamp"] = iso_time(ms) |> ToJson::to_json
  }
  out["source"] = self.source |> ToJson::to_json
  out["message"] = self.message |> ToJson::to_json
  if !self.reasoning.is_empty() {
    out["reasoning_content"] = self.reasoning |> ToJson::to_json
  }
  if !self.calls.is_empty() {
    out["tool_calls"] = Json::array(self.calls)
  }
  if !self.results.is_empty() {
    out["observation"] = { "results": Json::array(self.results) }
  }
  if self.metrics is Some(m) {
    out["metrics"] = m
  }
  if self.llm_calls is Some(n) {
    out["llm_call_count"] = n |> ToJson::to_json
  }
  if self.extra is Some(e) {
    out["extra"] = e
  }
  Json::object(out)
}

///|
fn text(json : Json?) -> String {
  match json {
    Some(String(s)) => s
    Some(Null) | None => ""
    Some(other) => other.stringify()
  }
}

///|
fn int(json : Json?) -> Int64? {
  match json {
    Some(Number(n, ..)) if n >= 0.0 => Some(n.to_int64())
    // Mini-SWE writes `time_ms` as a string, to keep all 64 bits.
    Some(String(s)) => Some(@string.parse_int64(s)) catch { _ => None }
    _ => None
  }
}

///|
/// Per-step token counts from an OpenAI-style `usage` object.
fn metrics(usage : Json?) -> (Json?, Int64, Int64, Int64) {
  guard usage is Some(Object(_) as u) else { return (None, 0, 0, 0) }
  let prompt = int(get(u, "prompt_tokens"))
  let completion = int(get(u, "completion_tokens"))
  let cached = match int(get(u, "prompt_cache_hit_tokens")) {
    Some(n) => Some(n)
    None =>
      match get(u, "prompt_tokens_details") {
        Some(d) => int(get(d, "cached_tokens"))
        None => None
      }
  }
  guard prompt is Some(_) || completion is Some(_) else {
    return (None, 0, 0, 0)
  }
  let out : Map[String, Json] = Map([])
  if prompt is Some(n) {
    out["prompt_tokens"] = num(n)
  }
  if completion is Some(n) {
    out["completion_tokens"] = num(n)
  }
  if cached is Some(n) {
    out["cached_tokens"] = num(n)
  }
  (
    Some(Json::object(out)),
    prompt.unwrap_or(0),
    completion.unwrap_or(0),
    cached.unwrap_or(0),
  )
}

///|
/// Split `name:version` image tags into ATIF's agent name and version.
fn agent_of(image : String, model : String) -> Json {
  let (name, version) = match image.rev_find(":") {
    Some(i) if i > 0 && !image[i + 1:].contains("/") =>
      (image[:i].to_owned(), image[i + 1:].to_owned())
    _ => (image, "unknown")
  }
  let out : Map[String, Json] = {
    "name": name |> ToJson::to_json,
    "version": version |> ToJson::to_json,
  }
  if !model.is_empty() {
    out["model_name"] = model |> ToJson::to_json
  }
  Json::object(out)
}

///|
/// Build an ATIF trajectory from the lines an agent printed on stdout, each
/// already parsed (`String` when the line was not JSON). Agents report
/// `{"time_ms", "event"}` records:
///
/// - `step` is one model reply (`response`, `reasoning`, `usage`);
/// - `tool` (`id`, `name`, `arguments` or `input`, `output`, `error`) and
///   `shell` (`command`, `code`, `output`) are calls made by the open step;
/// - `user`, `terminal`, `step_limit` and `result` describe the run.
///
/// Consecutive plain-text lines become one agent message. Other records are
/// left out; `trajectory.jsonl` keeps everything.
pub fn trajectory(trial : Trial, output : Array[Json]) -> Json {
  let steps : Array[Step] = []
  if !trial.instruction.is_empty() {
    steps.push(Step::new("user", None, trial.instruction))
  }
  // Index of the agent step later tool calls belong to.
  let mut open : Int32? = None
  let mut plain = false
  let mut last_reply = ""
  let mut answer = ""
  let mut calls = 0
  let mut prompt = 0L
  let mut completion = 0L
  let mut cached = 0L
  let mut counted = false
  let mut usage : Json? = None
  let mut result : Json? = None
  let add = (step : Step) => {
    steps.push(step)
    plain = false
  }
  // Attach a call and its result to the open step, opening one if needed.
  let call = (at : Int64?, call : Json, result : Json) => {
    let i = match open {
      Some(i) => i
      None => {
        add(Step::new("agent", at, "", llm_calls=Some(0)))
        steps.length() - 1
      }
    }
    open = Some(i)
    steps[i].calls.push(call)
    steps[i].results.push(result)
    plain = false
  }
  for data in output {
    let (at, event) = match data {
      { "event": Object(_) as e, .. } => (int(get(data, "time_ms")), e)
      String(line) => {
        if plain {
          let last = steps[steps.length() - 1]
          last.message = last.message + "\n" + line
        } else {
          add(Step::new("agent", None, line))
          plain = true
          open = Some(steps.length() - 1)
        }
        continue
      }
      _ => continue
    }
    match text(get(event, "type")) {
      "step" => {
        let (m, p, c, h) = metrics(get(event, "usage"))
        if m is Some(_) {
          counted = true
          prompt += p
          completion += c
          cached += h
        }
        let reply = text(get(event, "response"))
        add(
          Step::new(
            "agent",
            at,
            reply,
            reasoning=text(get(event, "reasoning")),
            metrics=m,
            llm_calls=Some(1),
          ),
        )
        open = Some(steps.length() - 1)
        if !reply.is_empty() {
          last_reply = reply
        }
      }
      "tool" => {
        calls += 1
        let id = match text(get(event, "id")) {
          "" => "call-\{calls}"
          id => id
        }
        let name = text(get(event, "name"))
        let arguments = match get(event, "arguments") {
          Some(Object(_) as a) => a
          _ =>
            match text(get(event, "input")) {
              "" => Json::empty_object()
              // Older adapters only kept the arguments as JSON text.
              input => {
                let parsed = @json.parse(input) catch { _ => Json::null() }
                match parsed {
                  Object(_) => parsed
                  _ => { "input": input |> ToJson::to_json }
                }
              }
            }
        }
        if name == "finish" && get(arguments, "answer") is Some(String(a)) {
          answer = a
        }
        let tool_call : Map[String, Json] = {
          "tool_call_id": id |> ToJson::to_json,
          "function_name": name |> ToJson::to_json,
          "arguments": arguments,
        }
        if text(get(event, "description")) is d && !d.is_empty() {
          tool_call["extra"] = { "description": d |> ToJson::to_json }
        }
        let observed : Map[String, Json] = {
          "source_call_id": id |> ToJson::to_json,
          "content": text(get(event, "output")) |> ToJson::to_json,
        }
        if get(event, "error") is Some(True) {
          observed["extra"] = { "is_error": true }
        }
        call(at, Json::object(tool_call), Json::object(observed))
      }
      "shell" => {
        let command = text(get(event, "command"))
        let output = text(get(event, "output"))
        let observed : Map[String, Json] = {
          "content": output |> ToJson::to_json,
        }
        if get(event, "code") is Some(Number(_) as code) {
          observed["extra"] = { "exit_code": code }
        }
        match open {
          // Commands the harness ran before the first reply, such as the
          // initial `ls`, are environment output rather than agent actions.
          None => {
            let step = Step::new("system", at, "$ " + command)
            step.results.push(Json::object(observed))
            add(step)
          }
          Some(_) => {
            calls += 1
            let id = "call-\{calls}"
            observed["source_call_id"] = id |> ToJson::to_json
            call(
              at,
              {
                "tool_call_id": id |> ToJson::to_json,
                "function_name": "shell",
                "arguments": { "command": command |> ToJson::to_json },
              },
              Json::object(observed),
            )
          }
        }
      }
      "user" => {
        add(Step::new("user", at, text(get(event, "content"))))
        open = None
      }
      "terminal" => {
        let status = text(get(event, "status"))
        let message = text(get(event, "message"))
        // A finished turn repeats the final answer the trajectory already has.
        if status != "finished" ||
          (message != "" && message != last_reply && message != answer) {
          add(
            Step::new(
              "system",
              at,
              ("[turn \{status}] " + message).trim_end().to_owned(),
              extra=Some({ "terminal": status |> ToJson::to_json }),
            ),
          )
        }
        open = None
      }
      "step_limit" => {
        let stopped = match steps.last() {
          Some(s) =>
            s.extra is Some({ "terminal": String("max_steps_exhausted"), .. })
          None => false
        }
        if !stopped {
          add(
            Step::new(
              "system",
              at,
              "[step limit reached]",
              extra=Some({ "terminal": "step_limit" }),
            ),
          )
        }
        open = None
      }
      "result" => {
        usage = get(event, "usage")
        result = Some(event)
      }
      _ => ()
    }
  }
  // Totals the agent reported win over the per-step sum: it covers calls
  // (retries, subagents) that are not steps.
  let totals : Map[String, Json] = Map([])
  match metrics(usage) {
    (Some(_), p, c, h) => {
      totals["total_prompt_tokens"] = num(p)
      totals["total_completion_tokens"] = num(c)
      totals["total_cached_tokens"] = num(h)
    }
    _ =>
      if counted {
        totals["total_prompt_tokens"] = num(prompt)
        totals["total_completion_tokens"] = num(completion)
        totals["total_cached_tokens"] = num(cached)
      }
  }
  totals["total_steps"] = steps.length() |> ToJson::to_json
  let extra : Map[String, Json] = { "reason": trial.reason |> ToJson::to_json }
  if !trial.error.is_empty() {
    extra["error"] = trial.error |> ToJson::to_json
  }
  if result is Some(r) {
    extra["agent_status"] = text(get(r, "status")) |> ToJson::to_json
  }
  // ATIF requires at least one step.
  if steps.is_empty() {
    steps.push(Step::new("system", None, "[the agent reported nothing]"))
  }
  {
    "schema_version": schema_version |> ToJson::to_json,
    "session_id": trial.id |> ToJson::to_json,
    "agent": agent_of(trial.agent, trial.model),
    "steps": Json::array(steps.mapi((i, s) => s.to_json(i + 1))),
    "final_metrics": Json::object(totals),
    "extra": { "moonharbor": Json::object(extra) },
  }
}

///|
fn pad(n : Int64, width : Int32) -> String {
  let s = n.to_string()
  "0".repeat(width - s.length()) + s
}

///|
/// Milliseconds since the Unix epoch as ISO 8601 UTC, as ATIF expects.
pub fn iso_time(ms : Int64) -> String {
  let days = ms / 86_400_000L
  let rest = ms % 86_400_000L
  // Civil date from days since 1970-01-01 (Howard Hinnant's algorithm).
  let z = days + 719_468L
  let era = z / 146_097L
  let doe = z - era * 146_097L
  let yoe = (doe - doe / 1460L + doe / 36_524L - doe / 146_096L) / 365L
  let doy = doe - (365L * yoe + yoe / 4L - yoe / 100L)
  let mp = (5L * doy + 2L) / 153L
  let day = doy - (153L * mp + 2L) / 5L + 1L
  let month = if mp < 10L { mp + 3L } else { mp - 9L }
  let year = yoe + era * 400L + (if month <= 2L { 1L } else { 0L })
  "\{pad(year, 4)}-\{pad(month, 2)}-\{pad(day, 2)}T\{pad(rest / 3_600_000L, 2)}:\{pad(rest / 60_000L % 60L, 2)}:\{pad(rest / 1000L % 60L, 2)}.\{pad(rest % 1000L, 3)}Z"
}

///|
fn get(json : Json, key : String) -> Json? {
  match json {
    Object(fields) => fields.get(key)
    _ => None
  }
}

///|
/// Parse a saved `agent.stdout`: JSON lines as JSON, other lines as strings,
/// exactly as the runner imports them.
pub fn parse_output(text : String) -> Array[Json] {
  let out = []
  for line in text.split("\n") {
    if !line.is_empty() {
      out.push(@json.parse(line) catch { _ => Json::string(line.to_owned()) })
    }
  }
  out
}

///|
/// A count as a JSON number (`Int64`'s `ToJson` writes a string).
fn num(n : Int64) -> Json {
  Json::number(n.to_double())
}

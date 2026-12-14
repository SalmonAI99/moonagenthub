///|
fn number(s : String, maximum : Int32) -> Int32 raise {
  let n : Int32 = @json.from_json(@json.parse(s))
  guard n > 0 && n <= maximum else { fail("expected 1..\{maximum}") }
  n
}

///|
fn config(ctx : @admiral.Context, release? : String) -> Config raise {
  let dataset = ctx.get_string_required("dataset")
  let agents = match release {
    Some(tag) => [tag]
    None => ctx.get_strings("agent")
  }
  let model = ctx.get_string("model").unwrap_or("")
  let concurrency = number(ctx.get_string_required("concurrency"), 64)
  let samples = number(ctx.get_string_required("samples"), 1000)
  let timeout = number(ctx.get_string_required("timeout"), 86400)
  let steps = number(ctx.get_string_required("steps"), 10000)
  let network = match ctx.get_string_required("agent-network") {
    "bridge" => true
    "none" => false
    _ => fail("--agent-network must be bridge or none")
  }
  let forward = ctx.get_strings("agent-env")
  for v in forward {
    guard !v.is_empty() &&
      !v.contains("=") &&
      !v.has_prefix("MOONHARBOR_") &&
      @env.get_env_var(v) is Some(_) else {
      fail(
        "--agent-env requires a defined environment variable NAME, not a value",
      )
    }
  }
  guard dataset != "" && !agents.is_empty() else {
    fail("--dataset and --agent required")
  }
  {
    dataset,
    agents,
    model,
    concurrency,
    samples,
    timeout,
    steps,
    network,
    forward,
  }
}

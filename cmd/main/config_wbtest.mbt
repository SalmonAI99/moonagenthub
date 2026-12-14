///|
fn parse(args : Array[String]) -> Config raise {
  guard parser().parse_outcome(argv=["run"] + args) is Parsed(m) &&
    m.subcommand is Some((_, sub)) else {
    fail("invalid arguments")
  }
  config(context(sub))
}

///|
test "multiple agents and rollout budgets" {
  let cfg = parse([
    "--agent", "nop", "--agent", "oracle", "--dataset", "demo", "--samples", "3",
    "-n", "4",
  ])
  assert_eq(cfg.samples, 3)
  assert_eq(cfg.concurrency, 4)
  assert_eq(cfg.agents.length(), 2)
}

///|
test "zero concurrency rejected" {
  let bad = try {
    number("0", 64) |> ignore
    false
  } catch {
    _ => true
  }
  assert_true(bad)
}

///|
test "hub keys are single directory names and require pinned versions" {
  assert_eq(release_key("me/demo:0.1"), "me+demo:0.1")
  for invalid in ["demo", "demo:latest", "name:", "foo+bar:1"] {
    let rejected = try {
      release_key(invalid) |> ignore
      false
    } catch {
      _ => true
    }
    assert_true(rejected)
  }
}

///|
test "no implicit container network or environment" {
  let cfg = parse(["--agent", "demo", "--dataset", "tasks"])
  assert_false(cfg.network)
  assert_true(cfg.forward.is_empty())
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

///|
async fn run(cfg : Config, rollout : Bool, pinned? : Agent) -> String {
  let tasks = @generic.discover(cfg.dataset)
  let agents = []
  if pinned is Some(agent) {
    agents.push(agent)
  } else {
    for name in cfg.agents {
      agents.push(resolve_agent(name))
    }
  }
  let count = tasks.length() * agents.length() * cfg.samples
  guard @env.rand(8) is Some(nonce) else { fail("random source unavailable") }
  let root = @terminal.jobs_root() + "/\{@env.now()}-\{@hex.encode(nonce)}"
  @fs.mkdir(root + "/trials", recursive=true)
  let job : Json = {
    "version": 1,
    "tasks": ToJson::to_json(tasks),
    "agents": ToJson::to_json(agents),
    "config": ToJson::to_json(cfg),
    "count": count,
  }
  @fs.write_file(root + "/job.json", job.stringify(indent=2))
  println("\{count} trials → \{root}")
  let mut errors = 0
  let mut passes = 0
  let mut reward = 0.0
  @scheduler.schedule(count, cfg.concurrency, i => {
    let result = @runner.trial(
      root,
      cfg,
      tasks[i / agents.length() % tasks.length()],
      agents[i % agents.length()],
      i,
    )
    match result.status() {
      Error(_) => errors += 1
      Passed => passes += 1
      Failed => ()
    }
    if !(result.status() is Error(_)) {
      reward += result.outcome.score.reward
    }
  })
  let summary : Json = {
    "version": 1,
    "total": count,
    "passed": passes,
    "errors": errors,
    "failed": count - passes - errors,
    // Mean test pass fraction; errors count as zero.
    "mean_reward": if count > 0 {
      reward / count.to_double()
    } else {
      0.0
    },
  }
  @fs.write_file(root + "/summary.json", summary.stringify())
  println(summary.stringify())
  view(root, rollout)
  if errors > 0 {
    fail("\{errors} trial errors")
  }
  root
}

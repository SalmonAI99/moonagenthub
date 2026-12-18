///|
using @runner {type Config, type Agent}

///|
using @generic {manifest}

///|
using @docker {docker, checked, resolve_image}

///|
/// Parse first, then dispatch async work outside Admiral's synchronous callbacks.
async fn cli(args : ArrayView[String]) -> Unit {
  let matches = match parser().parse_outcome(argv=args) {
    Help(s) | Version(s) => {
      println(s)
      return
    }
    Failed(err) => raise err
    Parsed(m) => m
  }
  guard matches.subcommand is Some((cmd, m)) else {
    println(parser().render_help())
    return
  }
  let ctx = context(m)
  let json = ctx.get_bool("json")
  let job = ctx.get_string("job")
  match cmd {
    "jobs" => @terminal.jobs(json)
    "show" => @terminal.show_job(job.unwrap_or("latest"), json)
    "trace" => @terminal.trace(ctx.get_string("trial"), job, json)
    "view" =>
      if ctx.get_bool("static") {
        view(@terminal.job_path(job.unwrap_or("latest")), false)
      } else {
        serve_hub(job, ctx.get_int("port").unwrap_or(8080))
      }
    "atif" => export_atif(@terminal.job_path(job.unwrap_or("latest")))
    "upload" =>
      upload(
        @terminal.job_path(job.unwrap_or("latest")),
        benchmark?=ctx.get_string("benchmark"),
        agent?=ctx.get_string("agent"),
        registry?=ctx.get_string("registry"),
        trajectories?=ctx.get_string("trajectories"),
        dry_run=ctx.get_bool("dry-run"),
      )
    "run" | "compare" | "rollout" => {
      let cfg = config(ctx)
      if cmd == "compare" && cfg.agents.length() < 2 {
        fail("compare needs two agents")
      }
      run(cfg, cmd == "rollout") |> ignore
    }
    "init" => {
      guard m.subcommand is Some(("agent", sub)) else {
        fail("Usage: moonharbor init agent <name>")
      }
      scaffold(context(sub).get_string_required("name"))
    }
    "build" => println(build(ctx.get_string_required("directory")).name)
    "list" => catalog()
    "pull" => {
      let image = ctx.get_string_required("image")
      if image.strip_prefix("hub:") is Some(tag) {
        println(fetch_release(tag.to_owned()).image)
        return
      }
      guard !image.has_prefix("-") else { fail("invalid image") }
      println(checked(["pull", image]))
    }
    "publish" | "push" => {
      let path = ctx.get_string_required("directory")
      let cfg = config(ctx, release=manifest(path + "/agent.toml", "image"))
      let agent = build(path)
      if cmd == "publish" {
        return publish(agent, cfg)
      }
      run(cfg, false, pinned=agent) |> ignore
      guard resolve_image(agent.name) == agent.image else {
        fail("image changed during evaluation")
      }
      println(checked(["push", agent.name]))
    }
    "schema" => println(app.render_schema())
    "completion" =>
      match ctx.get_string_required("shell") {
        "bash" => println(app.render_bash_completion())
        "zsh" => println(app.render_zsh_completion())
        "fish" => println(app.render_fish_completion())
        _ => fail("Expected bash, zsh or fish")
      }
    _ => fail("Unknown command: " + cmd)
  }
}

///|
async fn main {
  cli(@env.args()[1:]) catch {
    err => {
      println("MoonHarbor: \{err}")
      @env.exit(1)
    }
  }
}

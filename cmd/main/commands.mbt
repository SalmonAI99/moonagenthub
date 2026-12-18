///|
/// One command tree drives parsing, help, machine-readable schema and completion.
fn evaluation(
  name : String,
  description : String,
  release~ : Bool = false,
) -> @admiral.CommandDef {
  let options = [
    @admiral.string(
      "dataset",
      short='d',
      required=true,
      description="Task directory or dataset",
    ),
  ]
  if !release {
    options.push(
      @admiral.string(
        "agent",
        short='a',
        required=true,
        description="Repeatable. Docker: source directory, docker:dir, OCI, hub:tag, mini-swe, openseek, codex, claude-code or pi. Trusted host only: local:dir or exec:path. Baselines: nop or oracle.",
      ),
    )
  }
  options.append([
    @admiral.string(
      "model",
      short='m',
      description="Model identifier passed to the agent",
    ),
    @admiral.int(
      "concurrency",
      short='n',
      default=Some(2),
      description="Concurrent trials (1–64)",
    ),
    @admiral.int(
      "samples",
      default=Some(1),
      description="Attempts per task and agent (1–1000)",
    ),
    @admiral.int(
      "steps",
      default=Some(20),
      description="Suggested agent step limit (1–10000)",
    ),
    @admiral.int(
      "timeout",
      default=Some(120),
      description="Whole-trial timeout in seconds (1–86400)",
    ),
    @admiral.string(
      "agent-network",
      default=Some("none"),
      description="Docker agent network: none, inference-only or bridge",
    ),
    @admiral.string(
      "agent-env",
      description="Host variable name to forward to Docker agents (repeatable)",
    ),
  ])
  @admiral.command(
    name~,
    description~,
    options~,
    positionals=if release {
      [
        @admiral.positional(
          "directory",
          required=true,
          description="Agent source directory",
        ),
      ]
    } else {
      []
    },
  )
}

///|
let app : @admiral.CliApp = {
  let json = @admiral.bool("json", description="Print machine-readable JSON")
  let job = @admiral.positional(
    "job",
    description="Job ID or directory (default: latest)",
  )
  @admiral.cli(
    name="moonharbor",
    version="0.1.0",
    description="Benchmark autonomous agents in Docker workspaces",
    commands=[
      evaluation("run", "Benchmark agents"),
      evaluation("compare", "Compare two or more agents on the same tasks"),
      evaluation("rollout", "Run trials and export rollouts.jsonl"),
      @admiral.command(
        name="jobs",
        description="List saved jobs, newest first",
        options=[json],
      ),
      @admiral.command(
        name="show",
        description="Show job scores and trial IDs",
        positionals=[job],
        options=[json],
      ),
      @admiral.command(
        name="trace",
        description="Read a trial timeline or original JSON events",
        positionals=[
          @admiral.positional(
            "trial",
            description="Trial ID; optional for single-trial jobs",
          ),
        ],
        options=[
          json,
          @admiral.string(
            "job",
            description="Restrict lookup to a job ID or directory",
          ),
        ],
      ),
      @admiral.command(
        name="view",
        description="Build and serve the MoonHarbor Hub over local results (all jobs, or one), rebuilding on change",
        positionals=[job],
        options=[
          @admiral.int(
            "port",
            short='p',
            default=Some(8080),
            description="Port",
          ),
          @admiral.bool(
            "static",
            description="Write the job's single-file index.html report instead",
          ),
        ],
      ),
      @admiral.command(
        name="atif",
        description="Write each trial's trajectory.json (ATIF) from its saved output",
        positionals=[job],
      ),
      @admiral.command(
        name="upload",
        description="Open a pull request adding a job's results to the registry",
        positionals=[job],
        options=[
          @admiral.string(
            "benchmark",
            description="Benchmark ID (default: inferred from the dataset)",
          ),
          @admiral.string("agent", description="Only this agent's trials"),
          @admiral.string(
            "registry",
            description="Registry git URL (default: MOONHARBOR_REGISTRY or SalmonAI99/moonharborhub-submissions)",
          ),
          @admiral.string(
            "trajectories",
            description="Trajectory store: Hugging Face dataset or local folder (default: MOONHARBOR_TRAJECTORIES or thomasiloveyousomuch/moonbitlangbench2.0)",
          ),
          @admiral.bool(
            "dry-run",
            description="Package into <job>/upload without committing",
          ),
        ],
      ),
      @admiral.command(
        name="init",
        description="Create a development project",
        subcommands=[
          @admiral.command(
            name="agent",
            description="Scaffold a native MoonBit agent",
            positionals=[@admiral.positional("name", required=true)],
          ),
        ],
      ),
      @admiral.command(name="build", description="Build a Linux agent image", positionals=[
        @admiral.positional("directory", required=true),
      ]),
      evaluation(
        "publish",
        "Benchmark and publish to the directory Hub",
        release=true,
      ),
      @admiral.command(
        name="list",
        description="List agents in the directory Hub",
      ),
      @admiral.command(name="pull", description="Fetch a Hub or OCI agent", positionals=[
        @admiral.positional("image", required=true),
      ]),
      evaluation(
        "push",
        "Benchmark and push an image to an OCI registry",
        release=true,
      ),
      @admiral.command(
        name="schema",
        description="Print the command schema as JSON",
      ),
      @admiral.command(
        name="completion",
        description="Print a shell completion script",
        positionals=[
          @admiral.positional(
            "shell",
            required=true,
            description="bash, zsh, or fish",
          ),
        ],
      ),
    ],
  )
}

///|
/// Admiral defaults to Set and variadic positionals. Use its underlying
/// parser to preserve repeated options and single-value paths and IDs.
fn build_command(cmd : @admiral.CommandDef) -> @argparse.Command {
  if cmd.subcommands.is_empty() &&
    cmd.positionals.is_empty() &&
    !cmd.options.iter().any(opt => opt.name == "agent-env") {
    return @admiral.build_command(cmd)
  }
  let flags = cmd.options
    .filter(opt => opt.type_ == BoolOpt)
    .map(opt => @argparse.FlagArg(opt.name, about=opt.description))
  let options = cmd.options
    .filter(opt => opt.type_ != BoolOpt)
    .map(opt => {
      let short = if opt.short == '\u0000' { None } else { Some(opt.short) }
      let defaults = match opt.default_value {
        Some(value) => [value]
        None => []
      }
      let action : @argparse.OptionAction = if opt.name == "agent" ||
        opt.name == "agent-env" {
        Append
      } else {
        Set
      }
      @argparse.OptionArg(
        opt.name,
        short?,
        about=opt.description,
        required=opt.required,
        action~,
        default_values=defaults,
      )
    })
  let positionals = cmd.positionals.map(p => {
    @argparse.PositionArg(
      p.name,
      about=p.description,
      num_args=@argparse.ValueRange(
        lower=if p.required { 1 } else { 0 },
        upper=1,
      ),
    )
  })
  @argparse.Command(
    cmd.name,
    about=cmd.description,
    options~,
    flags~,
    positionals~,
    subcommands=cmd.subcommands.map(build_command),
  )
}

///|
fn parser() -> @argparse.Command {
  @argparse.Command(
    app.name,
    about=app.description,
    version=app.version,
    subcommands=app.commands.map(build_command),
    arg_required_else_help=true,
  )
}

///|
fn context(m : @argparse.Matches) -> @admiral.Context {
  { flags: m.flags, values: m.values, subcommand: None, }
}

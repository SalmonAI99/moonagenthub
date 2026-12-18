///|
#derive(ToJson)
pub(all) struct Task {
  path : String
  instruction : String
  image : String
  /// Absolute path of the task's Docker Compose file for sidecar services, or
  /// empty. The task container itself is never a compose service.
  compose : String
  /// Limits for the task container. Agent containers keep the defaults.
  resources : Resources
  /// Absolute path of the image's project directory (such as `/app`), or empty.
  /// When set, each trial gets a Docker volume filled from that directory and
  /// mounted at it and at /work in the task and agent containers.
  workdir : String
  /// Docker platform of the task image (such as `linux/amd64`), or empty for
  /// the host's. Only the task container uses it; agents run natively.
  platform : String
  /// `user = "image"`: run the task container as the image's own user (often
  /// root) with Docker's default capabilities and the image's working
  /// directory, instead of the workspace owner with no capabilities.
  image_user : Bool
  /// `network = "internet"`: the task container gets Docker's bridge network.
  /// Agent containers keep their own network settings.
  internet : Bool
  /// `exec = true`: Docker agents get `/moonharbor/tools/task-exec`, which runs
  /// a command in the task container (see environment/docker/exec.mbt).
  exec : Bool
  /// `verifier_image`: grade in a fresh container from this image (resolved
  /// ID) instead of the task container, or empty. See `artifacts`.
  verifier_image : String
  /// Absolute paths copied from the task container into the verifier
  /// container, at the same paths, before `verify.sh` runs there.
  artifacts : Array[String]
  /// Shell command run in the task container after the agent exits and
  /// before the artifacts are copied (for example to write a diff), or empty.
  collect : String
}

///|
/// Task container limits from `task.toml` (`memory_mb`, `cpus`, `pids`).
#derive(ToJson, Eq, Debug)
pub(all) struct Resources {
  memory_mb : Int32
  cpus : Double
  pids : Int32
}

///|
pub fn Resources::default() -> Resources {
  { memory_mb: 512, cpus: 1.0, pids: 128, }
}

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

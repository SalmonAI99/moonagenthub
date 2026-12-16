///|
#derive(ToJson)
pub(all) struct Task {
  path : String
  instruction : String
  image : String
  /// Absolute path of the task's Docker Compose file for sidecar services, or
  /// empty. The task container itself is never a compose service.
  compose : String
}

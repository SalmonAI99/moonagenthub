///|
/// Host agents are trusted executables. Keep the trial's workspace and streams explicit.
pub async fn invoke(
  exe : String,
  dir : String,
  vars : Map[String, String],
) -> Int32 {
  @process.run(
    exe,
    [],
    cwd=dir + "/workspace",
    extra_env=vars,
    stdin=@process.redirect_from_file("/dev/null"),
    stdout=@process.redirect_to_file(dir + "/agent.stdout"),
    stderr=@process.redirect_to_file(dir + "/agent.stderr"),
    cancel_handler=@process.hard_cancel(),
  )
}

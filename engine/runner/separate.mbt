///|
/// Grade in a fresh container from the task's `verifier_image` (Harbor's
/// separate verifier mode). The optional `collect` command runs in the task
/// container first; the `artifacts` then move from the task container to the
/// verifier container at the same paths as a tar stream. The stream is kept as
/// `artifacts.tar` in the trial and never unpacked on the host, so nothing the
/// agent placed there (symlinks included) can reach host paths. The agent
/// never touches the verifier container.
async fn separate_verify(
  task : @task.Task,
  id : String,
  root : String,
) -> @score.Score {
  if task.collect != "" {
    // Like Harbor, a failed collect is not fatal: the tests see what exists.
    // Root's git refuses a workdir volume owned by the workspace owner.
    let (code, _, err) = @docker.docker([
      "exec",
      "-e",
      "GIT_CONFIG_COUNT=1",
      "-e",
      "GIT_CONFIG_KEY_0=safe.directory",
      "-e",
      "GIT_CONFIG_VALUE_0=*",
      id,
      "/bin/sh",
      "-c",
      task.collect,
    ])
    if code != 0 {
      println("note: \{id}: collect exited \{code}: \{err.trim()}")
    }
  }
  let archive = root + "/artifacts.tar"
  if !task.artifacts.is_empty() {
    // GNU tar keeps going past missing paths; the tests decide what that means.
    let paths = task.artifacts.map(a => a.strip_prefix("/").unwrap().to_owned())
    @process.run(
      "docker",
      [
        "exec", id, "tar", "-C", "/", "--ignore-failed-read", "-cf", "-", ..paths,
      ],
      stdin=@process.redirect_from_file("/dev/null"),
      stdout=@process.redirect_to_file(archive),
      stderr=@process.redirect_to_file(root + "/artifacts.log"),
    )
    |> ignore
  }
  let name = id + "-verifier"
  let empty = root + "/verifier-work"
  @fs.mkdir(empty, allow_exist=true)
  let { memory_mb, cpus, pids, } = task.resources
  let args = @resource.limits(
    name,
    empty,
    networks=[if task.internet { "bridge" } else { "none" }],
    memory_mb~,
    cpus~,
    pids~,
    image_user=true,
  )
  if task.platform != "" {
    args.append(["--platform", task.platform])
  }
  args.append([
    "-d",
    "--entrypoint",
    "/bin/sh",
    task.verifier_image,
    "-c",
    "exec sleep infinity",
  ])
  defer @docker.cleanup(name)
  @docker.checked(args) |> ignore
  if @fs.exists(archive) && @fs.file_size(archive) > 0L {
    // Extract only the declared paths: an archive is made in a container the
    // agent may control, so other members (such as /tests) are never written.
    let paths = task.artifacts.map(a => a.strip_prefix("/").unwrap().to_owned())
    let (code, _, err) = @docker.docker(
      ["exec", "-i", name, "tar", "-C", "/", "-xf", "-", "--", ..paths],
      input=archive,
    )
    // Missing artifacts are the agent's failure, for the tests to report.
    let real = err
      .split("\n")
      .filter(l => {
        let l = l.trim()
        l != "" &&
        !l.contains("Not found in archive") &&
        !l.contains("Exiting with failure status")
      })
      .count()
    guard code == 0 || real == 0 else {
      fail("verifier error: artifacts not restored: " + err.trim().to_owned())
    }
  }
  @submission.verify(name, task.path, root)
}

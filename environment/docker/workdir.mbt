///|
/// Give a trial its own copy of the image's project directory (`workdir`,
/// such as /app). Docker fills a new named volume from the image the first
/// time it is mounted; a short helper container then hands the files to the
/// workspace owner, so agents running as that uid can edit them. `body`
/// receives the volume name. The volume is removed afterwards, even after a
/// timeout, once the containers using it are gone.
pub async fn[X] with_workdir(
  name : String,
  image : String,
  dir : String,
  platform~ : String = "",
  body : async (String) -> X,
) -> X {
  let volume = name + "-work"
  checked(["volume", "create", "--label", "moonharbor.trial=" + name, volume])
  |> ignore
  defer remove_volume(volume)
  let uid = checked_process("id", ["-u"])
  let init = name + "-init"
  defer cleanup(init)
  let script =
    #|[ -d "$2" ] && [ -n "$(ls -A "$2")" ] || { echo "image has no files in $2" >&2; exit 3; }
    #|chown -R -h "$1" "$2"
  let platform_args = if platform == "" { [] } else { ["--platform", platform] }
  let (code, _, err) = docker(
    [
      "run",
      "--rm",
      "--name",
      init,
      "--label",
      "moonharbor.trial=" + name,
      "--network=none",
      "--cap-drop=ALL",
      "--cap-add=CHOWN",
      "--cap-add=DAC_READ_SEARCH",
      "--cap-add=FOWNER",
      "--security-opt=no-new-privileges",
      "--user",
      "0",
      "--mount",
      "type=volume,source=\{volume},target=\{dir}",
      ..platform_args,
      "--entrypoint",
      "/bin/sh",
      image,
      "-c",
      script,
      "sh",
      uid,
      dir,
    ],
  )
  guard code == 0 else { fail("workdir \{dir}: \{err.trim()}") }
  body(volume)
}

///|
async fn checked_process(cmd : String, args : Array[String]) -> String {
  let (status, out, _) = @process.collect_output(cmd, args)
  guard status == 0 else { fail(cmd + " failed") }
  out.text().trim().to_owned()
}

///|
async fn remove_volume(volume : String) -> Unit nocancel {
  @async.protect_from_cancel(async fn() {
    let (code, _, err) = docker(["volume", "rm", "-f", volume])
    if code != 0 {
      println("Cleanup failed: " + volume + " " + err)
    }
  })
}

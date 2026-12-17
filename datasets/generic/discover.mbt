///|
pub async fn discover(root : String) -> Array[@task.Task] {
  let paths = if @fs.exists(root + "/task.toml") {
    [root]
  } else {
    @fs.readdir(root, sort=true).map(x => root + "/" + x)
  }
  let images : Map[String, String] = Map([])
  let tasks = []
  for path in paths {
    if !@fs.can_read(path + "/task.toml") {
      continue
    }
    let tag = manifest(path + "/task.toml", "image")
    let platform = match optional(path + "/task.toml", "platform") {
      None => ""
      Some(p) => {
        guard platform_name(p) else {
          fail(path + ": platform must look like linux/amd64")
        }
        p
      }
    }
    let key = tag + " " + platform
    if !images.contains(key) {
      images[key] = if platform == "" {
        @docker.resolve_image(tag)
      } else {
        @docker.resolve_image(tag, platform~)
      }
    }
    guard @fs.can_read(path + "/verify.sh") else {
      fail(path + ": missing verify.sh")
    }
    let compose = match optional(path + "/task.toml", "compose") {
      None => ""
      Some(file) => {
        guard compose_path(file) && @fs.can_read(path + "/" + file) else {
          fail(
            path + ": compose must name a readable file in the task directory",
          )
        }
        @fs.realpath(path + "/" + file)
      }
    }
    let workdir = match optional(path + "/task.toml", "workdir") {
      None => ""
      Some(dir) => {
        guard workdir_path(dir) else {
          fail(
            path +
            ": workdir must be an absolute directory such as /app, not /, /work, /tmp or /moonharbor",
          )
        }
        // The volume replaces the host workspace these features rely on.
        guard compose == "" else {
          fail(path + ": workdir cannot be combined with compose")
        }
        guard !@fs.exists(path + "/workspace") else {
          fail(
            path + ": workdir takes its files from the image; remove workspace/",
          )
        }
        dir
      }
    }
    tasks.push(@task.Task::{
      path,
      instruction: @fs.read_file(path + "/instruction.md").text(),
      image: images[key],
      compose,
      resources: resources(path + "/task.toml"),
      workdir,
      platform,
    })
  }
  guard !tasks.is_empty() else { fail("no tasks found: " + root) }
  tasks
}

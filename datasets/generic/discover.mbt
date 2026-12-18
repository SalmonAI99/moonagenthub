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
    let image_user = match optional(path + "/task.toml", "user") {
      None => false
      Some("image") => true
      Some(_) => fail(path + ": user must be \"image\" when present")
    }
    let internet = match optional(path + "/task.toml", "network") {
      None | Some("none") => false
      Some("internet") => true
      Some(_) => fail(path + ": network must be \"none\" or \"internet\"")
    }
    let exec = flag(path + "/task.toml", "exec")
    guard !exec || (compose == "" && workdir == "") else {
      fail(path + ": exec cannot be combined with compose or workdir")
    }
    guard !exec || !@fs.exists(path + "/tools") else {
      fail(path + ": exec provides /moonharbor/tools; remove tools/")
    }
    let verifier_image = match optional(path + "/task.toml", "verifier_image") {
      None => ""
      Some(tag) => {
        guard tag != "" && !tag.has_prefix("-") else {
          fail(path + ": invalid verifier_image")
        }
        if platform == "" {
          @docker.resolve_image(tag)
        } else {
          @docker.resolve_image(tag, platform~)
        }
      }
    }
    let artifacts = strings(path + "/task.toml", "artifacts")
    for a in artifacts {
      guard artifact_path(a) else {
        fail(path + ": artifacts must be absolute paths such as /app/out.json")
      }
    }
    guard verifier_image != "" || artifacts.is_empty() else {
      fail(path + ": artifacts need a verifier_image")
    }
    let collect = optional(path + "/task.toml", "collect").unwrap_or("")
    guard compose == "" || verifier_image == "" else {
      fail(path + ": verifier_image cannot be combined with compose yet")
    }
    tasks.push(@task.Task::{
      path,
      instruction: @fs.read_file(path + "/instruction.md").text(),
      image: images[key],
      compose,
      resources: resources(path + "/task.toml"),
      workdir,
      platform,
      image_user,
      internet,
      exec,
      verifier_image,
      artifacts,
      collect,
    })
  }
  guard !tasks.is_empty() else { fail("no tasks found: " + root) }
  tasks
}

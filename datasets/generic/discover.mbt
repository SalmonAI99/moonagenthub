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
    if !images.contains(tag) {
      images[tag] = @docker.resolve_image(tag)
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
    tasks.push(@task.Task::{
      path,
      instruction: @fs.read_file(path + "/instruction.md").text(),
      image: images[tag],
      compose,
    })
  }
  guard !tasks.is_empty() else { fail("no tasks found: " + root) }
  tasks
}
